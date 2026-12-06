"""Run DA3 with exactly the same local image groups as the OpenMVS control."""

import argparse
import json
from pathlib import Path
import resource
import sys
import time
from unittest.mock import patch

import numpy as np

from heldout_pose_depth import load_aligned


def group_indices(names, split, openmvs_neighbors):
    index = {name: i for i, name in enumerate(names)}
    groups = split['training_triplets']
    offered = [name for group in groups for name in group]
    if (any(len(group) != 3 for group in groups) or len(offered) != len(names)
            or len(set(offered)) != len(offered) or set(offered) != set(names)
            or set(names) != set(split['training']) or set(names) & set(split['held_out'])):
        raise ValueError('Triplets must partition only the offered training views')
    for group in groups:
        for name in group:
            expected = {int(Path(other).stem.rsplit('_', 1)[1]) for other in group if other != name}
            actual = openmvs_neighbors.get(name, [])
            if len(actual) != 2 or set(actual) != expected:
                raise ValueError(f'DA3 triplet does not match OpenMVS neighbors for {name}')
    return [sorted(index[name] for name in group) for group in groups]


def spread_groups(groups):
    if len(groups) != 6 or any(len(group) != 3 for group in groups):
        raise ValueError('The prespecified wide control needs six local triplets')
    return [sorted(groups[i][offset] for i in range(parity, 6, 2))
            for offset in range(3) for parity in range(2)]


def centers(poses):
    w2c = np.asarray(poses, dtype=np.float64)
    return -np.linalg.solve(w2c[:, :3, :3], w2c[:, :3, 3, None])[:, :, 0]


def alignment_record(predicted, inputs, scale, aligned):
    predicted_centers, input_centers, aligned_centers = map(centers, (predicted, inputs, aligned))
    a, b = np.triu_indices(len(input_centers), k=1)
    chords = np.linalg.norm(input_centers[a] - input_centers[b], axis=1)
    native_chords = np.linalg.norm(predicted_centers[a] - predicted_centers[b], axis=1)
    span = float(chords.max())
    if not np.isfinite(scale) or scale <= 0. or span <= 0.:
        raise ValueError('The supplied cameras do not provide a finite positive scale and baseline')
    errors = np.linalg.norm(aligned_centers - predicted_centers, axis=1) / scale
    singular = np.linalg.svd(input_centers - input_centers.mean(axis=0), compute_uv=False)
    return {'depth_divisor': float(scale), 'input_camera_span': span,
            'native_camera_centers': predicted_centers.tolist(), 'input_camera_centers': input_centers.tolist(),
            'input_chord_lengths': chords.tolist(),
            'native_to_input_chord_ratio': [float(n / d) if d > 0. else None for n, d in zip(native_chords, chords, strict=True)],
            'input_sigma2_over_sigma1': float(singular[1] / singular[0]),
            'center_error_input_units': errors.tolist(), 'center_rms_input_units': float(np.sqrt(np.mean(errors**2))),
            'max_error_fraction_of_span': float(errors.max() / span)}


def infer(run, weights, output, device='cpu', full=False, spread=False):
    import torch
    from depth_anything_3 import api

    if output.exists():
        raise FileExistsError(output)
    run, weights = run.resolve(), weights.resolve()
    split = json.loads((run / 'split.json').read_text())
    with np.load(run / 'inputs.npz') as npz:
        names, size, extrinsics, intrinsics = (npz[k] for k in ('names', 'size', 'extrinsics', 'intrinsics'))
    _, _, _, neighbors, _ = load_aligned(run, split)
    batches = group_indices(names, split, neighbors)
    context = 'matched_triplets'
    if full:
        batches = [list(range(len(names)))]
        context = 'full_batch'
    elif spread:
        batches = spread_groups(batches)
        context = 'wide_triplets'
    torch.set_num_threads(8)
    model = api.DepthAnything3.from_pretrained(str(weights)).to(torch.device(device)).eval()
    depth = np.empty((len(names), *size[::-1]), dtype=np.float32)
    confidence = np.empty_like(depth)
    rows, total = [], 0.
    original = api.align_poses_umeyama

    for ids in batches:
        details = []

        def observed_alignment(predicted, inputs, *args, **kwargs):
            result = original(predicted, inputs, *args, **kwargs)
            details.append(alignment_record(predicted, inputs, result[2], result[3]))
            return result

        images = [str(run / 'dense/images' / name) for name in names[ids]]
        started = time.monotonic()
        # Observe the pinned official API's alignment without altering its result or depth.
        with patch.object(api, 'align_poses_umeyama', observed_alignment):
            prediction = model.inference(images, extrinsics=extrinsics[ids], intrinsics=intrinsics[ids],
                                         process_res=int(size[0]), align_to_input_ext_scale=True)
        elapsed = time.monotonic() - started
        total += elapsed
        if len(details) != 1 or prediction.depth.shape != (len(ids), *size[::-1]):
            raise ValueError('Expected one official camera alignment and the prepared grid for each batch')
        np.testing.assert_allclose(prediction.extrinsics, extrinsics[ids, :3], atol=1e-6)
        np.testing.assert_allclose(prediction.intrinsics, intrinsics[ids], atol=1e-5)
        depth[ids], confidence[ids] = prediction.depth, prediction.conf
        rows.append({'frames': names[ids].tolist(), 'inference_seconds': elapsed, **details[0]})
    rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    np.savez_compressed(output, names=names, depth=depth, confidence=confidence, extrinsics=extrinsics[:, :3],
                        intrinsics=intrinsics, inference_seconds=total,
                        peak_rss_bytes=rss if sys.platform == 'darwin' else rss * 1024, device=device,
                        torch_version=str(torch.__version__),
                        alignment=json.dumps({'context': context, 'batches': rows},
                                             allow_nan=False))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('run', 'weights', 'output'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--device', default='cpu')
    context = parser.add_mutually_exclusive_group()
    context.add_argument('--full', action='store_true', help='instrument the original 18-view context instead of triplets')
    context.add_argument('--spread', action='store_true', help='regroup the same views into fixed wide-baseline triplets')
    infer(**vars(parser.parse_args()))
