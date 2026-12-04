"""Predict each withheld wheel spoke from its four rotated counterparts."""

import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import tempfile

import cv2
import numpy as np
from scipy.spatial.transform import Rotation

from turntable_colmap_features import camera_parameters, image_poses
from turntable_free_space import (
    _background_hits, _project_pixels, _read_image, _sector_bit, _separated_support, background_evidence,
)
from turntable_holdout import _read_cloud, score_view


@dataclass
class Fold:
    azimuth: float
    observed: int
    predicted: np.ndarray
    additions: np.ndarray
    residuals: np.ndarray
    removed_patch_cells: int
    patch_three_donors_present: int
    patch_three_unambiguous_donors: int
    restored_patch_residuals: np.ndarray


def rotate_xy(xy, angle):
    c, s = np.cos(np.deg2rad(angle)), np.sin(np.deg2rad(angle))
    return xy @ np.array([[c, s], [-s, c]])


def fivefold_predictions(points, phase, pitch, tolerance, *, front_layer=False, patch_range=(.40, .62)):
    """Give one height vote per physical spoke per cell in the common XY grid."""
    if not len(points):
        raise ValueError('There are no Dense points in the selected face region')
    angles = np.degrees(np.arctan2(points[:, 1], points[:, 0]))
    sector = (((angles - phase + 36.) % 360.) // 72.).astype(int)
    centers = phase + np.arange(5) * 72.
    canonical = np.empty((len(points), 2))
    for index, center in enumerate(centers):
        canonical[sector == index] = rotate_xy(points[sector == index, :2], -center)
    cells, cell_id = np.unique(np.floor(canonical / pitch).astype(int), axis=0, return_inverse=True)
    groups = sector * len(cells) + cell_id
    order = np.lexsort((points[:, 2], groups))
    keys, starts, counts = np.unique(groups[order], return_index=True, return_counts=True)
    z = points[order, 2]
    spread = z[starts + counts - 1] - z[starts]
    heights = np.full(5 * len(cells), np.nan)
    medians = (z[starts + (counts - 1) // 2] + z[starts + counts // 2]) / 2.
    heights[keys] = np.where(spread <= tolerance, medians, np.nan)
    if front_layer:
        for i in np.flatnonzero(spread > tolerance):
            values = z[starts[i]:starts[i] + counts[i]]
            cut = np.searchsorted(values, values[-1] - tolerance / 2.)
            if len(values) - cut >= 2:
                heights[keys[i]] = np.median(values[cut:])
    heights = heights.reshape(5, -1)
    present = np.zeros_like(heights, dtype=bool)
    present.ravel()[keys] = True
    xy = (cells + .5) * pitch
    radial = np.linalg.norm(xy, axis=1)
    azimuth = np.degrees(np.arctan2(xy[:, 1], xy[:, 0]))
    patch = (radial >= patch_range[0]) & (radial < patch_range[1]) & (abs(azimuth) < 8.)

    folds = []
    for withheld, center in enumerate(centers):
        donors = np.sort(np.delete(heights, withheld, axis=0), axis=0)
        lower = donors[2] - donors[0]
        upper = donors[3] - donors[1]
        agree = (lower <= tolerance) | (upper <= tolerance)
        all_agree = donors[3] - donors[0] <= tolerance
        median = np.where(lower <= np.nan_to_num(upper, nan=np.inf), donors[1], donors[2])
        median[all_agree] = (donors[1, all_agree] + donors[2, all_agree]) / 2.
        predicted = np.column_stack((rotate_xy(xy[agree], center), median[agree]))
        known = np.isfinite(heights[withheld])
        shared = agree & known
        observed_patch = known & patch
        donor_presence = np.count_nonzero(np.delete(present, withheld, axis=0), axis=0)
        donor_depth = np.count_nonzero(np.isfinite(donors), axis=0)
        error = median - heights[withheld]
        folds.append(Fold(
            center % 360., int(present[withheld].sum()), predicted,
            predicted[~present[withheld, agree]], error[shared],
            int(observed_patch.sum()), int((observed_patch & (donor_presence >= 3)).sum()),
            int((observed_patch & (donor_depth >= 3)).sum()), error[shared & patch],
        ))
    return folds


def load_cameras(model, size):
    kind, native_width, native_height, *params = camera_parameters(model)
    if kind == 'SIMPLE_PINHOLE':
        fx, cx, cy = map(float, params)
        fy = fx
    elif kind == 'PINHOLE':
        fx, fy, cx, cy = map(float, params)
    else:
        raise ValueError('Use the Dense workspace with its undistorted pinhole cameras')
    sx, sy = size[0] / int(native_width), size[1] / int(native_height)
    intrinsic = np.array([[fx * sx, 0., cx * sx - .5], [0., fy * sy, cy * sy - .5], [0., 0., 1.]])
    cameras = {}
    for name, pose in image_poses(model).items():
        rotation = Rotation.from_quat(np.roll(pose[:4], -1)).as_matrix()
        translation = np.asarray(pose[4:])
        cameras[name] = rotation, translation, intrinsic
    return cameras


def rgb_veto(additions, temp, cameras, angles, size, excluded):
    if not len(additions):
        return additions, []
    names = [name for name in sorted(cameras) if name not in excluded][::3]
    images, seeds = [], []
    for name in names:
        image = _read_image(temp / 'dense/images' / name, cv2.IMREAD_COLOR)
        prepared = _read_image(temp / 'images_scaled' / name, cv2.IMREAD_COLOR)
        mask = _read_image(temp / 'image_masks' / f'{name}.png', cv2.IMREAD_GRAYSCALE)
        if image.shape[:2] != mask.shape or not np.array_equal(image, prepared):
            raise ValueError(f'Foreground masks must match the Dense RGB grid for {name}')
        images.append(cv2.resize(image, size, interpolation=cv2.INTER_AREA))
        seeds.append(cv2.resize(mask, size, interpolation=cv2.INTER_AREA) == 0)
    view_angles = [angles[int(Path(name).stem.rsplit('_', 1)[1]) - 1] for name in names]
    evidence = background_evidence(images, seeds, view_angles)
    votes = np.zeros(len(additions), dtype=np.uint16)
    for name, angle, background in zip(names, view_angles, evidence):
        rotation, translation, intrinsic = cameras[name]
        projection = intrinsic @ np.column_stack((rotation, translation))
        votes[_background_hits(additions, projection, background)] |= _sector_bit(angle)
    return additions[~_separated_support(votes)], names


def load_annotations(paths, anchor):
    documents = [json.loads(path.read_text()) for path in paths]
    size = tuple(documents[0]['size'])
    radius = documents[0]['radius_px']
    frames = {}
    for doc in documents:
        if tuple(doc['size']) != size or doc['radius_px'] != radius or frames.keys() & doc['frames'].keys():
            raise ValueError('Annotation files must share an image grid and radius, with unique frame names')
        frames.update(doc['frames'])
    frames.pop(anchor)
    return size, radius, frames


def score_rgb(cloud, additions, filtered, wrong_phase, cameras, labels, size, radius):
    variants = {
        'baseline': cloud,
        'symmetry': np.vstack((cloud, additions)),
        'symmetry_rgb_veto': np.vstack((cloud, filtered)),
        'shifted_36_degrees': np.vstack((cloud, wrong_phase)),
    }
    return {
        name: {
            key: score_view(points, *cameras[name], size, annotations, radius)
            for key, points in variants.items()
        }
        for name, annotations in labels.items()
    }


def fold_report(fold):
    def p90(errors):
        return float(np.percentile(abs(errors), 90)) if len(errors) else None

    return {
        'center_azimuth_degrees': fold.azimuth,
        'observed_cells': fold.observed,
        'predicted_cells': len(fold.predicted),
        'new_cells': len(fold.additions),
        'observed_cells_with_prediction_and_depth': len(fold.residuals),
        'axial_abs_p90': p90(fold.residuals),
        'patch_observed_cells_with_depth': fold.removed_patch_cells,
        'patch_cells_with_three_present_donors': fold.patch_three_donors_present,
        'patch_cells_with_three_unambiguous_donors': fold.patch_three_unambiguous_donors,
        'patch_restored_cells': len(fold.restored_patch_residuals),
        'patch_axial_abs_p90': p90(fold.restored_patch_residuals),
    }


def write_ply(path, points):
    with path.open('w') as result:
        result.write(f'ply\nformat ascii 1.0\nelement vertex {len(points)}\n')
        result.write('property float x\nproperty float y\nproperty float z\nend_header\n')
        np.savetxt(result, points, fmt='%.8f')


def compare_rgb(output, temp, name, labels, cameras, size, additions, filtered):
    image = cv2.resize(_read_image(temp / 'dense/images' / name, cv2.IMREAD_COLOR),
                       size, interpolation=cv2.INTER_AREA)
    rotation, translation, intrinsic = cameras[name]
    projection = intrinsic @ np.column_stack((rotation, translation))
    panels = []
    for title, points in [('RGB labels', np.empty((0, 3))), ('Three-spoke consensus', additions),
                          ('Consensus with RGB veto', filtered)]:
        panel = image.copy()
        for category, polygons in labels.items():
            color = (84, 211, 140) if category == 'spoke' else (68, 121, 250)
            cv2.polylines(panel, [np.array(p, dtype=np.int32) for p in polygons], True, color, 1, cv2.LINE_AA)
        if len(points):
            _, u, v, _ = _project_pixels(points, projection, panel.shape[:2])
            for x, y in zip(u, v):
                cv2.circle(panel, (int(x), int(y)), 1, (255, 228, 92), -1, cv2.LINE_AA)
        cv2.rectangle(panel, (10, 10), (405, 41), (25, 25, 28), -1)
        cv2.putText(panel, f'{name[6:10]} | {title}', (17, 31), cv2.FONT_HERSHEY_SIMPLEX,
                    .60, (245, 245, 245), 1, cv2.LINE_AA)
        panels.append(panel)
    if not cv2.imwrite(str(output), np.hstack(panels)):
        raise OSError(f'Could not write {output}')


def experiment(args):
    temp = args.project / 'temp'
    cloud = _read_cloud(temp / 'model_dense.ply')
    radial = np.linalg.norm(cloud[:, :2], axis=1)
    use = ((radial >= args.radius[0]) & (radial <= args.radius[1])
           & (cloud[:, 2] >= args.axial[0]) & (cloud[:, 2] <= args.axial[1]))
    folds = fivefold_predictions(cloud[use], args.phase, args.pitch, args.tolerance,
                                  front_layer=args.front_layer)
    additions = np.concatenate([fold.additions for fold in folds])
    wrong_phase = np.column_stack((rotate_xy(additions[:, :2], 36.), additions[:, 2]))
    size, radius, labels = load_annotations(args.annotations, args.phase_frame)
    cameras = load_cameras(temp / 'dense/sparse', size)
    angles = json.loads((args.project / 'turntable_capture.json').read_text())['angles_degrees']
    filtered, training_views = rgb_veto(additions, temp, cameras, angles, size,
                                         set(labels) | {args.phase_frame})
    evaluations = score_rgb(cloud, additions, filtered, wrong_phase, cameras, labels, size, radius)
    report = {
        'phase_degrees': args.phase, 'phase_frame': args.phase_frame, 'pitch': args.pitch,
        'front_layer': args.front_layer,
        'axial_tolerance': args.tolerance, 'radial_window': args.radius, 'axial_window': args.axial,
        'face_points': int(use.sum()), 'new_points': len(additions), 'points_after_rgb_veto': len(filtered),
        'rgb_filter_views': training_views, 'folds': [fold_report(fold) for fold in folds],
        'rgb': evaluations,
    }
    worst = max(evaluations, key=lambda name: evaluations[name]['symmetry']['opening']['occupied']
                - evaluations[name]['baseline']['opening']['occupied'])
    args.output.parent.mkdir(parents=True, exist_ok=True)
    if args.output.exists():
        raise FileExistsError(args.output)
    with tempfile.TemporaryDirectory(prefix='spoke-symmetry-', dir=args.output.parent) as scratch:
        ready = Path(scratch) / 'result'
        ready.mkdir()
        write_ply(ready / 'proposed-points.ply', additions)
        write_ply(ready / 'rgb-checked-points.ply', filtered)
        compare_rgb(ready / 'rgb-comparison.jpg', temp, worst, labels[worst], cameras, size,
                    additions, filtered)
        (ready / 'report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')
        ready.rename(args.output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('annotations', type=Path, nargs='+')
    parser.add_argument('--phase', type=float, required=True)
    parser.add_argument('--phase-frame', required=True)
    parser.add_argument('--pitch', type=float, required=True)
    parser.add_argument('--tolerance', type=float, required=True)
    parser.add_argument('--radius', nargs=2, type=float, required=True)
    parser.add_argument('--axial', nargs=2, type=float, required=True)
    parser.add_argument('--front-layer', action='store_true')
    args = parser.parse_args()
    if not np.isfinite([args.phase, args.pitch, args.tolerance, *args.radius, *args.axial]).all():
        parser.error('the phase and grid parameters must be finite')
    if not (args.pitch > 0 and args.tolerance > 0 and 0 < args.radius[0] < args.radius[1]
            and args.axial[0] < args.axial[1]):
        parser.error('enter positive grid parameters and increasing crop bounds')
    experiment(args)


if __name__ == '__main__':
    main()
