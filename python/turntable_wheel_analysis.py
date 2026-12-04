"""Generate wheel diagnostics from a project's existing turntable Dense cloud."""

import argparse
import json
import os
from pathlib import Path
import tempfile

import numpy as np

from turntable_holdout import _read_cloud


def estimate_rim_frame(points):
    radius = np.linalg.norm(points[:, :2], axis=1)
    azimuth = np.arctan2(points[:, 1], points[:, 0])
    sectors = (((np.degrees(azimuth) % 360.) // 10) % 36).astype(int)
    edges = [np.percentile(radius[sectors == sector], 99.5) for sector in range(36)
             if np.count_nonzero(sectors == sector) >= 32]
    if len(edges) < 24:
        raise ValueError('The Dense cloud needs broader coverage around the rotation axis')
    outer = float(np.median(edges))
    z = points[(radius >= .90 * outer) & (radius <= .99 * outer), 2]
    if outer <= 0. or not len(z):
        raise ValueError('The Dense cloud has no usable outer rim reference')
    return outer, float(np.median(z))


def estimate_spoke_phase(xy, radius_range, pitch):
    cells = np.unique(np.floor(xy / pitch), axis=0)
    centers = (cells + .5) * pitch
    radius = np.linalg.norm(centers, axis=1)
    mid = np.mean(radius_range)
    harmonics = []
    for lo, hi in ((radius_range[0], mid), (mid, radius_range[1])):
        x, y = centers[(radius >= lo) & (radius < hi)].T
        if len(x) < 36:
            raise ValueError('Too few occupied cells to identify a five-spoke pattern')
        harmonics.append(np.mean(np.exp(5j * np.arctan2(y, x))))
    strengths = [float(abs(value)) for value in harmonics]
    difference = abs(np.degrees(np.angle(harmonics[0] * np.conj(harmonics[1]))) / 5.)
    if min(strengths) < .12 or difference > 12.:
        raise ValueError('The Dense cloud shows no consistent five-spoke pattern in the face band')
    phase = float(np.degrees(np.angle(sum(harmonics))) / 5.) % 72.
    return phase, strengths


def _plot_spokes(output, points, additions, filtered, rows):
    from matplotlib import pyplot as plt

    fig, (cloud, gap) = plt.subplots(1, 2, figsize=(11, 5), layout='constrained')
    cloud.scatter(*points[::2, :2].T, s=1, c='#64748b', alpha=.20, label='Dense face band')
    cloud.scatter(*additions[:, :2].T, s=12, c='#fb923c', alpha=.55, label='Symmetry proposals')
    if filtered is not None:
        cloud.scatter(*filtered[:, :2].T, s=6, c='#0891b2', label='After RGB veto')
    cloud.set(aspect='equal', title='Candidate points in the original XY plane', xlabel='X', ylabel='Y')
    cloud.legend(loc='upper right', fontsize=8)
    index = np.arange(len(rows))
    gap.bar(index, [row['patch_observed_cells_with_depth'] for row in rows], color='#cbd5e1', label='Observed cells')
    gap.bar(index, [row['patch_restored_cells'] for row in rows], color='#0e7490', label='Predicted from other spokes')
    gap.set(xticks=index, xticklabels=[f"{row['center_azimuth_degrees']:.1f}°" for row in rows],
            ylabel='Cells', title='Simulated gaps · one held-out spoke per fold')
    gap.legend(fontsize=8)
    fig.savefig(output, dpi=130)
    plt.close(fig)


def _analyze_spokes(project, points, output, outer, axial):
    from turntable_spoke_symmetry import fivefold_predictions, fold_report, load_cameras, rgb_veto, write_ply

    scale = outer / .92
    radius_range = (.33 * scale, .65 * scale)
    axial_range = (axial - .117 * scale, axial + .093 * scale)
    pitch, tolerance = .01 * scale, .035 * scale
    radius = np.linalg.norm(points[:, :2], axis=1)
    keep = ((radius >= radius_range[0]) & (radius <= radius_range[1])
            & (points[:, 2] >= axial_range[0]) & (points[:, 2] <= axial_range[1]))
    face = points[keep]
    phase, strength = estimate_spoke_phase(face[:, :2], radius_range, pitch)
    folds = fivefold_predictions(face, phase, pitch, tolerance, front_layer=True,
                                  patch_range=(.40 * scale, .62 * scale))
    additions = np.concatenate([fold.additions for fold in folds])
    temp = project / 'temp'
    checked = None
    rgb_error = None
    views = []
    try:
        angles = json.loads((project / 'turntable_capture.json').read_text())['angles_degrees']
        size = (640, 360)
        cameras = load_cameras(temp / 'dense/sparse', size)
        checked, views = rgb_veto(additions, temp, cameras, angles, size, set())
    except (OSError, ValueError, KeyError, IndexError) as error:
        rgb_error = str(error)
    rows = [fold_report(fold) for fold in folds]
    report = {
        'phase_degrees': phase, 'phase_source': 'fivefold harmonic of the Dense face band',
        'phase_strengths': strength, 'pitch': pitch, 'axial_tolerance': tolerance,
        'radius_window': radius_range, 'axial_window': axial_range,
        'new_points': len(additions), 'rgb_check_error': rgb_error, 'rgb_filter_views': views,
        'folds': rows,
    }
    if checked is not None:
        report['points_after_rgb_veto'] = len(checked)
    with tempfile.TemporaryDirectory(prefix='spokes-', dir=output.parent) as scratch:
        ready = Path(scratch) / 'result'
        ready.mkdir()
        write_ply(ready / 'proposed-points.ply', additions)
        if checked is not None:
            write_ply(ready / 'rgb-checked-points.ply', checked)
        _plot_spokes(ready / 'symmetry.png', face, additions, checked, rows)
        (ready / 'report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')
        ready.rename(output)


def analyze(project, mode, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise FileExistsError(output)
    points = _read_cloud(project / 'temp/model_dense.ply')
    points = points[np.isfinite(points).all(axis=1)]
    radius, axial = estimate_rim_frame(points)
    if mode == 'rim':
        from turntable_rim_profile import experiment

        scale = radius / .92
        experiment(points, output, (.835 * scale, .900 * scale),
                   (axial - .057 * scale, axial + .038 * scale), [(30, 80), (270, 320)],
                   metadata={'outer_reference': radius, 'axial_reference': axial})
    else:
        _analyze_spokes(project, points, output, radius, axial)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('mode', choices=('rim', 'spokes'))
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    try:
        with tempfile.TemporaryDirectory(prefix='wheel-plot-') as config:
            os.environ.setdefault('MPLCONFIGDIR', config)
            os.environ.setdefault('MPLBACKEND', 'Agg')
            analyze(args.project, args.mode, args.output)
    except ModuleNotFoundError as error:
        parser.exit(1, f'Wheel analysis needs geomdl and Matplotlib in the app Python environment. {error}\n')
    except (OSError, ValueError) as error:
        parser.exit(1, f'{error}\n')


if __name__ == '__main__':
    main()
