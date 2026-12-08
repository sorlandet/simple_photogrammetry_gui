"""Separate subpixel ray displacement from missing or hidden TSDF surfaces."""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path

import cv2
import numpy as np
from scipy.spatial import cKDTree

from openmvs_moderate_baseline import frozen_fusion_views, load_full_trial
from tsdf_ray_trace import BAND, VOXEL, RayMesh, TOLERANCE, frozen_lattice, point_depth_votes, trace_window, xyz_for_ray
from score_mesh import read_mesh, score as score_meshes, select_probes
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import reconstruct_from_views


def _hit_in_band(mesh, center, direction, raw_z, limit, tolerance):
    start = max(0., raw_z - tolerance - 1e-9)
    end = min(raw_z + tolerance + 1e-9, limit)
    hit = mesh.first_depth(center + direction * start, direction, end - start)
    return start + hit if hit is not None else None


def trace_witness(mesh, camera, uv, raw_z, annotation_hit, limit, tolerance=TOLERANCE):
    """Compare mesh hits to this raw point in camera Z, without using the annotation's reference depth."""
    center, direction = xyz_for_ray(uv, camera)
    first = mesh.first_depth(center, direction, limit)
    near = None
    if first is not None and abs(first - raw_z) <= tolerance:
        near = first
        if annotation_hit is not None and abs(annotation_hit - raw_z) <= tolerance:
            state = 'exposed_on_both_rays'
        else:
            state = 'ray_offset_exposes_witness'
    elif first is None:
        state = 'mesh_misses_exact_ray'
    elif first > raw_z:
        state = 'deeper_hit_no_witness_surface'
    else:
        near = _hit_in_band(mesh, center, direction, raw_z, limit, tolerance)
        state = 'occluded_surface_retained' if near is not None else 'foreground_hit_no_witness_surface'
    return {'state': state, 'exact_first_z': first, 'hit_in_witness_band_z': near,
            'annotation_minus_exact_z': annotation_hit - first if first is not None and annotation_hit is not None else None,
            'exact_minus_raw_z': first - raw_z if first is not None else None,
            'annotation_minus_raw_z': annotation_hit - raw_z if annotation_hit is not None else None}


def cloud_witnesses(points, camera, pixels, radius):
    """Replay the benchmark's exact nearest and minimum-Z sample choices with provenance."""
    r, t, k = camera
    xyz = points @ r.T + t
    ids = np.flatnonzero(np.isfinite(xyz).all(axis=1) & (xyz[:, 2] > 0))
    q = xyz[ids] @ k.T
    uv, z = q[:, :2] / q[:, 2:], xyz[ids, 2]
    neighborhoods = cKDTree(uv).query_ball_point(pixels, radius)
    for pixel, local in zip(pixels, neighborhoods, strict=True):
        if not local:
            yield {}
            continue
        d2 = np.sum((uv[local] - pixel) ** 2, axis=1)
        best = {'nearest': int(np.argmin(d2)), 'frontmost': int(np.argmin(z[local]))}
        yield {tag: {'index': int(ids[local[j]]), 'raw_z': float(z[local[j]]),
                     'uv': uv[local[j]].tolist(), 'offset_px': float(np.sqrt(d2[j]))}
               for tag, j in best.items()}


def _check_value(value, expected, atol=1e-7):
    if value is None or expected is None:
        if value is not None or expected is not None:
            raise ValueError('Replay and frozen score disagree about ray coverage')
    else:
        np.testing.assert_allclose(value, expected, atol=atol, rtol=0.)


def _summary(rows, threshold):
    result = {}
    for tag in ('nearest', 'frontmost'):
        data = [row['witnesses'][tag] for row in rows if tag in row['witnesses']]
        selection = [v for row in rows if (v := row['witnesses'].get(tag)) is not None
                     and row['annotation_first_z'] is not None
                     and abs(row['annotation_first_z'] - row['reference_annotation_z']) >
                     abs(v['raw_z'] - row['reference_annotation_z']) + threshold]

        def count(values):
            return {'rays': len(values), 'states': dict(Counter(v['state'] for v in values)),
                    'total_ray_switch_gt_tolerance': sum(v['annotation_minus_exact_z'] is not None
                        and abs(v['annotation_minus_exact_z']) > threshold for v in values),
                    'missing_band_with_known_no_crossing': sum(v['hit_in_witness_band_z'] is None
                        and set(v['exact_field_window']['states']) == {'observed_no_crossing'} for v in values),
                    'offset_p50_px': float(np.median([v['offset_px'] for v in values])) if values else None}

        result[tag] = {'all_witnesses': count(data), 'worse_annotation_hit_than_raw_by_gt_tolerance': count(selection)}
    return result


def _strict_control(path, original, project, split, labels, tracks, cameras, rows, seeds, views, frozen):
    path.parent.mkdir(parents=True, exist_ok=True)
    fusion = reconstruct_from_views(seeds, views, path, VOXEL, BAND)
    if any(frozen[k] != fusion[k] for k in ('grid', 'active', 'observed')):
        raise ValueError('The extraction control altered the integration lattice or sector support')
    score = score_meshes(project, split, labels, tracks, {'observed_corners': original, 'strict_corners': path})
    vertices, faces = read_mesh(path)
    mesh = RayMesh(vertices, faces)
    limits = {frame: float(np.max(vertices @ r[2] + t[2]) + 1e-7)
              for frame, (r, t, _) in cameras.items() if any(row['frame'] == frame for row in rows)}
    differences = []
    for row in rows:
        frame = row['frame']
        camera, limit = cameras[frame], limits[frame]
        center, direction = xyz_for_ray(row['pixel'], camera)
        first = mesh.first_depth(center, direction, limit)
        previous = row['annotation_first_z']
        _check_not_earlier(first, previous)
        exact = {tag: trace_witness(mesh, camera, w['uv'], w['raw_z'], first, limit)
                 for tag, w in row['witnesses'].items()}
        for tag, w in exact.items():
            _check_not_earlier(w['exact_first_z'], row['witnesses'][tag]['exact_first_z'])
        differences.append({'frame': frame, 'pixel': row['pixel'], 'annotation_first_z': first,
                            'annotation_delta_z': first - previous if first is not None and previous is not None else None,
                            'witnesses': exact})
    return {'fusion': fusion, 'score': score, 'rays': differences}


def _check_not_earlier(new, previous):
    if new is not None and (previous is None or new < previous - 1e-7):
        raise ValueError('A more restrictive extraction must not introduce an earlier hit')


def audit(project, prepared, trial, annotations, tracks_path, strict_mesh=None, anchor=None):
    split, _, training, maps, estimation = load_full_trial(prepared, trial)
    expected, labels, tracks = (json.loads(path.read_text()) for path in (
        trial / 'score.json', annotations, tracks_path))
    held = set(split['held_out'])
    if (estimation['profile'] != 'local' or estimation != expected['estimation']
            or not labels['frames'].keys() <= held or labels['size'] != tracks['image_size']):
        raise ValueError('Expected the same frozen local control and independent held-out grid as the benchmark')
    views, clouds, counts = frozen_fusion_views(prepared, split, training, maps)
    if counts != expected['view_counts']:
        raise ValueError('Frozen training support changed')
    points = np.concatenate(clouds)
    if len(points) != expected['cloud_points']:
        raise ValueError('Raw cloud count changed')
    boundaries = np.cumsum([len(cloud) for cloud in clouds])
    names = list(training)
    anchor = trial if anchor is None else anchor
    seeds = np.load(anchor / 'lattice-seeds.npy')
    if hashlib.sha256(seeds.tobytes()).hexdigest() != expected['lattice_seed_sha256']:
        raise ValueError('Frozen lattice seeds changed')
    if anchor.resolve() == trial.resolve():
        np.testing.assert_array_equal(points[::8], seeds)
    origin, lattice = frozen_lattice(seeds)
    fusion = expected['fusion']
    if list(lattice.shape) != fusion['grid'] or int(lattice.sum()) != fusion['active']:
        raise ValueError('Lattice shape or active support differs from the frozen mesh')
    cameras = load_cameras(project / 'temp/dense/sparse', labels['size'])
    mesh_path = trial / 'tsdf.ply'
    vertices, faces = read_mesh(mesh_path)
    if len(vertices) != fusion['vertices'] or len(faces) != fusion['faces']:
        raise ValueError('Mesh size differs from frozen score')
    mesh = RayMesh(vertices, faces)
    rows = []
    for frame, probes in select_probes(tracks['frames'], held).items():
        camera = cameras[frame]
        r, t, k = camera
        limit = float(np.max(vertices @ r[2] + t[2]) + 1e-7)
        pixels = np.asarray([probe['start'] for probe in probes])
        selected = cloud_witnesses(points, camera, pixels, labels['radius_px'])
        for probe, pixel, witnesses in zip(probes, pixels, selected, strict=True):
            original = expected['rays'][len(rows)]
            if original['frame'] != frame or original['pixel'] != pixel.tolist() or not np.array_equal(pixel, np.rint(pixel)):
                raise ValueError('Frozen probe order or exact annotation pixel changed')
            _check_value(probe['reference_depth'], original['reference'])
            center, central_direction = xyz_for_ray(pixel, camera)
            annotation_hit = mesh.first_depth(center, central_direction, limit)
            _check_value(annotation_hit, original['mesh'])
            for tag in ('nearest', 'frontmost'):
                row = witnesses.get(tag)
                _check_value(row['raw_z'] if row else None, original[f'raw_{tag}'])
                if row is None:
                    continue
                idx = row.pop('index')
                source = int(np.searchsorted(boundaries, idx, side='right'))
                offset = idx - (boundaries[source-1] if source else 0)
                source_r, source_t, source_k = training[names[source]]
                xyz = points[idx]
                q = source_k @ (source_r @ xyz + source_t)
                source_uv = np.rint(q[:2] / q[2]).astype(int)
                _check_value(q[2], views[source][2][source_uv[1], source_uv[0]], atol=1e-6)
                raw, uv = row['raw_z'], row['uv']
                _, exact_direction = xyz_for_ray(uv, camera)
                np.testing.assert_allclose(center + exact_direction * raw, xyz, atol=1e-6, rtol=0.)
                row.update(trace_witness(mesh, camera, uv, raw, annotation_hit, limit))
                row.update({'source_frame': names[source], 'source_pixel': source_uv.tolist(), 'world_xyz': xyz.tolist(),
                            'source_index': int(offset), 'depth_votes': point_depth_votes(xyz, views, names),
                            'exact_field_window': trace_window(center, exact_direction, raw, origin, lattice, views),
                            'annotation_field_window': trace_window(center, central_direction, raw, origin, lattice, views),
                            'annotation_band_hit_z': _hit_in_band(mesh, center, central_direction, raw, limit, TOLERANCE)})
            rows.append({'frame': frame, 'pixel': pixel.tolist(), 'reference_annotation_z': probe['reference_depth'],
                         'annotation_first_z': annotation_hit, 'witnesses': witnesses})
    if len(rows) != len(expected['rays']):
        raise ValueError('Frozen probe count changed')
    with mesh_path.open('rb') as stream:
        mesh_digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    result = {'held_out': split['held_out'], 'training_views': names, 'training_sha256': estimation['input_sha256'],
              'mesh_sha256': mesh_digest, 'lattice_seed_sha256': expected['lattice_seed_sha256'],
              'grid': list(lattice.shape), 'active': int(lattice.sum()), 'grid_origin': origin.tolist(),
              'voxel': VOXEL, 'band': BAND, 'tolerance': TOLERANCE, 'raw_lookup_radius_px': labels['radius_px'],
              'summary': _summary(rows, TOLERANCE), 'rays': rows}
    if strict_mesh is not None:
        del mesh, vertices, faces, points, clouds
        result['strict_extraction_control'] = _strict_control(
            strict_mesh, mesh_path, project, split, labels, tracks, cameras, rows, seeds, views, fusion)
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('project', 'prepared', 'trial', 'annotations', 'tracks_path'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--strict-mesh', type=Path, help='separate PLY using strict nonadjacent-sector support')
    parser.add_argument('--anchor', type=Path, help='trial directory that supplied the frozen lattice seeds')
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
