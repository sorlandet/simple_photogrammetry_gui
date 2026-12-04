"""Measure motion evidence at the pixels that produced selected Dense points."""

import argparse
import json
from pathlib import Path
import sys
from typing import NamedTuple

import cv2
import numpy as np
from scipy.spatial import cKDTree

repo = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(repo / 'python'))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'axis-bundle-adjustment'))
from score_dense import load_model
from turntable_free_space import _angle_distance, _confidence_map
from turntable_holdout import _read_cloud
from turntable_motion_fusion import MotionRejection, load_motion_inputs, motion_diagnostics, motion_weights


class Pixel(NamedTuple):
    image_index: int
    frame: int
    x: int
    y: int


def read_clusters(stream, selected, point_count):
    """Keep the selected rows, verifying the trace covers the PLY in order."""
    clusters = {}
    index = 0
    for line in stream:
        if line.startswith('#'):
            continue
        point, *values = map(int, line.split())
        if point != index or not values or len(values) % 4:
            raise ValueError(f'Malformed or out of order pixel trace for point {index}')
        if point in selected:
            pixels = [Pixel(*values[i:i + 4]) for i in range(0, len(values), 4)]
            if len(set(pixels)) != len(pixels) or any(min(pixel) < 0 for pixel in pixels):
                raise ValueError(f'Invalid pixel lineage for point {point}')
            clusters[point] = pixels
        index += 1
    if index != point_count or clusters.keys() != selected:
        raise ValueError('Pixel trace and dense cloud have different point records')
    return clusters


def select_pairs(probes, reference, pixels, depth, radius=1.5):
    """Choose the erroneously near point and its closest agreement in image space."""
    rows = np.flatnonzero((depth > 0) & np.isfinite(depth) & np.isfinite(pixels).all(axis=1))
    neighborhoods = cKDTree(pixels[rows]).query_ball_point(probes, radius)
    pairs = []
    for index, (probe, truth, nearby) in enumerate(zip(probes, reference, neighborhoods)):
        if not nearby or not np.isfinite(truth) or truth <= 0:
            continue
        candidates = rows[nearby]
        front = min(candidates, key=lambda row: (depth[row], row))
        if depth[front] >= .98 * truth:
            continue
        agreeing = candidates[abs(depth[candidates] - truth) <= .01 * truth]
        if agreeing.size:
            nearest = min(agreeing, key=lambda row: (np.sum((pixels[row] - probe)**2), row))
            pairs.append((index, int(front), int(nearest)))
    return pairs


def investigate_pixels(clusters, cloud, source, gate, training):
    views, inputs, flows, grid = load_motion_inputs(source)
    frame_ids = {pixel.frame for members in clusters.values() for pixel in members}
    motion = {}
    for frame in sorted(frame_ids):
        forward, backward = (motion_diagnostics(frame, direction, views, flows, grid) for direction in (1, -1))
        old = _confidence_map(inputs[frame][2], views[frame].depth)
        gated = (gate / inputs[frame][1].name).read_bytes()
        new = _confidence_map(gated, views[frame].depth)
        motion[frame] = forward, backward, old, new

    result = {}
    for point, pixels in clusters.items():
        world = []
        evidence = []
        for pixel in pixels:
            view = views[pixel.frame]
            name, _, _ = inputs[pixel.frame]
            if training[pixel.image_index] != name:
                raise ValueError(f'Incorrect view index for point {point}: {pixel}')
            x, y = pixel.x, pixel.y
            depth = view.depth[y, x]
            if not np.isfinite(depth) or depth <= 0:
                raise ValueError(f'Invalid accepted depth for point {point}: {pixel}')
            camera = np.linalg.solve(view.intrinsics, [x, y, 1]) * depth
            world.append(camera @ view.rotation + view.center)
            forward, backward, old, new = motion[pixel.frame]
            a, a_rejection = forward[0][y, x], MotionRejection(forward[1][y, x])
            b, b_rejection = backward[0][y, x], MotionRejection(backward[1][y, x])
            reliable = np.isfinite(a) and np.isfinite(b)
            conversion = 255. if old.dtype == np.uint8 else 1.
            weights = motion_weights(np.array([a]), np.array([b]), reject_strong=True)
            expected = old[y, x] * weights[0]
            if old.dtype == np.uint8:
                expected = np.rint(expected)
            if not np.isclose(expected, new[y, x], atol=1e-6):
                raise ValueError(f'Replayed motion confidence differs from the archived gate at {pixel}')
            evidence.append({
                'view': pixel.frame, 'x': x, 'y': y,
                'both_paths': MotionRejection.PATH not in (a_rejection, b_rejection),
                'both_reliable': bool(reliable),
                'forward_check': a_rejection.name.lower(), 'backward_check': b_rejection.name.lower(),
                'forward_px': float(a) if np.isfinite(a) else None,
                'backward_px': float(b) if np.isfinite(b) else None,
                'contradiction': bool(reliable and min(a, b) >= 5.),
                'confidence_before': float(old[y, x] / conversion),
                'confidence_after': float(new[y, x] / conversion),
                'changed': bool(old[y, x] != new[y, x]),
                'crossed': bool(old[y, x] / conversion >= .1 > new[y, x] / conversion),
            })
        np.testing.assert_allclose(np.median(world, axis=0), cloud[point], atol=2e-5, rtol=0)
        result[point] = evidence
    return result, views


def summarize(point_rows):
    labels = ('both_paths', 'both_reliable', 'contradiction', 'changed', 'crossed')
    return {
        'points': len(point_rows), 'pixels': sum(map(len, point_rows)),
        **{key: {'pixels': sum(row[key] for rows in point_rows for row in rows),
                 'points': sum(any(row[key] for row in rows) for rows in point_rows)} for key in labels},
    }


def audit(project, trace_run, gate, output):
    source = trace_run
    split = json.loads((source / 'split.json').read_text())
    if split != json.loads((gate / 'split.json').read_text()):
        raise ValueError('Traced fusion and archived motion gate use different splits')
    held = set(split['held_out'])
    cloud = _read_cloud(trace_run / 'traced.ply')
    tracks = json.loads((repo / '.scratch/turntable-dense-accuracy/ssr-5-spoke-tracks.json').read_text())['frames']
    intrinsics, poses = load_model(project / 'temp/dense/sparse', (640, 360))
    selected = []
    count = 0
    for name, track in tracks.items():
        if not track['probes'] or not {name, track['target']} <= held:
            continue
        rotation, translation = poses[name]
        camera = cloud @ rotation.T + translation
        homogeneous = camera @ intrinsics.T
        pixels = homogeneous[:, :2] / homogeneous[:, 2:]
        depths = camera[:, 2]
        reference = [probe['reference_depth'] for probe in track['probes']]
        count += len(reference)
        pairs = select_pairs([probe['start'] for probe in track['probes']], reference, pixels, depths)
        for index, near, control in pairs:
            selected.append({'frame': name, 'probe': index, 'reference_z': reference[index],
                             'near': near, 'control': control,
                             'near_z': float(depths[near]), 'control_z': float(depths[control])})
    if not selected:
        raise ValueError('No near/agreeing pairs were measurable in the reserved sector')
    ids = {pair[key] for pair in selected for key in ('near', 'control')}
    with (trace_run / 'pixels.txt').open() as stream:
        clusters = read_clusters(stream, ids, len(cloud))
    evidence, views = investigate_pixels(clusters, cloud, source, gate, split['training'])
    for pair in selected:
        angle = split['angles_degrees'][pair['frame']]
        for key in ('near', 'control'):
            pair[f'{key}_pixels'] = [{**row, 'angular_offset': _angle_distance(angle, views[row['view']].angle)}
                                     for row in evidence[pair[key]]]
    results = {
        'probes': count, 'pairs': selected, 'unique_points': len(ids),
        **{key: summarize([evidence[point] for point in sorted({pair[key] for pair in selected})])
           for key in ('near', 'control')},
    }
    output.write_text(json.dumps(results, indent=2, allow_nan=False) + '\n')
    print({key: row for key, row in results.items() if key != 'pairs'}, flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('trace_run', type=Path)
    parser.add_argument('gate', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    cv2.setNumThreads(2)
    audit(args.project, args.trace_run, args.gate, args.output)
