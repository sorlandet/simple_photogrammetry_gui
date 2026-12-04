"""Fit a turntable rim silhouette and intersect the source masks with its projection."""

import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
import tempfile

import cv2
import numpy as np
from scipy.optimize import least_squares

from turntable_colmap_features import camera_parameters, image_poses
from turntable_poses import camera_rotation, write_model


@dataclass(frozen=True)
class WheelFit:
    parameters: np.ndarray
    envelope: np.ndarray
    front: np.ndarray
    padding: int
    residual_p75: float
    directions: int


def _unit_circle(count):
    angle = np.linspace(0., math.tau, count, endpoint=False)
    return np.column_stack((np.cos(angle), np.sin(angle)))


def _project_rims(parameters, intrinsic, rings):
    tx, ty, tz, tilt, roll = parameters
    camera = rings @ camera_rotation(0., tilt, roll).T + [tx, ty, tz]
    pixel = camera @ intrinsic.T
    return pixel[:, :2] / pixel[:, 2:3]


def fit_wheel(masks, intrinsic, width_over_radius, initial):
    """Fit the visible front lip and bound the projection of a cylindrical barrel."""
    if width_over_radius is not None and (
        not math.isfinite(width_over_radius) or width_over_radius <= 0
    ):
        raise ValueError('The overall width must be positive')
    extent = np.array(masks[0].shape[::-1]) - 1
    directions = _unit_circle(96)
    supports = []
    for mask in masks:
        contours, _ = cv2.findContours((mask >= 128).astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        if not contours:
            continue
        contour = cv2.convexHull(max(contours, key=cv2.contourArea)).reshape(-1, 2)
        projection = contour @ directions.T
        support = np.max(projection, axis=0)
        witnesses = contour[projection.argmax(axis=0)]
        # A cropped edge is a lower bound on size, so exclude its support from the fit.
        clipped = np.any((witnesses <= 1) | (witnesses >= extent - 1), axis=1)
        supports.append(np.where(clipped, np.nan, support))
    if not supports:
        raise ValueError('The masks contain no wheel contour')
    circle = _unit_circle(360)
    front = np.column_stack((circle, np.zeros(len(circle))))
    rear = None if width_over_radius is None else front - [0., 0., width_over_radius]
    max_tilt = math.pi / 2 - .001

    def project_envelope(parameters):
        lip = _project_rims(parameters, intrinsic, front)
        if rear is not None:
            return np.vstack((lip, _project_rims(parameters, intrinsic, rear)))
        # With no width, bound every point behind the lip by the line from its
        # front projection to the wheel axis's vanishing point.
        axis = intrinsic @ -camera_rotation(0., *parameters[3:])[:, 2]
        return np.vstack((lip, axis[:2] / axis[2]))

    seed = np.asarray(initial, dtype=float).copy()
    seed[2:4] = np.clip(seed[2:4], [1.01, .001], [np.inf, max_tilt])
    projected = project_envelope(seed)
    front_support, rear_support = projected[:len(front)], projected[len(front):]
    # The lower half can be joined to the barrel or the table in the mask.
    # Only the front lip can provide an uncensored rim observation in these directions.
    visible_lip = (front_support @ directions.T).max(axis=0) >= (rear_support @ directions.T).max(axis=0)
    samples = np.asarray(supports)
    usable = visible_lip & (np.isfinite(samples).sum(axis=0) > len(samples) / 2)
    if usable.sum() < 24:
        raise ValueError('Too few uncropped front rim directions to fit the wheel')
    target = np.nanmedian(samples[:, usable], axis=0)
    directions = directions[usable]

    def residual(parameters):
        pixels = _project_rims(parameters, intrinsic, front)
        return (pixels @ directions.T).max(axis=0) - target

    fitted = least_squares(
        residual, seed, loss='cauchy' if rear is None else 'soft_l1', f_scale=3., x_scale='jac',
        bounds=([-np.inf, -np.inf, 1.01, 0., seed[4] - math.pi / 2],
                [np.inf, np.inf, np.inf, max_tilt, seed[4] + math.pi / 2]),
    )
    if not fitted.success or not np.isfinite(fitted.x).all():
        raise ValueError('Could not fit the projected rim to the masks')
    projected = project_envelope(fitted.x)
    error = float(np.percentile(abs(fitted.fun), 75))
    return WheelFit(fitted.x, projected, projected[:len(front)], math.ceil(error + 2.), error, int(usable.sum()))


def clip_mask(mask, silhouette, padding):
    envelope = np.zeros(mask.shape, dtype=np.uint8)
    hull = cv2.convexHull(np.rint(silhouette).astype(np.int32))
    cv2.fillConvexPoly(envelope, hull, 255)
    size = 2 * padding + 1
    envelope = cv2.dilate(envelope, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (size, size)))
    return cv2.bitwise_and(mask, envelope)


def read_dimensions(settings):
    diameter, width = (settings.get(key) for key in ('outside_diameter_mm', 'overall_width_mm'))
    pcd = settings.get('pcd_mm')
    pcd = None if pcd is None else float(pcd)
    if pcd is not None and (not math.isfinite(pcd) or pcd <= 0):
        raise ValueError('PCD must be positive')
    if diameter is None and width is None:
        return None, None, pcd
    if diameter is None or width is None:
        raise ValueError('Enter positive outside diameter and overall width in millimeters')
    diameter, width = float(diameter), float(width)
    if not (math.isfinite(diameter) and diameter > 0 and math.isfinite(width) and width > 0):
        raise ValueError('Enter positive outside diameter and overall width in millimeters')
    if pcd is not None and pcd >= diameter:
        raise ValueError('PCD must be smaller than the outside diameter')
    return diameter, width, pcd


def refine_project(project, output, *, replace=False):
    settings = project / 'wheel_geometry.json'
    dimensions = json.loads(settings.read_text()) if settings.exists() else {}
    diameter, rim_width, pcd = read_dimensions(dimensions)
    width_over_radius = None if diameter is None else 2. * rim_width / diameter
    capture = json.loads((project / 'turntable_capture.json').read_text())
    seed = project / 'temp/sparse/0'
    poses = image_poses(seed)
    camera, w, h, f, u, v = camera_parameters(seed)
    if camera != 'SIMPLE_PINHOLE':
        raise ValueError('Rim fit requires a shared SIMPLE_PINHOLE turntable camera')
    w, h, f, u, v = int(w), int(h), float(f), float(u), float(v)
    intrinsic = np.array([[f, 0., u - .5], [0., f, v - .5], [0., 0., 1.]])
    names = sorted(poses)
    angles = np.deg2rad(capture['angles_degrees'])
    if len(names) < 3 or len(names) != len(angles) or any(
        Path(name).stem != f'frame_{i:04d}' for i, name in enumerate(names, 1)
    ):
        raise ValueError('The camera model must match the saved video frames')
    tilt, roll = np.deg2rad([capture['tilt_degrees'], capture['roll_degrees']])
    initial = [*poses[names[0]][4:], tilt, roll]
    raw_masks = project / 'temp/image_masks'

    def read_mask(name):
        file = raw_masks / f'{name}.png'
        mask = cv2.imread(str(file), cv2.IMREAD_GRAYSCALE)
        if mask is None or mask.shape != (h, w):
            raise ValueError(f'Mask does not match the calibrated frame {name}')
        return mask

    sample = np.linspace(0, len(names) - 1, min(24, len(names)), dtype=int)
    fit = fit_wheel([read_mask(names[i]) for i in sample], intrinsic, width_over_radius, initial)
    tx, ty, tz, tilt, roll = fit.parameters
    captures = {**capture, 'tilt_degrees': math.degrees(tilt), 'roll_degrees': math.degrees(roll)}
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists() and not replace:
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(prefix='rim-fit-', dir=output.parent) as scratch:
        ready = Path(scratch) / 'result'
        masks = ready / 'masks'
        masks.mkdir(parents=True)
        retained = foreground = 0
        preview = None
        for name in names:
            raw = read_mask(name)
            clipped = clip_mask(raw, fit.envelope, fit.padding)
            kept = int(np.count_nonzero(clipped))
            if not kept or not cv2.imwrite(str(masks / f'{name}.png'), clipped):
                raise ValueError(f'Could not write the fitted rim mask for {name}')
            original = int(np.count_nonzero(raw))
            retained += kept
            foreground += original
            if preview is None or original - kept > preview[0]:
                preview = (original - kept, name, raw != clipped)
        _, name, removed = preview
        rgb = cv2.imread(str(project / 'temp/images_scaled' / name))
        if rgb is None or rgb.shape[:2] != (h, w):
            raise ValueError(f'Could not load the preview image {name}')
        rgb[removed] = np.rint(.40 * rgb[removed] + .60 * np.array([80, 45, 239])).astype(np.uint8)
        cv2.polylines(rgb, [np.rint(fit.front).astype(np.int32)], True, (237, 221, 91), 2, cv2.LINE_AA)
        if not cv2.imwrite(str(ready / 'preview.png'), rgb):
            raise ValueError('Could not write the rim overlay')
        write_model(ready / 'sparse', names, angles, w, h, u, v, f, tilt, tz, roll,
                    translation=(tx, ty, tz))
        (ready / 'turntable_capture.json').write_text(json.dumps(captures, indent=2) + '\n')
        report = {
            'method': 'rim_geometry', 'images': len(names), 'preview_frame': name,
            'envelope_mode': 'axial' if diameter is None else 'measured',
            'outside_diameter_mm': diameter, 'overall_width_mm': rim_width, 'pcd_mm': pcd,
            'mm_per_scene_unit': None if diameter is None else diameter / 2.,
            'tilt_degrees': captures['tilt_degrees'],
            'roll_degrees': captures['roll_degrees'], 'fitting_directions': fit.directions,
            'support_residual_p75_px': fit.residual_p75, 'padding_px': fit.padding,
            'removed_foreground_fraction': (foreground - retained) / foreground,
        }
        (ready / 'report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')
        previous = Path(scratch) / 'previous'
        if output.exists():
            if not replace:
                raise FileExistsError(output)
            saved = json.loads((output / 'report.json').read_text())
            if not isinstance(saved, dict) or saved.get('method') != 'rim_geometry':
                raise ValueError(f'Expected an existing rim geometry fit at {output}')
            output.rename(previous)
        try:
            ready.rename(output)
        finally:
            if previous.exists() and not output.exists():
                previous.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--replace', action='store_true', help='Replace a saved rim fit after computing the new one')
    args = parser.parse_args()
    try:
        refine_project(args.project.resolve(), args.output.resolve(), replace=args.replace)
    except (OSError, KeyError, ValueError, cv2.error) as error:
        parser.exit(1, f'{error}\n')


if __name__ == '__main__':
    main()
