"""Diagnose separate depth layers before averaging the training maps in a TSDF."""

import argparse
from collections import Counter
from dataclasses import dataclass
from itertools import combinations, product
import json
from pathlib import Path

import cv2
import numpy as np

from da3_view_context import group_indices
from heldout_pose_depth import BAND, BOUNDS, VOXEL, load_aligned, load_da3
from tsdf_ray_trace import replay_inputs, xyz_for_ray
from turntable_free_space import SECTOR_COUNT, _sector_bit
from turntable_spoke_symmetry import load_cameras


RAY_STEP = VOXEL / 4
RAW_SUPPORT_KEYS = ('raw_sector_views', 'raw_views', 'raw_other_batch_views', 'raw_other_batch_views_2_voxels')


@dataclass(frozen=True)
class DepthView:
    name: str
    angle: float
    batch: int
    projection: np.ndarray
    depth: np.ndarray


def _view_roots(points, levels, view):
    h, w = view.depth.shape
    q = cv2.transform(points.reshape(-1, 1, 3), view.projection).reshape(-1, 3)
    camera_z = q[:, 2]
    with np.errstate(divide='ignore', invalid='ignore'):
        uv = q[:, :2] / camera_z[:, None]
    u, v = uv.T
    inside = (camera_z > 0) & (u >= 0) & (u < w - 1) & (v >= 0) & (v < h - 1)
    ids = np.flatnonzero(inside)
    x, y = np.floor(uv[ids]).astype(int).T
    s, t = (uv[ids] - np.column_stack((x, y))).T
    stencil = view.depth[y[:, None] + [0, 0, 1, 1], x[:, None] + [0, 1, 0, 1]]
    valid = (np.isfinite(stencil) & (stencil > 0.)).all(axis=1)
    smooth = valid.copy()
    smooth[valid] = np.ptp(stencil[valid], axis=1) <= BAND
    weights = np.column_stack(((1-s)*(1-t), s*(1-t), (1-s)*t, s*t))
    sampled = np.full(len(levels), np.nan)
    sampled[ids[smooth]] = (stencil[smooth] * weights[smooth]).sum(axis=1)
    residual = sampled - camera_z

    # A zero needs finite evidence on both sides. Do not bridge a masked sample,
    # a multi-pixel step, or a depth jump at the edge of two valid stencils.
    linked = np.zeros(len(levels)-1, dtype=bool)
    known = np.flatnonzero(np.isfinite(sampled[:-1]) & np.isfinite(sampled[1:]))
    linked[known] = ((np.abs(np.floor(uv[known+1]) - np.floor(uv[known])) <= 1).all(axis=1)
                     & (np.abs(sampled[known+1] - sampled[known]) <= BAND))
    a = np.flatnonzero(linked & (residual[:-1] * residual[1:] < 0.))
    inside_brackets = levels[a] - residual[a] * (levels[a+1] - levels[a]) / (residual[a+1] - residual[a])
    exact = linked[:-1] & linked[1:] & (residual[1:-1] == 0.) & (residual[:-2] * residual[2:] < 0.)
    return np.sort(np.r_[inside_brackets, levels[1:-1][exact]]).tolist(), {
        'projected_samples': len(ids), 'invalid_stencils': int((~valid).sum()),
        'jump_stencils': int((valid & ~smooth).sum()), 'unlinked_valid_steps': int(len(known) - linked.sum()),
    }


def _sector_pairs(views, require_distinct_batches=True):
    sectors = [_sector_bit(view.angle).bit_length() - 1 for view in views]
    return [(i, j) for i, j in combinations(range(len(views)), 2)
            if 2 <= abs(sectors[i] - sectors[j]) <= SECTOR_COUNT - 2
            and (not require_distinct_batches or views[i].batch != views[j].batch)]


def _paired_votes(levels, views, roots, tolerance, require_distinct_batches=True):
    near = np.array([np.any(np.abs(levels[:, None] - roots[view.name]) <= tolerance, axis=1)
                     for view in views], dtype=bool).reshape(len(views), len(levels))
    votes = np.zeros_like(near)
    for i, j in _sector_pairs(views, require_distinct_batches):
        pair = near[i] & near[j]
        votes[i] |= pair
        votes[j] |= pair
    return votes


def supported_at(depth, views, roots, tolerance=VOXEL, *, distinct_batches=True, exclude_batch=None):
    """List views corroborating a fixed depth, optionally without the source batch."""
    eligible = [view for view in views if view.batch != exclude_batch]
    votes = _paired_votes(np.array([depth]), eligible, roots, tolerance, distinct_batches)
    return [view.name for view, keep in zip(eligible, votes[:, 0], strict=True) if keep]


def _resolve_layers(levels, views, roots, tolerance):
    votes = _paired_votes(levels, views, roots, tolerance)
    batches = np.unique([view.batch for view in views])
    counts = np.zeros(len(levels), dtype=int)
    for batch in batches:
        counts += votes[[view.batch == batch for view in views]].any(axis=0)
    covered = np.flatnonzero(counts)
    if not len(covered):
        return []
    islands = np.split(covered, np.flatnonzero(np.diff(covered) > 1) + 1)
    result = []
    for island in islands:
        best = island[counts[island] == counts[island].max()]
        # The reported depth must itself have the support we report. A mean of
        # disconnected equal-score samples need not have that support.
        winner = best[np.argmin(np.abs(best - np.median(best)))]
        result.append({'depth': float(levels[winner]), 'start': float(levels[island[0]]),
                       'end': float(levels[island[-1]]),
                       'views': [views[i].name for i in np.flatnonzero(votes[:, winner])],
                       'batches': int(counts[winner])})
    return result


def ray_layers(center, direction, levels, views, tolerance=VOXEL, diagnostics=None):
    """Return each view's zeroes and the ray intervals with corroborated depth."""
    levels = np.asarray(levels, dtype=np.float64)
    points = center + levels[:, None] * direction
    roots = {}
    for view in views:
        roots[view.name], details = _view_roots(points, levels, view)
        if diagnostics is not None:
            diagnostics[view.name] = details
    return roots, _resolve_layers(levels, views, roots, tolerance)


def front_layer_override(baseline, layers, views, tolerance=VOXEL, *, baseline_views=None):
    """Ray-only two-layer ablation. Do not fill holes or move an unsupported base hit."""
    if baseline is None:
        return None
    far = next((layer for layer in layers if layer['start'] <= baseline <= layer['end']), None)
    if far is None:
        return None

    def batch_pairs(layer):
        selected = [view for view in views if view.name in layer['views']]
        return [{selected[i].batch, selected[j].batch} for i, j in _sector_pairs(selected)]

    far_pairs = batch_pairs(far if baseline_views is None else {'views': baseline_views})
    for near in layers:
        if far['start'] - near['end'] >= 2 * tolerance and any(
                a.isdisjoint(b) for a, b in product(batch_pairs(near), far_pairs)):
            return near['depth']
    return None


def _wheel_levels(center, direction):
    moves = np.abs(direction) > 1e-12
    if (~moves & ((center < BOUNDS[0]) | (center > BOUNDS[1]))).any() or not moves.any():
        return np.empty(0)
    cuts = (BOUNDS[:, moves] - center[moves]) / direction[moves]
    start = max(0., cuts.min(axis=0).max())
    end = cuts.max(axis=0).min()
    return np.arange(np.ceil(start / RAY_STEP), np.floor(end / RAY_STEP) + 1) * RAY_STEP


def batch_map(names, batches):
    flat = [name for batch in batches for name in batch]
    if len(flat) != len(names) or set(flat) != set(names):
        raise ValueError('Inference batches must partition the training views')
    return {name: i for i, batch in enumerate(batches) for name in batch}


def _inspect_ray(xy, camera, views, baseline, raw_depth=None, source_batch=None):
    center, direction = xyz_for_ray(xy, camera)
    levels = _wheel_levels(center, direction)
    details = {}
    roots, layers = ray_layers(center, direction, levels, views, diagnostics=details) if len(levels) >= 3 else (
        {view.name: [] for view in views}, [])
    baseline_views = supported_at(baseline, views, roots) if baseline is not None else []
    replay = front_layer_override(baseline, layers, views, baseline_views=baseline_views)
    counts = Counter()
    for row in details.values():
        counts.update(row)
    result = {'roots': {key: z for key, z in roots.items() if z}, 'modes': layers,
              'sampling': dict(counts), 'mesh_z': baseline, 'mesh_depth_views': baseline_views, 'override_z': replay}
    if raw_depth is not None:
        result['raw_z'] = raw_depth
        result['raw_sector_views'] = supported_at(raw_depth, views, roots, distinct_batches=False)
        result['raw_views'] = supported_at(raw_depth, views, roots)
        result['raw_other_batch_views'] = supported_at(raw_depth, views, roots, exclude_batch=source_batch)
        result['raw_other_batch_views_2_voxels'] = supported_at(raw_depth, views, roots, 2*VOXEL, exclude_batch=source_batch)
    return result


def _summary(rows):
    counts = Counter()
    for row in rows:
        counts.update(row['sampling'])
    return {'rays': len(rows), 'mesh_depth_supported': sum(bool(row['mesh_depth_views']) for row in rows),
            'mode_count_histogram': dict(sorted(Counter(len(row['modes']) for row in rows).items())),
            'rays_with_separate_modes': sum(any(b['start'] - a['end'] >= 2*VOXEL
                 for a, b in combinations(row['modes'], 2)) for row in rows),
            'overrides': sum(row['override_z'] is not None for row in rows), 'sampling': dict(counts)}


def _raw_support_counts(rows):
    return {key: sum(bool(row[key]) for row in rows) for key in RAW_SUPPORT_KEYS}


def _track_score(rows):
    summary = {**_summary(rows), **_raw_support_counts(rows)}
    if rows:
        independent = [row for row in rows if row['raw_other_batch_views']]
        if independent:
            summary['externally_supported_witness_error_p90'] = float(np.quantile(
                [abs(row['raw_z'] - row['reference_z']) for row in independent], .9))
        baseline = np.array([abs(row['mesh_z'] - row['reference_z']) for row in rows])
        changed = np.array([row['override_z'] is not None for row in rows])
        replay = baseline.copy()
        replay[changed] = [abs(row['override_z'] - row['reference_z']) for row in rows if row['override_z'] is not None]
        summary.update(mesh_error_median_p90=np.quantile(baseline, [.5, .9]).tolist(),
                       replay_error_median_p90=np.quantile(replay, [.5, .9]).tolist(),
                       improved=int((replay < baseline).sum()), worsened=int((replay > baseline).sum()))
    return summary


def audit(project, run, candidate, trace_path, annotations):
    trace, labels = (json.loads(path.read_text()) for path in (trace_path, annotations))
    split, names, data, _ = replay_inputs(project, run, candidate)
    if names != trace['training_views'] or trace['held_out'] != split['held_out']:
        raise ValueError('The trace and depth maps must match the frozen split')
    _, _, _, neighbors, _ = load_aligned(run, split)
    group_indices(names, split, neighbors)
    with np.load(run / 'inputs.npz') as inputs:
        _, metadata = load_da3(candidate, inputs['names'], inputs['extrinsics'], inputs['intrinsics'])
    if metadata['alignment']['context'] != 'wide_triplets':
        raise ValueError('Expected the frozen wide-triplet depth maps')
    groups = {'openmvs': split['training_triplets'],
              'da3': [batch['frames'] for batch in metadata['alignment']['batches']]}
    cameras = load_cameras(project / 'temp/dense/sparse', labels['size'])
    result = {'step': RAY_STEP, 'depth_agreement': VOXEL, 'stencil_max_depth_span': BAND,
              'held_out': split['held_out'], 'inference_groups': groups, 'methods': {}}
    for method, method_data in data.items():
        mapping = batch_map(names, groups[method])
        views = [DepthView(name, angle, mapping[name], projection, depth)
                 for name, (angle, projection, depth) in zip(names, method_data['views'], strict=True)]
        central, witnesses, openings = [], [], []
        for row in trace['tracks'][method]:
            def inspect(xy_key, mesh_key):
                xy = row[xy_key]
                info = _inspect_ray(xy, cameras[row['frame']], views, row[mesh_key], row['front_z'],
                                    mapping[row['raw_source']])
                return {'frame': row['frame'], 'xy': xy, 'source': row['raw_source'], **info}

            central.append({**inspect('xy', 'mesh_first_z'), 'reference_z': row['reference_depth']})
            # Ground-truth depth belongs to the annotation ray only.
            witnesses.append(inspect('raw_on_heldout_uv', 'witness_ray_mesh_first_z'))
        for frame in trace['openings']:
            opening_rows = {(kind, *sample[kind]['xy']): sample[kind] for sample in frame['examples']
                            for kind in ('da3_only', 'nearest_shared') if kind in sample}
            for (kind, x, y), sample in sorted(opening_rows.items()):
                hit = sample['hits'].get(method, {}).get('camera_z')
                openings.append({'frame': frame['frame'], 'xy': [x, y], 'kind': kind,
                                 **_inspect_ray([x, y], cameras[frame['frame']], views, hit)})
        result['methods'][method] = {'central_summary': _track_score(central),
                                     'witness_summary': {**_summary(witnesses), **_raw_support_counts(witnesses)},
                                     'opening_summary': {kind: _summary([row for row in openings if row['kind'] == kind])
                                                         for kind in ('da3_only', 'nearest_shared')},
                                     'central': central, 'witnesses': witnesses, 'openings': openings}
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('project', 'run', 'candidate', 'trace_path', 'annotations'):
        parser.add_argument(key, type=Path)
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
