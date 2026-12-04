"""Apply turntable motion evidence to confidence on frozen OpenMVS depth maps."""

import argparse
from dataclasses import dataclass
from enum import IntEnum
import json
from pathlib import Path
import shutil

import cv2
import numpy as np

from turntable_free_space import _angle_distance, _confidence_map, _depth_map, _read_image


def motion_weights(forward, backward, *, reject_strong=False):
    """Reduce confidence only if both reliable directions contradict the depth."""
    common = np.isfinite(forward) & np.isfinite(backward)
    residual = np.where(common, np.minimum(forward, backward), 0)
    weights = 1 - .8 * np.clip((residual - 1.5) / 3.5, 0, 1)
    if reject_strong:
        weights[residual >= 5] = 0
    return weights


def apply_confidence_weights(raw, weights):
    data = bytearray(raw)
    _, depth, *_ = _depth_map(data)
    confidence = _confidence_map(data, depth)
    if weights.shape != depth.shape or not np.all((weights >= 0) & (weights <= 1)):
        raise ValueError('Expected finite weights in [0, 1] at the depth map resolution')
    valid = (depth > 0) & np.isfinite(depth) & (weights < 1)
    reduced = confidence[valid] * weights[valid]
    confidence[valid] = np.rint(reduced) if confidence.dtype == np.uint8 else reduced
    return bytes(data)


@dataclass
class View:
    angle: float
    depth: np.ndarray
    intrinsics: np.ndarray
    rotation: np.ndarray
    center: np.ndarray
    gray: np.ndarray
    foreground: np.ndarray


class MotionRejection(IntEnum):
    PASSED = 0
    PATH = 1
    SOURCE = 2
    TEXTURE = 3
    CYCLE = 4
    FOREGROUND = 5
    PHOTOMETRIC = 6
    EPIPOLAR = 7
    FRUSTUM = 8
    OCCLUSION_OR_UNKNOWN = 9


def _remap(image, locations, mode=cv2.INTER_LINEAR):
    return cv2.remap(image, locations, None, mode, borderMode=cv2.BORDER_CONSTANT)


def _retain(valid, keep, rejections, reason):
    if rejections is not None:
        rejections[valid & ~keep] = reason
    valid &= keep


def _flow_endpoint(start, sequence, views, flows, grid, rejections=None):
    """Track only through contiguous input frames, with cycle and patch checks."""
    locations = grid.copy()
    valid = (views[start].foreground != 0) & (views[start].depth > 0)
    if rejections is not None:
        rejections[~valid] = MotionRejection.SOURCE
    gray = views[start].gray.astype(np.float32) / 255
    _retain(valid, cv2.cornerMinEigenVal(gray, blockSize=5) >= .00008,
            rejections, MotionRejection.TEXTURE)
    for left, right in zip(sequence, sequence[1:]):
        step = _remap(flows[left, right], locations)
        target = locations + step
        reverse = _remap(flows[right, left], target)
        _retain(valid, np.sum((step + reverse) ** 2, axis=2) <= .75 ** 2,
                rejections, MotionRejection.CYCLE)
        _retain(valid, _remap(views[right].foreground, target, cv2.INTER_NEAREST) != 0,
                rejections, MotionRejection.FOREGROUND)
        warped = _remap(views[right].gray, target)
        here = _remap(views[left].gray, locations)
        _retain(valid, cv2.blur(cv2.absdiff(here, warped).astype(np.float32), (5, 5)) <= 12,
                rejections, MotionRejection.PHOTOMETRIC)
        locations = target
    return locations, valid


def _projection_residual(source, target, grid, endpoint, valid, rejections=None):
    residual = np.full(source.depth.shape, np.nan, dtype=np.float32)
    source_rows = np.flatnonzero(valid)
    pixels = grid[valid]
    rays = np.column_stack((pixels, np.ones(len(pixels)))) @ np.linalg.inv(source.intrinsics).T
    relative_rotation = target.rotation @ source.rotation.T
    translation = target.rotation @ (source.center - target.center)
    target_direction = rays @ relative_rotation.T
    # In the target camera, the predicted ray and baseline span the epipolar plane.
    lines = np.cross(translation, target_direction) @ np.linalg.inv(target.intrinsics)
    observed = endpoint[valid]
    line_error = np.abs(np.sum(lines[:, :2] * observed, axis=1) + lines[:, 2])
    line_norm = np.linalg.norm(lines[:, :2], axis=1)
    reliable = (line_norm > 1e-9) & (line_error <= line_norm)
    if rejections is not None:
        rejections.flat[source_rows[~reliable]] = MotionRejection.EPIPOLAR

    xyz = target_direction * source.depth[valid, None] + translation
    z = xyz[:, 2]
    projected_h = xyz @ target.intrinsics.T
    projected = projected_h[:, :2] / np.maximum(z[:, None], 1e-9)
    height, width = target.depth.shape
    inside = ((z > 0) & (projected[:, 0] >= 0) & (projected[:, 0] < width - 1) &
              (projected[:, 1] >= 0) & (projected[:, 1] < height - 1))
    if rejections is not None:
        rejections.flat[source_rows[reliable & ~inside]] = MotionRejection.FRUSTUM
    idx = np.flatnonzero(reliable & inside)
    x, y = np.rint(projected[idx]).astype(np.int32).T
    target_depth = target.depth[y, x]
    # A closer surface may occlude the source point. Skip unknown target depths too.
    visible = (target_depth > 0) & (z[idx] <= 1.02 * target_depth)
    if rejections is not None:
        rejections.flat[source_rows[idx[~visible]]] = MotionRejection.OCCLUSION_OR_UNKNOWN
    idx = idx[visible]
    delta = np.linalg.norm(projected[idx] - observed[idx], axis=1)
    residual.ravel()[source_rows[idx]] = delta
    return residual


def _direction_residual(index, direction, views, flows, grid, rejections=None):
    sequence = [index + offset * direction for offset in range(5)]
    if not all((left, right) in flows for left, right in zip(sequence, sequence[1:])):
        if rejections is not None:
            rejections.fill(MotionRejection.PATH)
        return np.full(views[index].depth.shape, np.nan, dtype=np.float32)
    endpoint, valid = _flow_endpoint(index, sequence, views, flows, grid, rejections)
    return _projection_residual(views[index], views[sequence[-1]], grid, endpoint, valid, rejections)


def motion_diagnostics(index, direction, views, flows, grid):
    """Return the residual and first rejection for each pixel in one direction."""
    rejections = np.zeros(views[index].depth.shape, dtype=np.uint8)
    residual = _direction_residual(index, direction, views, flows, grid, rejections)
    return residual, rejections


def load_motion_inputs(source):
    split = json.loads((source / 'split.json').read_text())
    training = set(split['training'])
    if training & set(split['held_out']):
        raise ValueError('The split contains held-out frames in training')
    views, inputs = {}, {}
    depth_shape = None
    for path in sorted(source.glob('depth*.dmap')):
        raw = path.read_bytes()
        name, depth, scale, intrinsics, rotation, center = _depth_map(raw)
        index = int(Path(name).stem.removeprefix('frame_'))
        if name not in training or index in views:
            raise ValueError(f'Unexpected depth map view: {name}')
        depth_shape = depth.shape if depth_shape is None else depth_shape
        if depth.shape != depth_shape:
            raise ValueError('Expected one common resolution for all depth maps')
        size = depth_shape[::-1]
        gray = cv2.resize(_read_image(source / 'dense/images' / name, cv2.IMREAD_GRAYSCALE),
                          size, interpolation=cv2.INTER_AREA)
        label = _read_image(source / 'openmvs_masks' / f'{Path(name).stem}.mask.png',
                            cv2.IMREAD_GRAYSCALE)
        foreground = cv2.resize(label, size, interpolation=cv2.INTER_NEAREST) > 0
        foreground = cv2.erode(foreground.astype(np.uint8), np.ones((5, 5), np.uint8))
        views[index] = View(split['angles_degrees'][name], depth.astype(np.float32) * scale,
                            intrinsics, rotation, center, gray, foreground)
        inputs[index] = name, path, raw
    if {name for name, _, _ in inputs.values()} != training or not views:
        raise ValueError('Depth maps must cover the input views of the split')

    flow = cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM)
    flows = {}
    for index in views:
        next_view = views.get(index + 1)
        if next_view is None or not 0 < _angle_distance(next_view.angle, views[index].angle) <= 10:
            continue
        gray = views[index].gray
        flows[index, index + 1] = flow.calc(gray, next_view.gray, None)
        flows[index + 1, index] = flow.calc(next_view.gray, gray, None)

    grid = np.stack(np.meshgrid(np.arange(depth_shape[1], dtype=np.float32),
                                np.arange(depth_shape[0], dtype=np.float32)), axis=-1)
    return views, inputs, flows, grid


def prepare_motion_fusion(source, output, *, reject_strong=False):
    views, inputs, flows, grid = load_motion_inputs(source)
    output.mkdir(parents=True)
    for folder in ('dense', 'openmvs_masks'):
        (output / folder).symlink_to((source / folder).resolve(), target_is_directory=True)
    for filename in ('split.json', 'model_colmap.mvs', 'turntable_neighbors.txt'):
        shutil.copyfile(source / filename, output / filename)

    report = {}
    for index, (name, path, raw) in inputs.items():
        forward = _direction_residual(index, 1, views, flows, grid)
        backward = _direction_residual(index, -1, views, flows, grid)
        weights = motion_weights(forward, backward, reject_strong=reject_strong)
        filtered = apply_confidence_weights(raw, weights)
        (output / path.name).write_bytes(filtered)
        old = _confidence_map(raw, views[index].depth)
        new = _confidence_map(filtered, views[index].depth)
        report[name] = {
            'depth_samples': int(np.count_nonzero(views[index].depth > 0)),
            'two_direction_samples': int(np.count_nonzero(np.isfinite(forward) & np.isfinite(backward))),
            'reweighted_samples': int(np.count_nonzero(old != new)),
            'zeroed_confidence': int(np.count_nonzero((old > 0) & (new == 0))),
        }
    (output / 'motion-evidence.json').write_text(json.dumps(report, indent=2) + '\n')
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--reject-strong', action='store_true',
                        help='drop confidence below the fusion floor on a two-sided residual of at least 5 px')
    args = parser.parse_args()
    cv2.setNumThreads(2)
    report = prepare_motion_fusion(args.source, args.output, reject_strong=args.reject_strong)
    changed = sum(row['reweighted_samples'] for row in report.values())
    print(f'{len(report)} depth maps, {changed} confidence values changed')


if __name__ == '__main__':
    main()
