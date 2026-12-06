"""Trace frozen depth samples into the TSDF cells and final first mesh hits."""

import argparse
from collections import Counter
import json
import math
from pathlib import Path

import cv2
import numpy as np
from scipy.ndimage import maximum_filter
from scipy.spatial import cKDTree

from heldout_pose_depth import BAND, VOXEL, foreground_points, load_aligned, load_da3
from layer_support import RayMesh, TOLERANCE
from score_mesh import raster_depth, read_mesh, score as score_meshes, select_probes
from turntable_free_space import _project_pixels, _read_image, _sector_bit
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _accumulate_depth_band, reconstruct_from_views


CORNERS = np.array(list(np.ndindex(2, 2, 2)))
FACE_BAND = (.02, .23)


def ray_cells(camera_center, direction, grid_origin, shape, voxel):
    """Walk the exact cell intervals. The ray parameter is camera Z."""
    start = (np.asarray(camera_center) - grid_origin) / voxel
    step = np.asarray(direction) / voxel
    size = np.asarray(shape) - 1
    enter, leave = 0., np.inf
    cuts = []
    for x, d, n in zip(start, step, size, strict=True):
        if abs(d) < 1e-14:
            if not 0. <= x <= n:
                return np.empty((0, 3), np.intp), np.empty(0), np.empty(0)
            continue
        a, b = sorted(((-x) / d, (n - x) / d))
        enter, leave = max(enter, a), min(leave, b)
        cuts.append((np.arange(1, n) - x) / d)
    if not np.isfinite(leave) or enter >= leave:
        return np.empty((0, 3), np.intp), np.empty(0), np.empty(0)
    middle = np.concatenate(cuts)
    borders = np.sort(np.r_[enter, middle[(middle > enter) & (middle < leave)], leave])
    valid = np.diff(borders) > 1e-10
    low, high = borders[:-1][valid], borders[1:][valid]
    cells = np.floor(start + ((low + high) / 2.)[:, None] * step).astype(np.intp)
    return np.clip(cells, 0, size - 1), low, high


def cell_states(active, votes, values):
    measured = (votes != 0).all(axis=1)
    crosses = (values.min(axis=1) < 0.) & (values.max(axis=1) > 0.)
    return np.select([~active.all(axis=1), ~measured, crosses],
                     ['outside_active', 'unknown_corners', 'observed_crossing'], default='observed_no_crossing')


def front_sample(pixels, z, probe, radius):
    distance = np.linalg.norm(pixels - probe, axis=1)
    ids = np.flatnonzero((distance <= radius) & np.isfinite(z) & (z > 0.))
    if not len(ids):
        return {'front_index': None, 'nearest_index': None, 'front_offset_px': None, 'within_radius': 0}
    front, nearest = ids[np.argmin(z[ids])], ids[np.argmin(distance[ids])]
    return {'front_index': int(front), 'nearest_index': int(nearest), 'front_offset_px': float(distance[front]),
            'within_radius': len(ids)}


def replay_inputs(project, run, candidate):
    split = json.loads((run / 'split.json').read_text())
    size, cameras, maps, _, _ = load_aligned(run, split)
    with np.load(run / 'inputs.npz') as input_maps:
        wide, _ = load_da3(candidate, input_maps['names'], input_maps['extrinsics'], input_maps['intrinsics'])
    methods = {'openmvs': {'views': [], 'points': [], 'pixels': [], 'frames': []},
               'da3': {'views': [], 'points': [], 'pixels': [], 'frames': []}}
    base = []
    for i, (name, (r, t, k)) in enumerate(cameras.items()):
        mask = _read_image(project / 'temp/image_masks' / f'{name}.png', cv2.IMREAD_GRAYSCALE)
        fg = cv2.resize(mask, tuple(size), interpolation=cv2.INTER_AREA) != 0
        _, original, _ = foreground_points(maps['da3'][name], fg, (r, t, k))
        base.append(original)
        for method, depth in (('openmvs', maps['openmvs'][name]), ('da3', wide[name])):
            f, points, _ = foreground_points(depth, fg, (r, t, k))
            data = methods[method]
            data['views'].append((split['angles_degrees'][name], k @ np.column_stack((r, t)), f))
            data['points'].append(points)
            y, x = np.nonzero(f)
            data['pixels'].append(np.column_stack((x, y)))
            data['frames'].append(np.full(len(points), i, dtype=np.int16))
    for data in methods.values():
        for key in ('points', 'pixels', 'frames'):
            data[key] = np.concatenate(data[key])
    seeds = np.concatenate((methods['openmvs']['points'][::8], np.concatenate(base)[::8]))
    return split, list(cameras), methods, seeds


def frozen_lattice(seeds):
    radius = math.ceil(BAND / VOXEL) + 1
    origin = (np.floor(seeds.min(axis=0) / VOXEL) - radius) * VOXEL
    cells = np.rint((seeds - origin) / VOXEL).astype(np.int32)
    shape = tuple(cells.max(axis=0) + radius + 1)
    occupied = np.zeros(shape, dtype=bool)
    occupied[tuple(cells.T)] = True
    return origin, maximum_filter(occupied, size=2 * radius + 1, mode='constant', cval=0)


def xyz_for_ray(xy, camera):
    r, t, k = camera
    return -r.T @ t, np.linalg.solve(k, np.r_[xy, 1.]) @ r


def trace_window(center, direction, depth, origin, lattice, views, half_width=TOLERANCE):
    if depth is None:
        return None
    cells, low, high = ray_cells(center, direction, origin, lattice.shape, VOXEL)
    keep = (low <= depth + half_width) & (high >= depth - half_width)
    cells, low, high = cells[keep], low[keep], high[keep]
    if not len(cells):
        return {'states': {}, 'containing_cells': []}
    corners, inverse = np.unique((cells[:, None] + CORNERS).reshape(-1, 3), axis=0, return_inverse=True)
    indices = inverse.reshape(-1, 8)
    active = lattice[tuple(corners.T)]
    query = corners[active].astype(np.float32) * VOXEL + origin
    values = np.zeros(len(corners), np.float32)
    votes = np.zeros(len(corners), np.uint16)
    if len(query):
        values[active], votes[active], _ = _accumulate_depth_band(query, views, BAND)
    states = cell_states(active[indices], votes[indices], values[indices])
    summaries = []
    for i in np.flatnonzero((low <= depth + 1e-8) & (high >= depth - 1e-8)):
        row = indices[i]
        summaries.append({'cell': cells[i].tolist(), 'state': states[i], 'field': values[row].tolist(),
                          'sector_bits': votes[row].tolist(), 'active': active[row].tolist()})
    return {'states': dict(Counter(states)), 'containing_cells': summaries}


def point_depth_votes(point, views, names):
    observed = []
    for name, (angle, projection, depth) in zip(names, views, strict=True):
        _, x, y, z = _project_pixels(point[None], projection, depth.shape)
        if len(z):
            d = float(depth[y[0], x[0]])
            if d > 0:
                observed.append({'frame': name, 'sector': _sector_bit(angle).bit_length() - 1,
                                 'residual': d - float(z[0])})
    within = [row for row in observed if abs(row['residual']) <= BAND]
    return {'valid_views': len(observed), 'within_band_views': len(within),
            'within_band_sectors': sorted({row['sector'] for row in within}),
            'signed_residual_by_view': observed}


def trace_track(probe, data, projected, mesh, limit, raster, camera, names, lattice, origin, radius):
    xy = np.asarray(probe['start'])
    x, y = np.rint(xy).astype(int)
    if not np.array_equal(xy, [x, y]):
        raise ValueError('Expected the same integer source ray used by the held-out assessment')
    ref = probe['reference_depth']
    uv, z = projected
    sample = front_sample(uv, z, xy, radius)
    win, nearest = sample.pop('front_index'), sample.pop('nearest_index')
    if win is None:
        raise ValueError('Frozen trace expected a raw witness')
    source_center, central_ray = xyz_for_ray(xy, camera)
    _, witness_ray = xyz_for_ray(uv[win], camera)
    hit = mesh.first_depth(source_center, central_ray, limit)
    same = mesh.first_depth(source_center, witness_ray, limit)
    baseline = raster[y, x]
    if (hit is None) != (not np.isfinite(baseline)) or hit is not None and abs(hit - baseline) > 1e-7:
        raise ValueError('Exact first mesh hit differs from the benchmark raster')
    raw = float(z[win])
    points = data['points']
    return {'xy': xy.tolist(), 'reference_depth': ref, **sample, 'front_z': raw, 'nearest_z': float(z[nearest]),
            'mesh_first_z': hit, 'witness_ray_mesh_first_z': same,
            'raw_xyz': points[win].tolist(), 'raw_on_heldout_uv': uv[win].tolist(), 'raw_source': names[data['frames'][win]],
            'raw_source_px': data['pixels'][win].tolist(),
            'raw_center_window': trace_window(source_center, central_ray, raw, origin, lattice, data['views']),
            'raw_witness_window': trace_window(source_center, witness_ray, raw, origin, lattice, data['views']),
            'mesh_center_cell': trace_window(source_center, central_ray, hit, origin, lattice, data['views'], half_width=0.),
            'witness_point_votes': point_depth_votes(points[win], data['views'], names)}


def observed_bands(depth, mask, camera):
    y, x = np.nonzero(mask & np.isfinite(depth))
    r, t, k = camera
    direction = np.column_stack((x, y, np.ones(len(x)))) @ np.linalg.inv(k).T
    xyz = (direction * depth[y, x, None] - t) @ r
    height = xyz[:, 2]
    bands = {'below_face_band': int((height < FACE_BAND[0]).sum()),
             'within_face_band': int(((height >= FACE_BAND[0]) & (height <= FACE_BAND[1])).sum()),
             'above_face_band': int((height > FACE_BAND[1]).sum())}
    return {'hits': len(height), 'bands': bands,
            'camera_z_10_50_90': np.quantile(depth[y, x], [.1, .5, .9]).tolist() if len(height) else None}


def opening_mask(shape, polygons):
    image = np.zeros(shape, np.uint8)
    cv2.fillPoly(image, [np.asarray(p, np.int32) for p in polygons], 1)
    return image != 0


def opening_details(frame, mask, controls, camera, data, names, lattice, origin):
    a, b = controls['openmvs'], controls['da3']
    extra = mask & np.isfinite(b) & ~np.isfinite(a)
    shared = mask & np.isfinite(b) & np.isfinite(a)
    _, components, stats, medians = cv2.connectedComponentsWithStats(extra.astype(np.uint8), connectivity=8)
    examples = []
    common_xy = np.argwhere(shared)[:, ::-1]
    common_tree = cKDTree(common_xy)
    for i in range(1, len(stats)):
        xy = np.argwhere(components == i)[:, ::-1]
        x, y = xy[np.argmin(np.linalg.norm(xy - medians[i], axis=1))]
        _, j = common_tree.query([x, y])
        checks = {}
        locations = {'da3_only': (x, y)}
        if j < len(common_xy):
            locations['nearest_shared'] = common_xy[j]
        for label, (u, v) in locations.items():
            center, ray = xyz_for_ray([u, v], camera)
            checks[label] = {'xy': [int(u), int(v)], 'hits': {}}
            for method, depth in controls.items():
                d = depth[v, u]
                if np.isfinite(d):
                    point = center + ray * d
                    checks[label]['hits'][method] = {'camera_z': float(d), 'world_xyz': point.tolist(),
                        'point_votes': point_depth_votes(point, data[method]['views'], names),
                        'cell': trace_window(center, ray, float(d), origin, lattice, data[method]['views'], half_width=0.)}
        examples.append({'component_pixels': int(stats[i, cv2.CC_STAT_AREA]), **checks})
    return {'frame': frame, 'labeled_pixels': int(mask.sum()),
            'all_hits': {method: observed_bands(depth, mask, camera) for method, depth in controls.items()},
            'da3_only': observed_bands(b, extra, camera), 'shared_pixels': int(shared.sum()), 'examples': examples}


def audit(project, run, candidate, mesh_dir, labels_path, track_path, expected_path, strict_mesh=None):
    split, names, data, seeds = replay_inputs(project, run, candidate)
    labels, tracks, expected = (json.loads(p.read_text()) for p in (labels_path, track_path, expected_path))
    held = set(split['held_out'])
    if not set(labels['frames']) <= held or labels['size'] != tracks['image_size']:
        raise ValueError('All probe and region labels must be held out on the evaluation grid')
    origin, lattice = frozen_lattice(seeds)
    cameras = load_cameras(project / 'temp/dense/sparse', labels['size'])
    probes = select_probes(tracks['frames'], held)
    rasters, traces = {}, {}
    for method, values in data.items():
        old_grid = expected['fusion'][method]
        if list(lattice.shape) != old_grid['grid'] or int(lattice.sum()) != old_grid['active']:
            raise ValueError('The replay lattice does not match the frozen fusion')
        vertices, faces = read_mesh(mesh_dir / f'{method}.ply')
        mesh = RayMesh(vertices, faces)
        rasters[method], traces[method] = {}, []
        for frame in sorted(labels['frames'].keys() | probes.keys()):
            r, t, k = cameras[frame]
            camera_vertices = vertices @ r.T + t
            raster = raster_depth(camera_vertices, faces, k, labels['size'])
            rasters[method][frame] = raster
            if frame not in probes:
                continue
            camera_samples = values['points'] @ r.T + t
            hom = camera_samples @ k.T
            z = camera_samples[:, 2]
            uv = hom[:, :2] / hom[:, 2, None]
            for probe in probes[frame]:
                trace = trace_track(probe, values, (uv, z), mesh, float(camera_vertices[:, 2].max() + 1e-7),
                                    raster, cameras[frame], names, lattice, origin, labels['radius_px'])
                traces[method].append({'frame': frame, **trace})
        for key, score, depth in (('unfused_paired_depth', 'frontmost', 'front_z'),
                                  ('unfused_paired_depth', 'nearest', 'nearest_z')):
            p90 = np.quantile([abs(row[depth] - row['reference_depth']) for row in traces[method]], .9)
            np.testing.assert_allclose(p90, expected[key][score][method]['p90'], atol=1e-9)
        p90 = np.quantile([abs(row['mesh_first_z'] - row['reference_depth']) for row in traces[method]], .9)
        np.testing.assert_allclose(p90, expected['heldout_mesh']['variants'][method]['depth']['p90'], atol=1e-7)
    openings = [opening_details(frame, opening_mask(tuple(labels['size'][::-1]), shapes['opening']),
                                {m: rows[frame] for m, rows in rasters.items()}, cameras[frame], data, names, lattice, origin)
                for frame, shapes in labels['frames'].items()]
    result = {'training_views': names, 'held_out': split['held_out'], 'grid': list(lattice.shape), 'grid_origin': origin.tolist(),
              'voxel': VOXEL, 'band': BAND, 'trace_half_width': TOLERANCE, 'face_band': FACE_BAND,
              'raw_lookup_radius_px': labels['radius_px'], 'tracks': traces, 'openings': openings}
    if strict_mesh is not None:
        strict_mesh.parent.mkdir(parents=True, exist_ok=True)
        strict = reconstruct_from_views(seeds, data['da3']['views'], strict_mesh, VOXEL, BAND)
        if any(strict[key] != expected['fusion']['da3'][key] for key in ('grid', 'active', 'observed')):
            raise ValueError('The strict observation replay must keep the integration domain and votes')
        result['strict_observation_control'] = {'fusion': strict, 'score': score_meshes(
            project, split, labels, tracks, {'observed_corners': mesh_dir / 'da3.ply', 'separated_sectors': strict_mesh})}
        vertices, faces = read_mesh(strict_mesh)
        query = RayMesh(vertices, faces)
        first_hits = []
        for row in traces['da3']:
            camera = cameras[row['frame']]
            center, ray = xyz_for_ray(row['xy'], camera)
            limit = float((vertices @ camera[0][2] + camera[1][2]).max() + 1e-7)
            first = query.first_depth(center, ray, limit)
            first_hits.append({'frame': row['frame'], 'xy': row['xy'], 'first_depth': first,
                               'delta_from_observed_corners': first - row['mesh_first_z'] if first is not None else None})
        result['strict_observation_control']['first_hits'] = first_hits
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('project', 'run', 'candidate', 'mesh_dir', 'labels_path', 'track_path', 'expected_path'):
        parser.add_argument(key, type=Path)
    parser.add_argument('--strict-mesh', type=Path, help='separate ablation with nonadjacent-sector support at all corners')
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
