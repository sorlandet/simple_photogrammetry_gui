"""Compare two frozen layers using exactly the same training RGB reference patch."""

import argparse
from collections import Counter
from itertools import combinations
import json
from pathlib import Path

import cv2
import numpy as np

from layer_normal_holdout import first_hit_pair, read_frozen
from layer_rgb_support import (MAX_BASELINE, MIN_BASELINE, MIN_PATCH_PIXELS, MODES, PARALLAX_PX, center_visible,
                               chart_points, paired_patch_scores, project, read_training_rgb, sample_chart,
                               sample_projected, sector_summary)
from layer_support import GRID, RayMesh
from one_sided_patch import OFFSETS
from score_mesh import read_mesh
from turntable_free_space import _angle_distance, _sector_bit
from turntable_spoke_symmetry import load_cameras


MID = len(OFFSETS) // 2
HALF_WIDTH = 4.
CROSS = np.flatnonzero(np.isin(np.abs(OFFSETS).sum(axis=1), (0, 2)) & (OFFSETS == 0).any(axis=1))
CROSS_CENTER = int(np.flatnonzero(CROSS == MID)[0])


def shared_chart(points, normal_world, source):
    projected, z = project(points, source)
    if not np.isfinite(projected).all() or (z <= 0.).any():
        return 'source_projection_invalid', {}
    gap = float(np.linalg.norm(projected[0] - projected[1]))
    if gap > 2. * HALF_WIDTH:
        return 'source_centers_separated', {'center_separation_px': gap}
    center = projected.mean(axis=0)
    r, t, k = source
    origin = -r.T @ t
    direction = np.linalg.solve(k, np.r_[center, 1.]) @ r
    denom = float(direction @ normal_world)
    if abs(denom) < 1e-8:
        return 'source_plane_parallel', {'center_separation_px': gap}
    depths = ((points - origin) @ normal_world) / denom
    if not np.isfinite(depths).all() or (depths <= 0.).any():
        return 'source_plane_behind', {'center_separation_px': gap}
    chart = chart_points(center, depths, source, r @ normal_world)
    return 'ready', {'center': center, 'center_separation_px': gap, 'chart': chart}


def reciprocal_score(forward, backward, mode):
    if any(not row.get(mode) or (row.get('warp_separation_px') or 0.) <= PARALLAX_PX for row in (forward, backward)):
        return None
    a, b = (row[mode]['advantage'] for row in (forward, backward))
    return {'advantage': (a + b) / 2., 'sign_agrees': bool(a * b > 0.)}


def exposed(details):
    return all(value['status'] == 'exposed' for value in details.values())


def prepare_source(points, normal, camera, rgb, meshes):
    status, details = shared_chart(points, normal, camera)
    if status != 'ready':
        return {'status': status, **details}, None
    center, chart = details['center'], details['chart']
    summary = {'center': center.tolist(), 'center_separation_px': details['center_separation_px']}
    membership = [center_visible(chart[:, i], meshes, camera, rgb[1]) for i in CROSS]
    covered = sum(exposed(row) for row in membership)
    summary.update(source_cross_probes=covered, source_center=membership[CROSS_CENTER])
    if not exposed(summary['source_center']):
        return {'status': 'source_center_not_shared', **summary}, None
    # Sample the same continuous 2D source pixel once per offset and duplicate it explicitly.
    uv = np.asarray([center + OFFSETS])
    values, valid, edges, _ = sample_projected(uv, np.ones((1, len(OFFSETS))), rgb)
    if valid.sum() < MIN_PATCH_PIXELS or not valid.reshape(-1)[MID]:
        return {'status': 'source_foreground_patch_missing', **summary}, None
    return {'status': 'ready', **summary}, (chart, *(np.repeat(a, 2, axis=0) for a in (values, valid, edges)))


def direction(source, target_camera, target_rgb, meshes, reverse_center):
    if source is None:
        return {'status': 'no_shared_source'}
    chart, values, valid, edges = source
    destination = center_visible(chart[:, MID], meshes, target_camera, target_rgb[1])
    if not exposed(destination):
        return {'status': 'target_center_not_shared', 'target_center': destination}
    uv, _ = project(chart[:, CROSS], target_camera)
    sep = float(np.linalg.norm(uv[0, CROSS_CENTER] - uv[1, CROSS_CENTER]))
    inside_reverse = (np.abs(uv - reverse_center) <= HALF_WIDTH).all(axis=(0, 2)) if reverse_center is not None else None
    detail = {'warp_separation_px': sep, 'cross_probes_in_reverse_patch': int(inside_reverse.sum())
              if inside_reverse is not None else None}
    if sep <= PARALLAX_PX:
        return {'status': 'warp_not_separated', **detail}
    target, target_valid, target_edges, _ = sample_chart(chart, target_camera, target_rgb)
    return {**paired_patch_scores(values, target, valid, target_valid, edges, target_edges), **detail}


def summarize_pairs(pairs):
    def score_mode(mode, strict=False, sign_only=False):
        rows = []
        agree = disagree = zero = 0
        for pair in pairs:
            if strict and not pair['both_sources_have_five_probes']:
                continue
            result = reciprocal_score(*pair['directions'], mode)
            if result is not None:
                if any(d[mode]['advantage'] == 0. for d in pair['directions']):
                    zero += 1
                elif result['sign_agrees']:
                    agree += 1
                else:
                    disagree += 1
                if result['sign_agrees'] or not sign_only:
                    rows.append({'sectors': pair['sectors'], 'advantage': result['advantage']})
        return {'same_sign': agree, 'opposite_sign': disagree, 'zero_in_one_or_both': zero, **sector_summary(rows)}

    statuses = Counter(row['status'] for p in pairs for row in p['directions'])
    return {'candidate_pairs': len(pairs), 'direction_statuses': statuses,
            'directions_scoring_full': sum(bool(row.get('full')) for pair in pairs for row in pair['directions']),
            'reciprocal': {mode: score_mode(mode) for mode in MODES},
            'reciprocal_agreeing_only': {mode: score_mode(mode, sign_only=True) for mode in MODES},
            'reciprocal_on_five_source_probes': {mode: score_mode(mode, strict=True) for mode in MODES}}


def audit_orientation(points, normal, meshes, cameras, images, angles, original, with_pairs):
    sources = {frame: prepare_source(points, normal, cameras[frame], images[frame], meshes) for frame in original}
    rows = []
    for a, b in combinations(original, 2):
        if not MIN_BASELINE <= _angle_distance(angles[a], angles[b]) <= MAX_BASELINE:
            continue
        sa, sb = (sources[name][0] for name in (a, b))
        results = [direction(sources[x][1], cameras[y], images[y], meshes, sources[y][0].get('center'))
                   for x, y in ((a, b), (b, a))]
        rows.append({'views': [a, b], 'sectors': [_sector_bit(angles[key]).bit_length() - 1 for key in (a, b)],
                     'both_sources_have_five_probes': all(s.get('source_cross_probes') == len(CROSS) for s in (sa, sb)),
                     'directions': results})
    report = {'source_statuses': Counter(row['status'] for row, _ in sources.values()),
              'fully_checked_sources': sum(row['status'] == 'ready' and row['source_cross_probes'] == len(CROSS)
                                           for row, _ in sources.values()),
              'source_views': {key: row for key, (row, _) in sources.items()}, 'summary': summarize_pairs(rows),
              'reciprocal_full_details': [row for row in rows if reciprocal_score(*row['directions'], 'full') is not None]}
    if with_pairs:
        report['pairs'] = rows
    return report


def audit(project, rgb, frozen, baseline, protected, ids=None, with_pairs=False):
    split = json.loads((rgb / 'split.json').read_text())
    training, withheld = set(split['training']), set(split['held_out'])
    if training & withheld:
        raise ValueError('Training and held-out views overlap')
    anchors, tracks = read_frozen(frozen, withheld)
    if ids is not None:
        tracks = [(s, row) for s, row in tracks if row['id'] in ids]
        if set(ids) != {row['id'] for _, row in tracks}:
            raise ValueError('Every requested RGB reference must already be frozen')
    cameras = load_cameras(project / 'temp/dense/sparse', GRID)
    images = read_training_rgb(project, rgb / 'dense/images', training)
    vertices, meshes = {}, {}
    for name, path in (('baseline', baseline), ('protected', protected)):
        vertices[name], faces = read_mesh(path)
        meshes[name] = RayMesh(vertices[name], faces)

    reports = []
    for source, track in tracks:
        reference, pair = first_hit_pair(track, source, anchors, cameras, meshes, vertices)
        if pair is None:
            raise ValueError('The original two hypotheses must remain distinct')
        _, points, normals, own, _, _ = pair
        original = [frame for frame, rgb_frame in images.items()
                    if exposed(center_visible(points, own, cameras[frame], rgb_frame[1]))]
        orientations = {'frontoparallel': cameras[source][0][2], 'far_tangent': normals[0], 'near_tangent': normals[1]}
        reports.append({'reference': reference, 'original_paired_visibility_views': len(original),
                        'orientations': {key: audit_orientation(points, normal, own, cameras, images,
                                                                split['angles_degrees'], original, with_pairs)
                                         for key, normal in orientations.items()}})
    return {'rgb_training_views': len(training), 'labels_only': anchors, 'angular_range': [MIN_BASELINE, MAX_BASELINE],
            'minimum_warp_separation_px': PARALLAX_PX, 'patch_half_width_px': HALF_WIDTH,
            'checked_source_offsets': OFFSETS[CROSS].tolist(), 'tracks': reports}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'rgb', 'frozen', 'baseline', 'protected'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--ids', nargs='+')
    parser.add_argument('--with-pairs', action='store_true')
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
