"""Compare pose-conditioned DA3 and OpenMVS depth on the same spoke probes."""

import argparse
import json
from pathlib import Path
import resource
import subprocess
import sys
import time

import cv2
import numpy as np

repo = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(repo / 'python'))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'axis-bundle-adjustment'))
from score_dense import load_model
from turntable_free_space import _depth_map, depth_view_ids
from turntable_holdout import _image_rows, _write_neighbors


def resize_intrinsic(intrinsic, original, resized):
    sx, sy = np.divide(resized, original)
    return np.array([[sx, 0, (sx - 1) / 2], [0, sy, (sy - 1) / 2], [0, 0, 1]]) @ intrinsic


def sample_depth(depth, depth_intrinsic, probe_intrinsic, pixels):
    source = np.column_stack((pixels, np.ones(len(pixels))))
    mapped = source @ np.linalg.solve(probe_intrinsic.T, depth_intrinsic.T)
    x, y = (mapped[:, :2] / mapped[:, 2:]).T.astype(np.float32)
    sample = cv2.remap(depth.astype(np.float32), x[None, :], y[None, :],
                       cv2.INTER_NEAREST, borderMode=cv2.BORDER_CONSTANT, borderValue=0)[0]
    sample[~np.isfinite(sample) | (sample <= 0)] = np.nan
    return sample


def compare_samples(reference, openmvs, candidate, candidate_name='da3'):
    if np.any(~np.isfinite(reference) | (reference <= 0)):
        raise ValueError('A triangulated spoke reference is invalid')
    shared = np.isfinite(openmvs) & np.isfinite(candidate)
    row = {'probes': len(reference), 'shared': int(shared.sum())}
    for label, samples in [('openmvs', openmvs), (candidate_name, candidate)]:
        residual = samples[shared] - reference[shared]
        row[label] = {
            'valid': int(np.isfinite(samples).sum()),
            'median': float(np.median(abs(residual))) if residual.size else None,
            'p90': float(np.quantile(abs(residual), .9)) if residual.size else None,
            'signed_median': float(np.median(residual)) if residual.size else None,
        }
    return row


def transfer_depth_scale(pairs):
    report = {}
    for frames, (reference, openmvs, da3) in pairs.items():
        ratios = []
        for other, (fit_reference, _, fit_da3) in pairs.items():
            if set(frames).isdisjoint(other):
                valid = np.isfinite(fit_da3)
                ratios.extend(fit_reference[valid] / fit_da3[valid])
        if ratios:
            factor = float(np.median(ratios))
            report[frames[0]] = {'factor': factor, 'fit_samples': len(ratios),
                                 **compare_samples(reference, openmvs, da3 * factor)}
    return report


def prepare(project, model, output, frames, width):
    names = [f'frame_{frame:04d}.png' for frame in sorted(set(frames))]
    rows = _image_rows(model / 'images.txt')
    by_name = {name: header for _, name, header, _ in rows}
    if not set(names) <= by_name.keys() or len(names) < 3:
        raise ValueError('Select at least three distinct frames from the supplied pose model')
    prepared = project / 'temp/dense/images'
    sparse = output / 'dense/sparse'
    images = output / 'dense/images'
    sparse.mkdir(parents=True)
    images.mkdir()
    current_size = resized = intrinsic = None
    for name in names:
        image = cv2.imread(str(prepared / name))
        if image is None:
            raise FileNotFoundError(prepared / name)
        size = image.shape[1::-1]
        if current_size is None:
            current_size = size
            resized = (width, round(size[1] * width / size[0]))
            if any(dimension % 14 for dimension in resized):
                raise ValueError(f'DA3 grid must be patch-aligned, got {resized}')
            model_intrinsic, _ = load_model(model, size)
            intrinsic = resize_intrinsic(model_intrinsic, size, resized)
        if size != current_size:
            raise ValueError('Prepared images must have a shared resolution')
        if not cv2.imwrite(str(images / name), cv2.resize(image, resized, interpolation=cv2.INTER_AREA)):
            raise OSError(f'Could not write {name}')
    with (sparse / 'images.txt').open('w') as file:
        for name in names:
            header = by_name[name].split(maxsplit=9)
            header[8] = '1'
            file.write(' '.join(header) + '\n\n')
    (sparse / 'points3D.txt').write_text('# No sparse landmarks\n')
    fx, fy, cx, cy = intrinsic[0, 0], intrinsic[1, 1], intrinsic[0, 2] + .5, intrinsic[1, 2] + .5
    (sparse / 'cameras.txt').write_text(f'1 PINHOLE {resized[0]} {resized[1]} {fx} {fy} {cx} {cy}\n')
    _write_neighbors(output / 'neighbors.txt', [name for _, name, _, _ in sorted(rows)], names)
    _, poses = load_model(model, current_size)
    extrinsics = np.repeat(np.eye(4, dtype=np.float32)[None], len(names), axis=0)
    for name, extrinsic in zip(names, extrinsics):
        extrinsic[:3, :3], extrinsic[:3, 3] = poses[name]
    np.savez(output / 'inputs.npz', names=names, size=resized, extrinsics=extrinsics,
             intrinsics=np.repeat(intrinsic[None], len(names), axis=0))


def run_openmvs(output, tools):
    dense = output / 'dense'
    with (output / 'openmvs.log').open('w') as log:
        def run(tool, *arguments):
            subprocess.run([str(tools / tool), *map(str, arguments)], cwd=output, check=True,
                           stdout=log, stderr=subprocess.STDOUT)
        run('InterfaceCOLMAP', '--working-folder', dense, '--input-file', dense,
            '--output-file', output / 'model.mvs')
        run('DensifyPointCloud', '--working-folder', output, '--input-file', 'model.mvs',
            '--view-neighbors-file', 'neighbors.txt', '--output-file', 'maps.mvs', '--fusion-mode', 1,
            '--gpu-device', 'cpu', '--max-threads', 8, '--resolution-level', 0, '--min-resolution', 1,
            '--max-resolution', int(np.load(output / 'inputs.npz')['size'][0]))


def run_da3(output, weights, device):
    import torch
    from depth_anything_3.api import DepthAnything3

    inputs = np.load(output / 'inputs.npz')
    images = [str(output / 'dense/images' / name) for name in inputs['names']]
    torch.set_num_threads(8)
    model = DepthAnything3.from_pretrained(str(weights)).to(torch.device(device)).eval()
    before = time.monotonic()
    prediction = model.inference(
        images, extrinsics=inputs['extrinsics'], intrinsics=inputs['intrinsics'],
        process_res=int(inputs['size'][0]), align_to_input_ext_scale=True,
    )
    np.testing.assert_allclose(prediction.extrinsics, inputs['extrinsics'][:, :3], atol=1e-6)
    np.testing.assert_allclose(prediction.intrinsics, inputs['intrinsics'], atol=1e-5)
    if prediction.depth.shape != (len(images), *inputs['size'][::-1]):
        raise ValueError('DA3 depth grid does not match the prepared inputs')
    rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    np.savez_compressed(output / 'da3.npz', names=inputs['names'], depth=prediction.depth,
                        confidence=prediction.conf, extrinsics=prediction.extrinsics,
                        intrinsics=prediction.intrinsics, device=device, torch_version=torch.__version__,
                        inference_seconds=time.monotonic() - before,
                        peak_rss_bytes=rss if sys.platform == 'darwin' else 1024 * rss)


def score(output, model, tracks):
    inputs = np.load(output / 'inputs.npz')
    predictions = np.load(output / 'da3.npz')
    np.testing.assert_array_equal(predictions['names'], inputs['names'])
    da3 = dict(zip(predictions['names'], zip(predictions['depth'], predictions['intrinsics'])))
    allowed_ids = {int(Path(name).stem.split('_')[1]) for name in inputs['names']}
    openmvs = {}
    for path in output.glob('depth*.dmap'):
        raw = path.read_bytes()
        if not set(depth_view_ids(raw)) <= allowed_ids:
            raise ValueError('An OpenMVS depth map uses a view outside the paired input batch')
        name, depth, scale, intrinsic, rotation, center = _depth_map(raw)
        name = Path(name).name
        index = list(inputs['names']).index(name)
        extrinsic = inputs['extrinsics'][index]
        np.testing.assert_allclose(rotation, extrinsic[:3, :3], atol=1e-5)
        np.testing.assert_allclose(-rotation @ center, extrinsic[:3, 3], atol=1e-5)
        np.testing.assert_allclose(intrinsic, inputs['intrinsics'][index], atol=.51)
        openmvs[name] = (depth.astype(np.float32) * scale, intrinsic)
    if openmvs.keys() != da3.keys():
        raise ValueError('The depth estimators must produce maps for the same views')
    intrinsic, poses = load_model(model, (640, 360))
    report = {}
    per_pair_samples = {}
    for first, pair in tracks.items():
        second = pair['target']
        if not pair['probes'] or first not in da3 or second not in da3:
            continue
        source = np.array([probe['start'] for probe in pair['probes']])
        target = np.array([probe['end'] for probe in pair['probes']])
        projections = [np.column_stack(poses[name]) for name in (first, second)]
        xyz = cv2.triangulatePoints(intrinsic @ projections[0], intrinsic @ projections[1], source.T, target.T)
        xyz = xyz / xyz[3]
        summary = {}
        samples = []
        for name, pixels, projection in zip((first, second), (source, target), projections):
            truth = (projection @ xyz)[2]
            mvs = sample_depth(*openmvs[name], intrinsic, pixels)
            learned = sample_depth(*da3[name], intrinsic, pixels)
            samples.append((truth, mvs, learned))
            summary[name] = compare_samples(truth, mvs, learned)
        report[first] = summary
        per_pair_samples[(first, second)] = tuple(np.concatenate(column) for column in zip(*samples))
    if not per_pair_samples:
        raise ValueError('The batch does not contain both frames of any labeled probe pair')
    pooled_samples = [np.concatenate(column) for column in zip(*per_pair_samples.values())]
    return {'all': compare_samples(*pooled_samples), 'pairs': report,
            'cross_pair_scale': transfer_depth_scale(per_pair_samples)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    inputs = commands.add_parser('prepare')
    inputs.add_argument('project', type=Path)
    inputs.add_argument('model', type=Path)
    inputs.add_argument('output', type=Path)
    inputs.add_argument('frames', type=int, nargs='+')
    inputs.add_argument('--width', type=int, default=448)
    baseline = commands.add_parser('openmvs')
    baseline.add_argument('output', type=Path)
    baseline.add_argument('tools', type=Path)
    inference = commands.add_parser('infer')
    inference.add_argument('output', type=Path)
    inference.add_argument('weights', type=Path)
    inference.add_argument('--device', default='cpu')
    metrics = commands.add_parser('score')
    metrics.add_argument('output', type=Path)
    metrics.add_argument('model', type=Path)
    args = parser.parse_args()
    if args.command == 'prepare':
        prepare(args.project, args.model, args.output.resolve(), args.frames, args.width)
    elif args.command == 'openmvs':
        run_openmvs(args.output.resolve(), args.tools.resolve())
    elif args.command == 'infer':
        run_da3(args.output.resolve(), args.weights.resolve(), args.device)
    else:
        tracks = json.loads((repo / '.scratch/turntable-dense-accuracy/ssr-5-spoke-tracks.json').read_text())['frames']
        report = score(args.output, args.model, tracks)
        result = json.dumps(report, indent=2, allow_nan=False)
        (args.output / 'probe-scores.json').write_text(result + '\n')
        print(result)


if __name__ == '__main__':
    main()
