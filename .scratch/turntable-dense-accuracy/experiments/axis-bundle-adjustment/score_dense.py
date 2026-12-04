"""Score hole coverage and held-out RGB transfer of Dense surface samples."""

import argparse
import json
from pathlib import Path
import sys

import numpy as np
from scipy.spatial.transform import Rotation

repo = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(repo / 'python'))
from turntable_holdout import _image_rows, _read_cloud, sample_projected_cloud_depth, score_view


def load_model(directory, size):
    rows = (directory / 'cameras.txt').read_text().splitlines()
    camera = next(line.split() for line in rows if line.strip() and not line.startswith('#'))
    assert camera[1] == 'SIMPLE_PINHOLE'
    full_width, full_height = map(int, camera[2:4])
    f, cx, cy = map(float, camera[4:])
    sx, sy = size[0] / full_width, size[1] / full_height
    intrinsic = np.array([[sx * f, 0, sx * cx - .5], [0, sy * f, sy * cy - .5], [0., 0., 1.]])
    poses = {}
    for _, name, header, _ in _image_rows(directory / 'images.txt'):
        data = np.array(header.split()[1:8], dtype=float)
        poses[name] = Rotation.from_quat(data[[1, 2, 3, 0]]).as_matrix(), data[4:]
    return intrinsic, poses


def transfer_error(cloud, poses, camera, held, tracks, radius, samples):
    all_errors, positions = [], []
    for source, item in tracks.items():
        target = item['target']
        if source not in held or target not in held:
            continue
        a, ta = poses[source]
        b, tb = poses[target]
        probes = item['probes']
        starts = np.array([probe['start'] for probe in probes])
        ends = np.array([probe['end'] for probe in probes])
        xyz1 = cloud @ a.T + ta
        keep = xyz1[:, 2] > 0
        homogeneous = xyz1[keep] @ camera.T
        pixels = homogeneous[:, :2] / homogeneous[:, 2, None]
        nearest, front = sample_projected_cloud_depth(starts, pixels, xyz1[keep, 2], radius)
        depths = front if samples == 'frontmost' else nearest
        first_rays = np.column_stack((starts, np.ones(len(probes)))) @ np.linalg.inv(camera).T
        world = (first_rays * depths[:, None] - ta) @ a
        second = (world @ b.T + tb) @ camera.T
        predicted = second[:, :2] / second[:, 2, None]
        predicted[second[:, 2] <= 0] = np.nan
        all_errors.extend(np.linalg.norm(predicted - ends, axis=1))
        positions.extend((source, target, *p) for p in starts)
    return positions, np.array(all_errors)


def score_one(cloud_path, model, labels, tracks, split):
    held = set(split['held_out'])
    assert not held.intersection(split['training'])
    assert labels['frames'].keys() <= held
    intrinsic, poses = load_model(model, labels['size'])
    cloud = _read_cloud(cloud_path)
    totals = {label: {'pixels': 0, 'occupied': 0} for label in ['spoke', 'opening']}
    frames = {}
    for frame, annotations in labels['frames'].items():
        rotation, translation = poses[frame]
        frames[frame] = score_view(cloud, rotation, translation, intrinsic, labels['size'],
                                   annotations, labels['radius_px'])
        for label, values in frames[frame].items():
            for field in totals[label]:
                totals[label][field] += values[field]
    front = transfer_error(cloud, poses, intrinsic, held, tracks, labels['radius_px'], 'frontmost')
    nearest = transfer_error(cloud, poses, intrinsic, held, tracks, labels['radius_px'], 'nearest')
    return {'points': len(cloud), 'regions': totals, 'frames': frames}, {'frontmost': front, 'nearest': nearest}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('work', type=Path)
    parser.add_argument('--repeat', type=Path, help='Older camera calibration benchmark folder.')
    parser.add_argument('--repeat-axis', type=Path, help='A second Dense run with the same adjusted poses.')
    args = parser.parse_args()
    track_dir = repo / '.scratch/turntable-dense-accuracy'
    tracks = json.loads((track_dir / 'ssr-5-spoke-tracks.json').read_text())['frames']
    output = {}
    for sector in ('30', '300'):
        labels_name = 'ssr-5-sector-annotations.json' if sector == '30' else 'ssr-5-sector-300-annotations.json'
        labels = json.loads((track_dir / labels_name).read_text())
        fixed = args.work / f'{sector}-fixed'
        axis = args.work / f'{sector}-axis'
        split = json.loads((fixed / 'split.json').read_text())
        assert split == json.loads((axis / 'split.json').read_text())
        seed = args.project / 'temp/sparse/0'
        specimens = {
            'fixed': (fixed / 'prior4.ply', seed),
            'axis': (axis / 'prior4.ply', args.work / sector / 'sparse'),
        }
        if args.repeat:
            repeated = args.repeat / f'{sector}-baseline'
            assert split == json.loads((repeated / 'split.json').read_text())
            specimens['repeat_fixed'] = (repeated / 'prior4.ply', seed)
        if args.repeat_axis:
            repeated = args.repeat_axis / f'{sector}-axis'
            assert split == json.loads((repeated / 'split.json').read_text())
            specimens['repeat_axis'] = (repeated / 'prior4.ply', args.work / sector / 'sparse')
        scores, errors = {}, {}
        for name, (cloud, model) in specimens.items():
            scores[name], errors[name] = score_one(cloud, model, labels, tracks, split)
            scores[name]['rgb_transfer_640'] = {}
        for mode in ('frontmost', 'nearest'):
            keys, baseline = errors['fixed'][mode]
            assert all(errors[name][mode][0] == keys for name in errors)
            shared = np.isfinite(baseline) & np.isfinite(errors['axis'][mode][1])
            for name in scores:
                _, err = errors[name][mode]
                common = shared & np.isfinite(err)
                scores[name]['rgb_transfer_640'][mode] = {
                    'available': int(np.isfinite(err).sum()),
                    'shared_with_comparison': int(common.sum()),
                    'total': len(err),
                    'median_px': float(np.median(err[common])),
                    'p90_px': float(np.percentile(err[common], 90)),
                }
        output[sector] = scores
        for name, score in scores.items():
            print(sector, name, score['points'], score['regions'], score['rgb_transfer_640'], flush=True)
    (args.work / 'dense-results.json').write_text(json.dumps(output, indent=2) + '\n')


if __name__ == '__main__':
    main()
