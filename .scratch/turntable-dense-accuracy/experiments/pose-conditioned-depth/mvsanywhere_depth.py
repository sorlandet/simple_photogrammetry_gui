"""Run the research-only MVSAnywhere checkpoint on frozen turntable triplets."""

import argparse
from contextlib import redirect_stdout
from functools import partial
import hashlib
import json
from pathlib import Path
import resource
import subprocess
import sys
import time
from unittest.mock import patch

import cv2
import numpy as np

from da3_view_context import group_indices
from heldout_pose_depth import load_aligned


def model_padding(size):
    width, height = map(int, size)
    dx, dy = -width % 16, -height % 16
    return dy // 2, dy - dy // 2, dx // 2, dx - dx // 2


def model_cameras(w2c, k, padding):
    """Convert frozen COLMAP poses and integer-center K to the model convention."""
    top, _, left, _ = padding
    model_k = np.repeat(np.eye(4, dtype=np.float32)[None], len(k), axis=0)
    model_k[:, :3, :3] = k
    model_k[:, :2, 2] += [left + .5, top + .5]
    return np.linalg.inv(w2c), model_k


def benchmark_depth(depth, size, padding):
    width, height = size
    top, bottom, left, right = padding
    if depth.shape != (height + top + bottom, width + left + right):
        raise ValueError(f'Expected padded depth grid, received {depth.shape}')
    return depth[top:top + height, left:left + width]


def _revision(module, levels):
    path = Path(module.__file__).resolve().parents[levels]
    return subprocess.check_output(['git', '-C', str(path), 'rev-parse', 'HEAD'], text=True).strip()


def load_hero(weights):
    import torch
    import dinov2.hub.backbones as dino
    from mvsanywhere.experiment_modules import sr_depth_model
    from mvsanywhere.options import DataOptions, Options

    # Permit only the two configuration dataclasses stored alongside the tensors.
    with torch.serialization.safe_globals([Options, DataOptions]):
        checkpoint = torch.load(weights, map_location='cpu', weights_only=True, mmap=True)
    opts = checkpoint['hyper_parameters']['opts']
    if (opts.image_encoder_name != 'dinov2_vitb14' or opts.matching_encoder_type != 'resnet'
            or opts.feature_volume_type != 'view_agnostic_mlp_feature_volume' or opts.matching_scale != .25
            or opts.depth_decoder_name != 'dpt'):
        raise ValueError('Expected the MVSAnywhere Hero checkpoint')
    opts.da_weights_path = None

    def local_encoder(repository, name):
        if repository != 'facebookresearch/dinov2' or name != 'dinov2_vitb14':
            raise ValueError(f'Unexpected encoder: {repository} {name}')
        return dino.dinov2_vitb14(pretrained=False)

    # Initialization weights are redundant. All parameters are loaded strictly
    # from the Hero checkpoint immediately after building the two architectures.
    resnet = partial(sr_depth_model.ResnetMatchingEncoder, pretrained=False)
    with patch.object(torch.hub, 'load', local_encoder), patch.object(sr_depth_model, 'ResnetMatchingEncoder', resnet):
        model = sr_depth_model.DepthModel(opts)
    model.load_state_dict(checkpoint['state_dict'], strict=True)
    # The published inference config uses scale 1 even when the saved training
    # config uses a smaller decoder output. Keep checkpoint buffer shapes above.
    model.depth_decoder.set_prediction_scale(1.)
    return model.eval(), {'estimator': 'mvsanywhere_hero', 'mvsanywhere_revision': _revision(sr_depth_model, 3),
                           'dinov2_revision': _revision(dino, 2), 'training_prediction_scale': opts.prediction_scale,
                           'inference_prediction_scale': 1.}


def _camera_data(image, c2w, intrinsic):
    import torch

    matching = torch.as_tensor(intrinsic, dtype=torch.float32).clone()
    matching[..., :2, :] /= 4.
    poses = torch.as_tensor(c2w, dtype=torch.float32)
    return {'image_b3hw': image, 'world_T_cam_b44': poses, 'cam_T_world_b44': torch.linalg.inv(poses),
            'K_matching_b44': matching, 'invK_matching_b44': torch.linalg.inv(matching)}


def _input_image(path, size, padding):
    import torch
    from torchvision.transforms.functional import normalize

    rgb = cv2.imread(str(path), cv2.IMREAD_COLOR)
    if rgb is None or rgb.shape[1::-1] != tuple(size):
        raise ValueError(f'Expected a frozen {list(size)} RGB grid in {path.name}')
    rgb = cv2.cvtColor(cv2.copyMakeBorder(rgb, *padding, cv2.BORDER_REPLICATE), cv2.COLOR_BGR2RGB)
    chw = torch.from_numpy(rgb).permute(2, 0, 1).float() / 255.
    return normalize(chw, [.485, .456, .406], [.229, .224, .225])


def _depth_arrays(model, cur, src, size, padding):
    import torch

    a, b = model.get_heuristic_depth_range(cur, src)
    with torch.inference_mode():
        prediction = model(phase='test', cur_data=cur, src_data=src, return_mask=True,
                           num_refinement_steps=1, estimate_depth_range=True)
    depth = benchmark_depth(prediction['depth_pred_s0_b1hw'][0, 0].numpy(), size, padding)
    coverage = prediction['overall_mask_bhw']
    final_range = [cur[key].item() for key in ('min_depth', 'max_depth')]
    valid = np.isfinite(depth) & (depth > 0.)
    near_limit = valid & (depth < final_range[0] * 1.05)
    far_limit = valid & (depth > final_range[1] * .95)
    return depth, {'heuristic_min_max': [a.item(), b.item()], 'refined_min_max': final_range,
                   'valid_depth_pixels': int(valid.sum()), 'depth_near_range_min': int(near_limit.sum()),
                   'depth_near_range_max': int(far_limit.sum()), 'matching_grid_supported': int(coverage.sum()),
                   'matching_grid_pixels': coverage.numel()}


def infer_fold(run, model, provenance, first_only=False):
    import torch

    split = json.loads((run / 'split.json').read_text())
    with np.load(run / 'inputs.npz') as inputs:
        names, size, w2c, k = (inputs[field] for field in ('names', 'size', 'extrinsics', 'intrinsics'))
    _, _, _, neighbors, _ = load_aligned(run, split)
    batches = group_indices(names, split, neighbors)
    source_indices = {i: [j for j in batch if i != j] for batch in batches for i in batch}
    padding = model_padding(size)
    c2w, model_k = model_cameras(w2c, k, padding)
    images = [_input_image(run / 'dense/images' / name, size, padding) for name in names]
    estimates, views = [], []
    started = time.monotonic()
    for i, name in enumerate(names[:1] if first_only else names):
        ids = source_indices[i]
        cur = _camera_data(images[i][None], c2w[i:i+1], model_k[i:i+1])
        src = _camera_data(torch.stack([images[j] for j in ids])[None], c2w[ids][None], model_k[ids][None])
        depth, details = _depth_arrays(model, cur, src, size, padding)
        estimates.append(depth)
        views.append({'reference': str(name), 'sources': names[ids].tolist(), **details})
        print(f"{run.name}/{name}: {details['valid_depth_pixels']} depth pixels", file=sys.stderr, flush=True)
    metadata = {**provenance, 'input_grid': size.tolist(), 'padding_top_bottom_left_right': padding,
                'refinement_steps': 1, 'cost_volume': type(model.cost_volume).__name__, 'views': views}
    if first_only:
        return metadata
    rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    np.savez_compressed(run / 'mvsanywhere-hero.npz', names=names, depth=np.stack(estimates),
                        extrinsics=w2c[:, :3], intrinsics=k, device='cpu', torch_version=str(torch.__version__),
                        inference_seconds=time.monotonic() - started,
                        peak_rss_bytes=rss if sys.platform == 'darwin' else 1024*rss,
                        estimator_metadata=json.dumps(metadata, allow_nan=False))
    return metadata


if __name__ == '__main__':
    import torch

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('weights', type=Path)
    parser.add_argument('runs', nargs='+', type=Path)
    parser.add_argument('--first-only', action='store_true', help='one depth map per fold without writing an archive')
    args = parser.parse_args()
    if not args.first_only and any((run / 'mvsanywhere-hero.npz').exists() for run in args.runs):
        parser.error('An output archive already exists')
    with args.weights.open('rb') as file:
        digest = hashlib.file_digest(file, 'sha256').hexdigest()
    cv2.setNumThreads(1)
    torch.set_num_threads(8)
    with redirect_stdout(sys.stderr):
        model, provenance = load_hero(args.weights)
    provenance['sha256'] = digest
    for run in args.runs:
        print(json.dumps(infer_fold(run, model, provenance, args.first_only), allow_nan=False), flush=True)
