"""Test whether raw depth contradicts the RGB-identified layer on held-out tracks."""

import argparse
from collections import Counter
import json
from pathlib import Path

import cv2
import numpy as np
from scipy.stats import spearmanr

from layer_support import GRID, LAYERS, TOLERANCE, RayMesh, signed_sector_summary, view_sample
from opening_rays import unproject_hits
from score_mesh import read_mesh
from turntable_free_space import _depth_header, _sector_bit, load_depth_inputs, load_rgb_fusion_inputs
from turntable_holdout import _image_rows
from turntable_mesh_free_space import _scaled_map_channels
from turntable_spoke_symmetry import load_cameras


RGB_TIE_PX = 1.


def compare_first_hits(baseline, protected):
    hits = [value is not None and np.isfinite(value) and value > 0 for value in (baseline, protected)]
    if not all(hits):
        return ('baseline_only' if hits[0] else 'protected_only' if hits[1] else 'neither_hit'), None
    if abs(baseline - protected) <= TOLERANCE:
        return 'within_tolerance', None
    return 'distinct_layers', 'baseline' if baseline < protected else 'protected'


def paired_raw_advantage(rows):
    """Positive means the far hypothesis fits better in common views."""
    values = {}
    for row in rows:
        layers = row['layers']
        if not all(layer in layers and layers[layer]['mesh_visibility'][layer] == 'exposed'
                   and layers[layer]['bria_foreground'] for layer in LAYERS):
            continue
        far, near = (layers[layer] for layer in LAYERS)
        a, b = (sample['raw']['signed_error'] for sample in (far, near))
        if far['xy'] != near['xy'] and a is not None and b is not None:
            values.setdefault(str(row['sector']), []).append(abs(b) - abs(a))
    by_sector = {s: {'views': len(d), 'median': float(np.median(d))} for s, d in sorted(values.items())}
    return {'views': sum(map(len, values.values())), 'sectors': len(values), 'by_sector': by_sector,
            'sector_balanced_median': float(np.median([s['median'] for s in by_sector.values()])) if values else None}


def summarize(rows):
    distinct = [row for row in rows if row['depth_status'] == 'distinct_layers']
    rank_inputs = [(row['near_behind_sector_fraction'], row['near_minus_far_rgb_error_px']) for row in distinct
                   if row['near_behind_sector_fraction'] is not None and row['near_minus_far_rgb_error_px'] is not None]
    rho = None
    if len(rank_inputs) >= 3:
        signal, rgb = np.asarray(rank_inputs).T
        if np.ptp(signal) > 0 and np.ptp(rgb) > 0:
            rho = float(spearmanr(signal, rgb).statistic)
    decisions = Counter()
    for row in distinct:
        rgb = row['near_minus_far_rgb_error_px']
        raw = row['paired_raw_advantage']['sector_balanced_median']
        if rgb is None:
            decisions['no_rgb_transfer'] += 1
        elif raw is None:
            decisions['no_common_raw'] += 1
        elif abs(rgb) <= RGB_TIE_PX:
            decisions['rgb_tie'] += 1
        elif abs(raw) <= TOLERANCE:
            decisions['raw_tie'] += 1
        else:
            decisions['agreement' if (rgb > 0) == (raw > 0) else 'disagreement'] += 1
    return {'tracks': len(rows), 'depth_status': Counter(r['depth_status'] for r in rows),
            'near_signal_vs_rgb': {'paired': len(rank_inputs), 'spearman_rho': rho},
            'paired_raw_preference': decisions}


def check_raw_headers(raw, entries):
    model = {name: int(row.split()[0]) for _, name, row, _ in _image_rows(raw / 'dense/sparse/images.txt')}
    if entries.keys() != model.keys():
        raise ValueError('Raw DMaps must match the restricted COLMAP model')
    allowed = set(model.values())
    for name, (_, data, _, _) in entries.items():
        _, begin, end = _depth_header(data, data[:2] == b'D2')
        ids = np.frombuffer(data[begin:end], dtype='<u4').tolist()
        if not ids or ids[0] != model[name] or not set(ids) <= allowed:
            raise ValueError(f'{name} DMap cites a reference or neighbor outside the training model')


def target_error(point, camera, endpoint):
    r, t, k = camera
    if (r @ point + t)[2] <= 0:
        return None
    projected, _ = cv2.projectPoints(point[None, :], cv2.Rodrigues(r)[0], t, k, None)
    uv = projected.reshape(2)
    return float(np.linalg.norm(uv - endpoint)) if np.isfinite(uv).all() else None


def changed_spoke_regions(mask, baseline, protected):
    """Inventory measurable layer changes without using raw depth or RGB endpoints."""
    if mask.shape != baseline.shape or mask.shape != protected.shape:
        raise ValueError('Annotation mask and both depth rasters must share the same grid')
    paired = mask & np.isfinite(baseline) & np.isfinite(protected) & (baseline > 0) & (protected > 0)
    signed = np.zeros_like(baseline)
    np.subtract(baseline, protected, where=paired, out=signed)
    changed = np.abs(signed) > TOLERANCE
    _, _, stats, _ = cv2.connectedComponentsWithStats(changed.astype(np.uint8), connectivity=8)
    return {'paired_pixels': int(paired.sum()), 'protected_nearer_pixels': int((signed > TOLERANCE).sum()),
            'baseline_nearer_pixels': int((signed < -TOLERANCE).sum()),
            'region_sizes_pixels': sorted(stats[1:, cv2.CC_STAT_AREA].tolist(), reverse=True)}


def spoke_inventory(annotations, raster, held_out):
    labels = json.loads(annotations.read_text())
    if labels['size'] != list(GRID) or not labels['frames'].keys() <= set(held_out):
        raise ValueError('Expected only held-out spoke labels in the Dense grid')
    report = {}
    for frame, polygons in labels['frames'].items():
        mask = np.zeros(GRID[::-1], np.uint8)
        cv2.fillPoly(mask, [np.asarray(poly, np.int32) for poly in polygons['spoke']], 1)
        baseline, protected = (np.load(raster / f'{tag}-{Path(frame).stem}.npy')
                               for tag in ('baseline', 'gap_0.04_bria_4'))
        report[frame] = changed_spoke_regions(mask != 0, baseline, protected)
    return report


def audit(project, raw, rgb, tracks, baseline, protected, frame, annotations=None, raster=None):
    split = json.loads((raw / 'split.json').read_text())
    if split != json.loads((rgb / 'split.json').read_text()):
        raise ValueError('Raw and RGB workspaces must have the same holdout')
    frozen = json.loads(tracks.read_text())
    track = frozen['frames'][frame]
    target = track['target']
    if frame == target or not {frame, target} <= set(split['held_out']):
        raise ValueError('Both images of every evaluated track must be withheld')
    if frozen['image_size'] != list(GRID) or not track['probes']:
        raise ValueError('Expected frozen tracks in the Dense grid')
    entries, _ = load_depth_inputs(raw)
    check_raw_headers(raw, entries)
    cameras = load_cameras(project / 'temp/dense/sparse', GRID)
    r, t, k = cameras[frame]
    center = -r.T @ t
    meshes, limits = {}, {}
    for name, path in (('baseline', baseline), ('protected', protected)):
        vertices, faces = read_mesh(path)
        limits[name] = float(np.max(vertices @ r[2] + t[2]) + 1e-7)
        meshes[name] = RayMesh(vertices, faces)

    records, candidates = [], []
    for index, probe in enumerate(track['probes']):
        xy, end = np.asarray(probe['start']), np.asarray(probe['end'])
        direction = unproject_hits(xy[None, :], np.ones(1), r, t, k)[0] - center
        hits = {name: mesh.first_depth(center, direction, limits[name]) for name, mesh in meshes.items()}
        depth_status, near_variant = compare_first_hits(hits['baseline'], hits['protected'])
        rgb_error = {name: target_error(center + z * direction, cameras[target], end) if z is not None else None
                     for name, z in hits.items()}
        record = {'track': index, 'start': xy.tolist(), 'end': end.tolist(), 'depth_status': depth_status,
                  'first_hit_depth': hits, 'rgb_transfer_error_px': rgb_error, 'near_variant': near_variant,
                  'near_minus_far_rgb_error_px': None}
        records.append(record)
        if near_variant is not None:
            far_variant = 'baseline' if near_variant == 'protected' else 'protected'
            if all(z is not None for z in rgb_error.values()):
                record['near_minus_far_rgb_error_px'] = rgb_error[near_variant] - rgb_error[far_variant]
            points = np.asarray([center + hits[name] * direction for name in (far_variant, near_variant)])
            candidates.append((record, points, {'far': meshes[far_variant], 'near': meshes[near_variant]}, []))

    if candidates:
        filtered, views, masks, _ = load_rgb_fusion_inputs(project, rgb)
        for (name, (_, _, _, projection)), (angle, _, _), mask in zip(filtered.items(), views, masks, strict=True):
            _, data, depths, raw_projection = entries[name]
            if not np.array_equal(raw_projection, projection):
                raise ValueError(f'Raw and RGB DMaps disagree on calibration for {name}')
            measured, _ = _scaled_map_channels(data, depths)
            sector = _sector_bit(angle).bit_length() - 1
            for _, points, pair, rows in candidates:
                layers = view_sample(points, projection, measured, None, None, mask, None, pair)
                rows.append({'sector': sector, 'layers': layers})
        for record, _, _, rows in candidates:
            near = signed_sector_summary(rows)
            count = near['measured_sectors']
            record['near_signed_raw'] = near
            record['near_behind_sector_fraction'] = near['behind_sectors'] / count if count else None
            record['paired_raw_advantage'] = paired_raw_advantage(rows)
    report = {'source_frame': frame, 'target_frame': target, 'sector_start_degrees': split['sector_start_degrees'],
              'sector_width_degrees': split['sector_width_degrees'], 'training_headers_checked': len(entries),
              'depth_tolerance': TOLERANCE, 'rgb_tie_pixels': RGB_TIE_PX, 'summary': summarize(records), 'tracks': records}
    if bool(annotations) != bool(raster):
        raise ValueError('Supply both --annotations and --raster for the spoke inventory')
    if annotations:
        report['spoke_geometry_inventory'] = spoke_inventory(annotations, raster, split['held_out'])
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'raw', 'rgb', 'tracks', 'baseline', 'protected'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--frame', default='frame_0067.png')
    parser.add_argument('--annotations', type=Path)
    parser.add_argument('--raster', type=Path, help='archived combined-trim raster directory')
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
