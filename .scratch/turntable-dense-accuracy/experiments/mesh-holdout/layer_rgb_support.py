"""Compare two exact mesh layers using paired training RGB, not their DMap values."""

import argparse
from collections import Counter
from itertools import combinations
import json
from pathlib import Path

import cv2
import numpy as np

from layer_normal_holdout import first_hit_pair, read_frozen
from layer_rgb_holdout import check_raw_headers
from layer_support import GRID, LAYERS, TOLERANCE, RayMesh, visibility
from one_sided_patch import OFFSETS, center_side, masked_ncc, sample
from score_mesh import read_mesh
from turntable_free_space import _angle_distance, _read_image, _sector_bit, load_depth_inputs
from turntable_mesh_free_space import _scaled_map_channels
from turntable_spoke_symmetry import load_cameras


MIN_PATCH_PIXELS = 24
PATCH_SHAPE = (9, 9)
CENTER = (4, 4)
MODES = ('full', 'count_matched', 'one_side')
MIN_BASELINE, MAX_BASELINE = 30., 60.
PARALLAX_PX = 1.
DEFAULT_PROBES = ('frame_0065.png:17', 'frame_0065.png:10')


def chart_points(xy, depths, camera, normal):
    """Back-project one common pixel stencil onto parallel planes at the candidate depths."""
    r, t, k = camera
    uv = np.asarray(xy) + OFFSETS
    kinv = np.linalg.inv(k)
    rays = np.column_stack((uv, np.ones(len(uv)))) @ kinv.T
    denom = rays @ normal
    z = np.divide(denom[len(rays) // 2] * np.asarray(depths)[:, None], denom,
                  where=np.abs(denom) > 1e-6, out=np.full((len(depths), len(rays)), np.nan))
    z[z <= 0.] = np.nan
    return (rays * z[..., None] - t) @ r


def paired_patch_scores(source, target, source_valid, target_valid, source_edges, target_edges):
    """Equalize stencil offsets across hypotheses and cameras before comparing ZNCC."""
    use = (source_valid & target_valid).all(axis=0)
    result = {'status': 'insufficient_common_patch'}
    if use.sum() < MIN_PATCH_PIXELS or not use[CENTER]:
        return result

    def score(pixels):
        ncc = masked_ncc(source.reshape(2, -1), target.reshape(2, -1), np.broadcast_to(pixels.ravel(), (2, 81)))
        if not np.isfinite(ncc).all():
            return None
        return {'pixels': int(pixels.sum()), 'ncc': ncc.tolist(), 'advantage': float(ncc[1] - ncc[0])}

    full = score(use)
    if full is None:
        return {'status': 'flat_patch'}
    result['full'] = full
    blocked = (source_edges | target_edges).any(axis=0) | ~use
    if blocked[CENTER]:
        return {**result, 'status': 'center_on_edge'}
    one_side = center_side(blocked[None, ...])[0]
    count = int(one_side.sum())
    if count < MIN_PATCH_PIXELS:
        return {**result, 'status': 'insufficient_one_side'}
    order = np.argsort(np.sum(OFFSETS**2, axis=1), kind='stable')
    keep = order[use.ravel()[order]][:count]
    control = np.zeros_like(use)
    control.flat[keep] = True
    result['count_matched'] = score(control)
    result['one_side'] = score(one_side)
    return {**result, 'status': 'scored' if result['count_matched'] and result['one_side'] else 'flat_control_or_one_side'}


def sector_summary(rows):
    group = {}
    for row in rows:
        if row['advantage'] is not None:
            group.setdefault(tuple(sorted(row['sectors'])), []).append(row['advantage'])
    medians = {f'{s[0]}:{s[1]}': float(np.median(values)) for s, values in sorted(group.items())}
    return {'scored_pairs': sum(map(len, group.values())), 'sector_pairs': len(group),
            'balanced_median': float(np.median(list(medians.values()))) if medians else None, 'sectors': medians}


def project(points, camera):
    r, t, k = camera
    xyz = points @ r.T + t
    homog = xyz @ k.T
    with np.errstate(invalid='ignore', divide='ignore'):
        uv = homog[..., :2] / homog[..., 2, None]
    return uv, xyz[..., 2]


def chart_parallax(points, normal, source, target):
    """Project the same training pixel through both planes, then compare their destinations."""
    uv, _ = project(points[1], source)
    r, t, k = source
    center = -r.T @ t
    ray = np.linalg.solve(k, np.r_[uv, 1.]) @ r
    denom = float(normal @ ray)
    if abs(denom) < 1e-8:
        return None
    distances = ((points - center) @ normal) / denom
    if (distances <= 0).any():
        return None
    xy, z = project(center + distances[:, None] * ray, target)
    return float(np.linalg.norm(xy[0] - xy[1])) if np.isfinite(xy).all() and (z > 0).all() else None


def read_training_rgb(project, image_dir, training):
    result = {}
    for frame in sorted(training):
        image = _read_image(image_dir / frame, cv2.IMREAD_GRAYSCALE)
        original = _read_image(project / 'temp/images_scaled' / frame, cv2.IMREAD_GRAYSCALE)
        native = _read_image(project / 'temp/image_masks' / f'{frame}.png', cv2.IMREAD_GRAYSCALE)
        if native.shape != image.shape or not np.array_equal(original, image):
            raise ValueError(f'Training RGB and BRIA must share the registered grid for {frame}')
        gray = cv2.resize(image, GRID, interpolation=cv2.INTER_AREA)
        foreground = (cv2.resize(native, GRID, interpolation=cv2.INTER_AREA) != 0).astype(np.uint8)
        edges = cv2.Canny(cv2.GaussianBlur(gray, (3, 3), .7), 35, 75, L2gradient=True)
        result[frame] = (gray.astype(np.float32), foreground, edges)
    return result


def sample_chart(chart, camera, images):
    uv, z = project(chart, camera)
    return sample_projected(uv, z, images)


def sample_projected(uv, z, images):
    width, height = GRID
    safe = np.isfinite(uv).all(axis=-1) & (z > 0) & ((uv >= 0) & (uv < [width - 1, height - 1])).all(axis=-1)
    clean = np.where(safe[..., None], uv, 0.)
    gray, foreground, edge = images
    # All four bilinear neighbors must be foreground, not just the nearest pixel.
    x, y = np.floor(clean).astype(int).transpose(2, 0, 1)
    fg = foreground[y, x] & foreground[y + 1, x] & foreground[y, x + 1] & foreground[y + 1, x + 1]
    valid = safe & (fg != 0)
    shape = (uv.shape[0], *PATCH_SHAPE)
    values = sample(gray, clean, cv2.INTER_LINEAR).reshape(shape)
    edges = (sample(edge, clean, cv2.INTER_NEAREST) != 0).reshape(shape)
    return values, valid.reshape(shape), edges, clean.reshape(*shape, 2)


def center_visible(points, meshes, camera, foreground):
    uv, zs = project(points, camera)
    r, t, _ = camera
    origin = -r.T @ t
    details = {}
    for name, point, z, xy in zip(LAYERS, points, zs, uv, strict=True):
        if not np.isfinite(xy).all() or z <= 0:
            details[name] = {'status': 'outside'}
            continue
        x, y = np.rint(xy).astype(int)
        if not (0 <= x < GRID[0] and 0 <= y < GRID[1]):
            details[name] = {'status': 'outside'}
            continue
        hit = meshes[name].first_depth(origin, (point - origin) / z, float(z + TOLERANCE))
        status = visibility(hit, z)
        if status == 'exposed' and not foreground[y, x]:
            status = 'background'
        details[name] = {'status': status, 'xy': [int(x), int(y)], 'uv': xy.tolist(), 'z': float(z)}
    return details


def paired_summary(rows):
    def summarize(subset, mode):
        return sector_summary([{'sectors': row['sectors'], 'advantage': row[mode]['advantage'] if row.get(mode) else None}
                               for row in subset])

    common = [r for r in rows if r['status'] == 'scored']
    full = [r for r in rows if r.get('full')]

    def separated(subset):
        return [r for r in subset if all(p is not None and p > PARALLAX_PX for p in r['warp_separation_px'])]

    grid = [r['min_unique_pixels_full'] for r in full]
    return {'full_all': summarize(rows, 'full'),
            'full_with_parallax': summarize(separated(full), 'full'),
            'min_unique_pixels_full_0_50_100': np.percentile(grid, [0, 50, 100]).tolist() if grid else None,
            'same_pairs': {mode: summarize(common, mode) for mode in MODES},
            'same_pairs_with_parallax': {mode: summarize(separated(common), mode) for mode in MODES},
            'patch_statuses': Counter(r['status'] for r in rows)}


def score_chart(chart, points, normal_world, entries, cameras, training_rgb, angles, with_pairs):
    projected = {frame: sample_chart(chart, cameras[frame], training_rgb[frame]) for frame in entries}
    rows = []
    for a, b in combinations(entries, 2):
        arc = _angle_distance(angles[a], angles[b])
        if not MIN_BASELINE <= arc <= MAX_BASELINE:
            continue
        sample_a, valid_a, edges_a, uv_a = projected[a]
        sample_b, valid_b, edges_b, uv_b = projected[b]
        score = paired_patch_scores(sample_a, sample_b, valid_a, valid_b, edges_a, edges_b)
        common = (valid_a & valid_b).all(axis=0)
        min_unique = min(len(np.unique(np.rint(uv[common]).astype(int), axis=0))
                         for uv in (*uv_a, *uv_b))
        rows.append({'views': [a, b], 'sectors': [_sector_bit(angles[k]).bit_length() - 1 for k in (a, b)],
                     'angle_separation_degrees': arc, 'min_unique_pixels_full': min_unique,
                     'warp_separation_px': [chart_parallax(points, normal_world, cameras[x], cameras[y])
                                            for x, y in ((a, b), (b, a))], **score})
    return {'summary': paired_summary(rows), **({'pairs': rows} if with_pairs else {})}


def depth_patch(depth, sample):
    if sample['status'] != 'exposed':
        return None
    x, y = sample['xy']
    patch = depth[max(0, y - 1):y + 2, max(0, x - 1):x + 2]
    valid = np.isfinite(patch) & (patch > 0.)
    center = depth[y, x]
    h, v = valid[:, 1:] & valid[:, :-1], valid[1:] & valid[:-1]
    steps = np.abs(np.concatenate((patch[:, 1:][h] - patch[:, :-1][h], patch[1:][v] - patch[:-1][v])))
    return {'valid_3x3': int(valid.sum()), 'center_error': float(center - sample['z']) if center > 0 and np.isfinite(center) else None,
            'max_neighbor_jump': float(steps.max()) if len(steps) else None}


def append_depth_trace(raw, results, cameras):
    entries, _ = load_depth_inputs(raw)
    check_raw_headers(raw, entries)
    for name, (_, data, stored, projection) in entries.items():
        if not any(name in report['views'] for report in results):
            continue
        r, t, k = cameras[name]
        if stored.shape != GRID[::-1] or not np.allclose(k @ np.column_stack((r, t)), projection, rtol=1e-6, atol=1e-5):
            raise ValueError(f'Post-score DMap trace is not calibrated on the RGB grid for {name}')
        depth, _ = _scaled_map_channels(data, stored)
        for report in results:
            if name in report['views']:
                view = report['views'][name]
                view['raw_depth_diagnostic'] = {label: depth_patch(depth, details) for label, details in view['centers'].items()}


def audit(project, raw, rgb, frozen, baseline, protected, ids, with_pairs=False):
    split = json.loads((rgb / 'split.json').read_text())
    if split != json.loads((raw / 'split.json').read_text()):
        raise ValueError('RGB and raw workspaces disagree on training and holdout')
    training, withheld = set(split['training']), set(split['held_out'])
    if training & withheld:
        raise ValueError('Training and held-out views overlap')
    anchors, tracks = read_frozen(frozen, withheld)
    selected = [(name, row) for name, row in tracks if row['id'] in ids]
    if set(ids) != {row['id'] for _, row in selected}:
        raise ValueError('Every requested RGB reference must already be frozen')
    cameras = load_cameras(project / 'temp/dense/sparse', GRID)
    training_rgb = read_training_rgb(project, rgb / 'dense/images', training)
    vertices, meshes = {}, {}
    for name, path in (('baseline', baseline), ('protected', protected)):
        vertices[name], faces = read_mesh(path)
        meshes[name] = RayMesh(vertices[name], faces)

    reports = []
    for source, track in selected:
        reference, pair = first_hit_pair(track, source, anchors, cameras, meshes, vertices)
        if pair is None:
            raise ValueError('The two frozen hypotheses must remain distinct')
        _, points, normals, paired_meshes, _, _ = pair
        near = reference['near_variant']
        depths = [reference['first_hit_depth'][name] for name in ('protected' if near == 'baseline' else 'baseline', near)]
        details = {frame: {'centers': center_visible(points, paired_meshes, cameras[frame], data[1])}
                   for frame, data in training_rgb.items()}
        paired = [frame for frame, row in details.items() if all(x['status'] == 'exposed' for x in row['centers'].values())]
        rotation = cameras[source][0]
        charts = {'frontoparallel': np.array([0., 0., 1.]), 'far_tangent': rotation @ normals[0],
                  'near_tangent': rotation @ normals[1]}
        reports.append({'reference': reference, 'common_exposed_training_views': len(paired), 'views': details,
                        'orientations': {key: score_chart(chart_points(track['start'], depths, cameras[source], normal),
                                                          points, normal @ rotation, paired, cameras, training_rgb,
                                                          split['angles_degrees'], with_pairs)
                                         for key, normal in charts.items()}})
    append_depth_trace(raw, reports, cameras)
    return {'rgb_training_views': len(training), 'rgb_anchor_labels_only': anchors,
            'angular_range_degrees': [MIN_BASELINE, MAX_BASELINE],
            'minimum_patch_pixels': MIN_PATCH_PIXELS, 'parallax_audit_px': PARALLAX_PX, 'tracks': reports}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'raw', 'rgb', 'frozen', 'baseline', 'protected'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--ids', nargs='+', default=DEFAULT_PROBES)
    parser.add_argument('--with-pairs', action='store_true', help='include the individual training pair scores')
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
