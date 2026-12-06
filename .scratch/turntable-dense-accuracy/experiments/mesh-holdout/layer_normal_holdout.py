"""Compare raw depth and DMap normals on the same frozen RGB layer probes."""

import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess

import cv2
import numpy as np

from layer_rgb_holdout import RGB_TIE_PX, check_raw_headers, compare_first_hits
from layer_support import GRID, LAYERS, TOLERANCE, RayMesh, signed_sector_summary, view_sample
from one_sided_patch import decode_normals
from opening_rays import unproject_hits
from score_mesh import read_mesh
from turntable_free_space import _depth_header, _depth_map, _sector_bit, load_depth_inputs, load_rgb_fusion_inputs
from turntable_mesh_free_space import _scaled_map_channels
from turntable_spoke_symmetry import load_cameras


NORMAL_CONTRAST_SCALE_DEG = 30.
NORMAL_TIE_DEG = 10.
NORMAL_SOURCES = ('openmvs', 'pcl')


def normal_error(normal, reference):
    n, r = np.asarray(normal, dtype=np.float64), np.asarray(reference, dtype=np.float64)
    denom = np.linalg.norm(n) * np.linalg.norm(r)
    if not np.isfinite(denom) or denom < 1e-12:
        return None
    return float(np.degrees(np.arccos(np.clip(abs(np.dot(n, r)) / denom, 0., 1.))))


def anchor_preference(deltas):
    if len(deltas) != 2 or any(value is None or not np.isfinite(value) for value in deltas):
        return 'missing'
    signs = [np.sign(value) if abs(value) > RGB_TIE_PX else 0 for value in deltas]
    if 0 in signs:
        return 'ambiguous'
    if signs[0] != signs[1]:
        return 'conflict'
    return 'far' if signs[0] > 0 else 'near'


def paired_scores(rows):
    def aggregate(sources):
        views = [r for r in rows if all(r['angles'][name] is not None for name in sources)]
        sectors = {}
        for row in views:
            sector = sectors.setdefault(str(row['sector']), {'raw_advantage': []})
            depth = row['depth_advantage']
            sector['raw_advantage'].append(depth)
            for name in sources:
                angle = row['angles'][name]
                sector.setdefault(f'{name}_angle_advantage_deg', []).append(angle)
                sector.setdefault(f'{name}_joint_advantage', []).append(depth + TOLERANCE * angle / NORMAL_CONTRAST_SCALE_DEG)
        medians = {s: {k: float(np.median(v)) for k, v in row.items()} for s, row in sectors.items()}
        fields = ('raw_advantage', *(f'{s}_{suffix}' for s in sources for suffix in ('angle_advantage_deg', 'joint_advantage')))
        return {'views': len(views), 'sectors': len(sectors), **{
            key: float(np.median([m[key] for m in medians.values()])) if medians else None for key in fields},
            'by_sector': medians}

    return {'all_raw': aggregate(()), **{f'{name}_subset': aggregate((name,)) for name in NORMAL_SOURCES},
            'common': aggregate(NORMAL_SOURCES)}


def pcl_normals(xyz, executable):
    height, width, channels = xyz.shape
    if channels != 3:
        raise ValueError('Expected an organized camera-space XYZ grid')
    result = subprocess.run([str(executable), str(width), str(height)], check=True, capture_output=True,
                            input=np.ascontiguousarray(xyz, dtype='<f4').tobytes())
    if len(result.stdout) != height * width * 12:
        raise ValueError('Expected a float32 PCL normal triple at each pixel')
    return np.frombuffer(result.stdout, '<f4').reshape(xyz.shape)


def openmvs_channels(data, shape):
    if not data[2] & 2:
        return None
    packed = data[:2] == b'D2'
    _, _, header = _depth_header(data, packed)
    pixel_count = int(np.prod(shape))
    offset = header + 21 * 8 + pixel_count * (2 if packed else 4)
    channels, dtype = (2, '<i2') if packed else (3, '<f4')
    return np.frombuffer(data, dtype, count=pixel_count * channels, offset=offset).reshape(*shape, channels)


def sample_openmvs(channels, x, y):
    if channels is None:
        return np.zeros(3)
    pixel = channels[y, x]
    return decode_normals(pixel.reshape(1, 2))[0] if len(pixel) == 2 else pixel


def project_pair(points, camera):
    r, t, k = camera
    camera_points = points @ r.T + t
    if np.any(camera_points[:, 2] <= 0):
        return None
    hom = camera_points @ k.T
    uv = hom[:, :2] / hom[:, 2, None]
    return uv if np.isfinite(uv).all() else None


def read_frozen(path, held_out):
    archive = json.loads(path.read_text())
    frozen, checked = archive['intermediate_video_all_positive_corners'], archive['held_out_pose_check']
    first, *sources, last = frozen['tracking_frames']
    if (frozen['image_size'] != list(GRID) or not set([first, *sources, last]) <= held_out
            or not frozen['frames'].keys() <= set(sources)):
        raise ValueError('Every frozen RGB view must be held out at the Dense grid')
    rows = {row['id']: (frame, row) for frame, data in frozen['frames'].items() for row in data['tracks']}
    accepted = [rows[group[0]] for group in checked['verified_clusters']]
    if not accepted or any(row['status'] != 'rgb_accepted' or checked['track_checks'][row['id']]['status'] != 'pose_agreement'
                           for _, row in accepted):
        raise ValueError('Expected frozen RGB and pose checks for each tested track')
    return (first, last), accepted


def first_hit_pair(track, frame, anchors, cameras, meshes, vertices):
    r, t, k = cameras[frame]
    center = -r.T @ t
    xy = np.asarray(track['start'])
    ray = unproject_hits(xy[None, :], np.ones(1), r, t, k)[0] - center
    hits = {name: mesh.first_normal(center, ray, float(np.max(vertices[name] @ r[2] + t[2]) + 1e-7))
            for name, mesh in meshes.items()}
    depths = {name: float(hit[0]) if hit is not None else None for name, hit in hits.items()}
    status, near = compare_first_hits(depths['baseline'], depths['protected'])
    row = {'id': track['id'], 'frame': frame, 'start': track['start'], 'depth_status': status, 'first_hit_depth': depths,
           'near_variant': near, 'rgb_preference': 'not_compared'}
    if near is None:
        return row, None
    names = ('baseline', 'protected') if near == 'protected' else ('protected', 'baseline')
    points = np.asarray([center + depths[name] * ray for name in names])
    normals = np.asarray([hits[name][1] for name in names])
    endpoints = tuple(track[key]['endpoint'] for key in ('anchor_start', 'anchor_end'))
    comparisons = {}
    for anchor, observed in zip(anchors, endpoints, strict=True):
        uv = project_pair(points, cameras[anchor])
        if uv is None:
            comparisons[anchor] = {'end': observed, 'advantage_px': None, 'hypothesis_separation_px': None}
            continue
        a, b = np.linalg.norm(uv - observed, axis=1)
        comparisons[anchor] = {'end': observed, 'far_error_px': float(a), 'near_error_px': float(b),
                               'advantage_px': float(b - a), 'hypothesis_separation_px': float(np.linalg.norm(uv[0] - uv[1]))}
    row['rgb_anchors'] = comparisons
    preference = anchor_preference([anchor['advantage_px'] for anchor in comparisons.values()])
    if preference != 'missing' and any(a['hypothesis_separation_px'] <= RGB_TIE_PX for a in comparisons.values()):
        preference = 'geometrically_unresolved'
    row['rgb_preference'] = preference
    return row, (row, points, normals, dict(zip(LAYERS, (meshes[name] for name in names), strict=True)), [], [])


def sample_pair(layers, normal_world, rotation, openmvs, pcl, sector, frame):
    if not all(name in layers and layers[name]['mesh_visibility'][name] == 'exposed'
               and layers[name]['bria_foreground'] for name in LAYERS):
        return None
    far, near = [layers[name] for name in LAYERS]
    residuals = [sample['raw']['signed_error'] for sample in (far, near)]
    if far['xy'] == near['xy'] or any(value is None for value in residuals):
        return None
    normal_pixels = [
        {'openmvs': normal_error(normal, sample_openmvs(openmvs, x, y)), 'pcl': normal_error(normal, pcl[y, x])}
        for (x, y), normal in zip((far['xy'], near['xy']), normal_world @ rotation.T, strict=True)
    ]
    left, right = normal_pixels
    return {'frame': frame, 'sector': sector, 'depth_advantage': abs(residuals[1]) - abs(residuals[0]),
            'signed_raw_errors': dict(zip(LAYERS, residuals, strict=True)),
            'normal_errors_deg': dict(zip(LAYERS, normal_pixels, strict=True)),
            'angles': {name: right[name] - left[name] if None not in (left[name], right[name]) else None
                       for name in NORMAL_SOURCES}}


def prefer(value, margin):
    if value is None:
        return 'missing'
    return 'far' if value > margin else 'near' if value < -margin else 'tie'


def compare_methods(rows):
    counts = {}
    for row in rows:
        rgb = row['rgb_preference']
        if rgb not in LAYERS:
            continue
        for name, scope in row['scores'].items():
            for key, value in scope.items():
                if not key.endswith(('_advantage', '_advantage_deg')):
                    continue
                favored = prefer(value, NORMAL_TIE_DEG if key.endswith('_deg') else TOLERANCE)
                label = ('correct' if favored == rgb else 'wrong') if favored in LAYERS else favored
                counts.setdefault(name, {}).setdefault(key, Counter())[label] += 1
    return counts


def audit(project, raw, rgb, frozen, baseline, protected, pcl_helper):
    split = json.loads((raw / 'split.json').read_text())
    if split != json.loads((rgb / 'split.json').read_text()):
        raise ValueError('Raw and RGB DMaps must share the same holdout')
    anchors, tracks = read_frozen(frozen, set(split['held_out']))
    entries, _ = load_depth_inputs(raw)
    check_raw_headers(raw, entries)
    cameras = load_cameras(project / 'temp/dense/sparse', GRID)
    meshes, vertices = {}, {}
    for name, path in (('baseline', baseline), ('protected', protected)):
        vertices[name], faces = read_mesh(path)
        meshes[name] = RayMesh(vertices[name], faces)
    rows, prepared = [], []
    for source, track in tracks:
        row, setup = first_hit_pair(track, source, anchors, cameras, meshes, vertices)
        rows.append(row)
        if setup is not None:
            prepared.append(setup)
    filtered, views, masks, _ = load_rgb_fusion_inputs(project, rgb)
    for (frame, (_, _, _, projection)), (angle, _, _), mask in zip(filtered.items(), views, masks, strict=True):
        _, data, stored, raw_projection = entries[frame]
        if not np.array_equal(raw_projection, projection):
            raise ValueError(f'Raw and RGB DMap projection differs for {frame}')
        measured, _ = _scaled_map_channels(data, stored)
        _, _, _, k, rotation, _ = _depth_map(data)
        y, x = np.indices(measured.shape)
        pixels = np.stack((x, y, np.ones_like(x)), axis=-1)
        xyz = (pixels @ np.linalg.inv(k).T) * np.where((measured > 0) & ~mask, measured, np.nan)[..., None]
        maps = (openmvs_channels(data, measured.shape), pcl_normals(xyz, pcl_helper))
        sector = _sector_bit(angle).bit_length() - 1
        for _, points, normals, pair, depth_rows, samples in prepared:
            layers = view_sample(points, projection, measured, None, None, mask, None, pair)
            depth_rows.append({'sector': sector, 'layers': layers})
            sample = sample_pair(layers, normals, rotation, *maps, sector, frame)
            if sample is not None:
                samples.append(sample)
    for row, _, _, _, depth_rows, samples in prepared:
        row['near_raw'] = signed_sector_summary(depth_rows)
        row['scores'] = paired_scores(samples)
        row['paired_views'] = samples
    return {'training_views': len(entries), 'tracks': len(rows), 'anchors': anchors, 'raw_depth_margin': TOLERANCE,
            'normal_only_margin_deg': NORMAL_TIE_DEG, 'normal_contrast_scale_deg': NORMAL_CONTRAST_SCALE_DEG,
            'rgb_margin_px': RGB_TIE_PX, 'depth_status': Counter(row['depth_status'] for row in rows),
            'rgb_labels': Counter(row['rgb_preference'] for row in rows), 'method_comparison': compare_methods(rows),
            'rays': rows}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'raw', 'rgb', 'frozen', 'baseline', 'protected', 'pcl_helper'):
        parser.add_argument(arg, type=Path)
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))
