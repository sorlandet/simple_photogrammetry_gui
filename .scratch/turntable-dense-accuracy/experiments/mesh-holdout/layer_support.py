"""Compare two competing wheel layers in the same saved training views."""

import argparse
from collections import Counter
import json
from pathlib import Path

import cv2
import numpy as np
from scipy.spatial import cKDTree

from opening_rays import unproject_hits
from score_mesh import read_mesh
from turntable_free_space import _sector_bit, load_depth_inputs, load_rgb_fusion_inputs
from turntable_mesh_free_space import _scaled_map_channels
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _confirmed_views


TOLERANCE = .02
GRID = (640, 360)
LAYERS = ('far', 'near')


class RayMesh:
    """Query exact first hits on a small set of rays without rendering a full image."""

    def __init__(self, vertices, faces):
        self.triangles = np.asarray(vertices, dtype=np.float64)[faces]
        centers = self.triangles.mean(axis=1)
        self.radius = np.linalg.norm(self.triangles - centers[:, None, :], axis=2).max(initial=0.)
        self.centers = cKDTree(centers)

    def first_depth(self, center, direction, limit):
        hit = self.first_intersection(center, direction, limit)
        return hit[0] if hit is not None else None

    def first_normal(self, center, direction, limit):
        hit = self.first_intersection(center, direction, limit)
        if hit is None:
            return None
        depth, face = hit
        a, b, c = self.triangles[face]
        normal = np.cross(b - a, c - a)
        return depth, normal / np.linalg.norm(normal)

    def first_intersection(self, center, direction, limit):
        extent = np.linalg.norm(direction) * limit
        if not np.isfinite(extent) or extent <= 0:
            return None
        divisions = max(1, int(np.ceil(extent / .04)))
        points = center + np.linspace(0., limit, divisions + 1)[:, None] * direction
        # Every triangle contains points at most radius from its centroid;
        # every point of the ray segment is within half a step of a query.
        candidates = self.centers.query_ball_point(points, self.radius + extent / (2 * divisions) + 1e-9)
        ids = np.unique([index for local in candidates for index in local]).astype(np.intp)
        triangle = self.triangles[ids]
        edge1 = triangle[:, 1] - triangle[:, 0]
        edge2 = triangle[:, 2] - triangle[:, 0]
        perpendicular = np.cross(direction, edge2)
        det = np.einsum('ij,ij->i', edge1, perpendicular)
        usable = np.abs(det) > 1e-12
        det = det[usable]
        offset = center - triangle[usable, 0]
        u = np.einsum('ij,ij->i', offset, perpendicular[usable]) / det
        side = np.cross(offset, edge1[usable])
        v = side @ direction / det
        depths = np.einsum('ij,ij->i', edge2[usable], side) / det
        slack = 1e-9
        hits = (u >= -slack) & (v >= -slack) & (u + v <= 1 + slack) & (depths > 0) & (depths <= limit)
        if not hits.any():
            return None
        picked = int(np.argmin(np.where(hits, depths, np.inf)))
        return float(depths[picked]), ids[usable][picked]


def depth_evidence(measured, predicted, tolerance=TOLERANCE):
    """Keep foreground observation, rear observation and no measurement distinct."""
    if measured is None or not np.isfinite(measured) or measured <= 0:
        return {'state': 'unknown', 'signed_error': None}
    error = float(measured - predicted)
    if error < -tolerance:
        state = 'closer_surface'
    elif error > tolerance:
        state = 'behind_hypothesis'
    else:
        state = 'agrees'
    return {'state': state, 'signed_error': error}


def visibility(first, predicted):
    if first is None or first > predicted + TOLERANCE:
        return 'no_mesh_hit'
    return 'occluded' if first < predicted - TOLERANCE else 'exposed'


def view_sample(points, projection, raw, confidence, filtered, mask, pcl, meshes):
    pose = projection[:, :3]
    center = -np.linalg.solve(pose, projection[:, 3])
    rows = {}
    for name, point in zip(LAYERS, points, strict=True):
        # The direction is a camera-Z ray since the third projection row is
        # the camera Z axis. Use the exact subpixel ray for visibility, but
        # sample DMaps using the pipeline's nearest-pixel convention.
        hom = pose @ point + projection[:, 3]
        z = float(hom[2])
        if not np.isfinite(hom).all() or z <= 0:
            continue
        uv = hom[:2] / z
        x, y = np.rint(uv).astype(int)
        if not (0 <= x < raw.shape[1] and 0 <= y < raw.shape[0]):
            continue
        direction = (point - center) / z
        fronts = {label: mesh.first_depth(center, direction, z + TOLERANCE + 1e-8)
                  for label, mesh in meshes.items()}
        rows[name] = {'xy': [int(x), int(y)], 'uv': uv.tolist(), 'predicted_camera_z': z,
                      'mesh_first_depth': fronts, 'mesh_visibility': {label: visibility(first, z)
                                                                     for label, first in fronts.items()},
                      'raw': depth_evidence(raw[y, x], z),
                      'pcl': depth_evidence(pcl[y, x] if pcl is not None else None, z),
                      'bria_foreground': bool(not mask[y, x])}
        if filtered is not None:
            rows[name]['rgb_filtered'] = depth_evidence(filtered[y, x], z)
        if confidence is not None:
            rows[name]['raw_confidence'] = float(confidence[y, x]) if np.isfinite(confidence[y, x]) else None
    return rows


def layer_summary(rows):
    summary = {}
    for name in LAYERS:
        count = Counter()
        visible = []
        for view in rows:
            sample = view['layers'].get(name)
            if sample is None:
                count['outside'] += 1
                continue
            own = sample['mesh_visibility'][name]
            count[own] += 1
            if own == 'exposed' and sample['bria_foreground']:
                visible.append(view)
        per_sector = {}
        for view in visible:
            sample = view['layers'][name]
            sector = per_sector.setdefault(str(view['sector']), {'raw': Counter(), 'pcl': Counter()})
            for cue in ('raw', 'pcl'):
                sector[cue][sample[cue]['state']] += 1
        summary[name] = {'own_mesh_visibility': count, 'exposed_foreground_views': len(visible),
                         'raw_states': Counter(v['layers'][name]['raw']['state'] for v in visible),
                         'pcl_states': Counter(v['layers'][name]['pcl']['state'] for v in visible),
                         'exposed_foreground_by_sector': per_sector}
    paired = Counter()
    per_sector = {}
    for view in rows:
        if not all(name in view['layers'] for name in LAYERS):
            continue
        far, near = (view['layers'][name] for name in LAYERS)
        if far['xy'] == near['xy']:
            paired['same_sample_pixel'] += 1
            continue
        if (not (far['mesh_visibility']['far'] == near['mesh_visibility']['near'] == 'exposed')
                or not (far['bria_foreground'] and near['bria_foreground'])):
            continue
        for cue in ('raw', 'pcl'):
            left, right = (sample[cue]['signed_error'] for sample in (far, near))
            if left is None or right is None:
                continue
            if abs(abs(left) - abs(right)) <= TOLERANCE:
                winner = 'similar_absolute_error'
            else:
                winner = 'far_lower_absolute_error' if abs(left) < abs(right) else 'near_lower_absolute_error'
            sector = per_sector.setdefault(str(view['sector']), {'raw': Counter(), 'pcl': Counter()})
            sector[cue][winner] += 1
            paired[f'{cue}_pairs'] += 1
    return {**summary, 'paired_visible_distinct_pixels': paired, 'paired_by_sector': per_sector}


def signed_sector_summary(rows, layer='near', cue='raw'):
    """Measure absolute and signed error for one layer, without comparing its rival."""
    errors = {}
    for row in rows:
        sample = row['layers'].get(layer)
        if sample and sample['mesh_visibility'][layer] == 'exposed' and sample['bria_foreground']:
            errors.setdefault(str(row['sector']), []).append(sample[cue]['signed_error'])

    def median(values):
        return float(np.median(values)) if len(values) else None

    sectors = {}
    for sector, values in sorted(errors.items(), key=lambda pair: int(pair[0])):
        known = np.asarray([value for value in values if value is not None])
        sectors[sector] = {'eligible_views': len(values), 'measured_views': len(known),
                           'behind_views': int(np.count_nonzero(known > TOLERANCE)),
                           'median_signed_error': median(known), 'median_absolute_error': median(np.abs(known))}

    observed = [sector for sector in sectors.values() if sector['measured_views']]
    eligible = sum(sector['eligible_views'] for sector in sectors.values())
    measured = sum(sector['measured_views'] for sector in observed)
    behind = sum(sector['behind_views'] for sector in observed)
    signed = [sector['median_signed_error'] for sector in observed]
    return {'eligible_views': eligible, 'measured_views': measured, 'unknown_views': eligible - measured,
            'behind_views': behind, 'behind_fraction': behind / measured if measured else None,
            'measured_sectors': len(observed), 'behind_sectors': sum(value > TOLERANCE for value in signed),
            'sector_balanced_median_signed_error': median(signed),
            'sector_balanced_median_absolute_error': median([sector['median_absolute_error'] for sector in observed]),
            'by_sector': sectors}


def audit_probes(project, work, probes, mesh_files):
    """Evaluate frozen first hits, sharing mesh indices and depth maps across rays."""
    split = json.loads((work / 'rgb/split.json').read_text())
    cameras = load_cameras(project / 'temp/dense/sparse', GRID)
    meshes = {layer: RayMesh(*read_mesh(mesh_files[layer])) for layer in LAYERS}
    pairs = []
    for probe in probes:
        frame, xy = probe['frame'], probe['xy']
        if frame not in split['held_out']:
            raise ValueError('The comparison ray must be in a withheld frame')
        depths = np.asarray([probe['baseline_depth'], probe['protected_depth']], dtype=float)
        if not np.isfinite(depths).all() or depths[1] <= 0 or depths[0] <= depths[1] + TOLERANCE:
            raise ValueError('Expected two finite first hits and a distinctly closer protected layer')
        r, t, k = cameras[frame]
        points = unproject_hits(np.asarray([xy, xy]), depths, r, t, k)
        center = -r.T @ t
        for name, point, depth in zip(LAYERS, points, depths, strict=True):
            first = meshes[name].first_depth(center, (point - center) / depth, depth + TOLERANCE)
            if first is None or abs(first - depth) > 1e-7:
                raise ValueError(f'Exact {name} ray at {frame} {xy} differs from the saved first-hit raster')
        pairs.append((probe, points, []))

    rgb, raw = work / 'rgb', work / 'raw'
    filtered, views, masks, _ = load_rgb_fusion_inputs(project, rgb)
    source, angles = load_depth_inputs(raw)
    if source.keys() != filtered.keys() or angles != split['angles_degrees']:
        raise ValueError('Raw and RGB depth grids must use the same training views and angles')
    _, confirmed = _confirmed_views(rgb, work / 'pcl.ply', work / 'pcl.json')
    face_report = json.loads((work / 'pcl.json').read_text())['faces_per_view']
    confirmed_by_name = dict(zip([name for name, count in face_report.items() if count], confirmed, strict=True))
    for (name, (_, rgb_bytes, rgb_depth, projection)), (angle, _, _), mask in zip(
            filtered.items(), views, masks, strict=True):
        _, raw_bytes, raw_depth, raw_projection = source[name]
        if not np.array_equal(raw_projection, projection):
            raise ValueError(f'Raw and RGB depth grids do not use the same camera for {name}')
        measured, confidence = _scaled_map_channels(raw_bytes, raw_depth)
        filtered_depth, _ = _scaled_map_channels(rgb_bytes, rgb_depth)
        pcl = confirmed_by_name.get(name)
        if pcl is not None and (pcl[0] != angle or not np.array_equal(pcl[1], projection)):
            raise ValueError(f'PCL and DMap calibration differ for {name}')
        sector = _sector_bit(angle).bit_length() - 1
        for _, points, rows in pairs:
            layers = view_sample(points, projection, measured, confidence, filtered_depth,
                                 mask, pcl[2] if pcl else None, meshes)
            rows.append({'frame': name, 'angle': angle, 'sector': sector, 'layers': layers})
    return [{'held_out_probe': probe, 'world_xyz': dict(zip(LAYERS, points.tolist(), strict=True)),
             'tolerance': TOLERANCE, 'training_views': len(rows), 'summary': layer_summary(rows), 'views': rows}
            for probe, points, rows in pairs]


def audit(project, work, frame, xy):
    tracks = json.loads((work / 'score.json').read_text())['probes']
    probe = next((row for row in tracks if row['frame'] == frame and row['xy'] == list(xy)), None)
    if not probe:
        raise ValueError('Expected a finite paired depth probe at that pixel')
    meshes = {layer: work / 'previews' / f'{name}.ply'
              for layer, name in (('far', 'baseline'), ('near', 'protected'))}
    return audit_probes(project, work, [probe], meshes)[0]


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'work'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--frame', default='frame_0012.png')
    parser.add_argument('--xy', type=int, nargs=2, default=(185, 208))
    args = parser.parse_args()
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(args)), indent=2, allow_nan=False))
