"""Fit and score the front rim of a turntable Dense cloud in scene units."""

import argparse
import json
import math
from pathlib import Path
import tempfile

from geomdl import NURBS, exchange, fitting
import numpy as np
from scipy.spatial import cKDTree
from scipy.stats import binned_statistic_2d

from turntable_holdout import _read_cloud


SECTOR_EDGES = np.linspace(0., 360., 37)


def profile_anchors(training, radius_range, expected_sectors=None):
    """Give each azimuth bin one vote when estimating the axial profile."""
    if not len(training):
        raise ValueError('No Dense points support the front flange in the training sectors')
    radius_edges = np.linspace(*radius_range, 17)
    samples = binned_statistic_2d(
        training[:, 0], training[:, 1], training[:, 2],
        statistic='median', bins=[SECTOR_EDGES, radius_edges],
    ).statistic
    counts = np.histogram2d(training[:, 0], training[:, 1], bins=[SECTOR_EDGES, radius_edges])[0]
    samples[counts < 5] = np.nan
    sectors = expected_sectors or np.count_nonzero(counts.sum(axis=1))
    supported = np.where(np.isfinite(samples).sum(axis=0) >= max(4, math.ceil(sectors / 2)))[0]
    bands = np.split(supported, np.where(np.diff(supported) != 1)[0] + 1)
    band = max(bands, key=len)
    if len(band) < 8:
        raise ValueError('The selected front rim needs eight consecutive supported radial bins')
    radii = (radius_edges[band] + radius_edges[band + 1]) / 2.
    return np.column_stack((radii, np.nanmedian(samples[:, band], axis=0)))


def fit_profile(anchors):
    curve = fitting.approximate_curve(anchors.tolist(), 3, ctrlpts_size=6)
    if np.any(np.diff(np.asarray(curve.ctrlpts)[:, 0]) <= 0):
        raise ValueError('The selected rim does not fit a single-valued radial profile')
    return curve


def sample_profile(curve):
    return np.asarray(curve.evaluate_list(np.linspace(0., 1., 321).tolist()))


def score_profile(profile, polar, tolerance=.01, sectors=None):
    window = (polar[:, 1] >= profile[0, 0]) & (polar[:, 1] <= profile[-1, 0])
    residual = polar[window, 2] - np.interp(polar[window, 1], *profile.T)
    # Include empty sectors in inverse coverage. Distances there are undefined.
    if sectors is None:
        sectors = np.unique(np.searchsorted(SECTOR_EDGES, polar[:, 0], side='right') - 1)
    distances = []
    for sector in sectors:
        sector_points = polar[window & (polar[:, 0] >= SECTOR_EDGES[sector])
                              & (polar[:, 0] < SECTOR_EDGES[sector + 1]), 1:]
        distance = cKDTree(sector_points).query(profile)[0] if len(sector_points) else np.full(len(profile), np.inf)
        distances.extend(distance)
    distances = np.asarray(distances)
    finite = distances[np.isfinite(distances)]
    return {
        'points': len(residual),
        'signed_axial_median': float(np.median(residual)) if len(residual) else None,
        'abs_axial_p50': float(np.median(abs(residual))) if len(residual) else None,
        'abs_axial_p90': float(np.percentile(abs(residual), 90)) if len(residual) else None,
        'profile_to_cloud_p90': float(np.percentile(finite, 90)) if len(finite) else None,
        'profile_coverage': float((distances <= tolerance).mean()) if len(distances) else None,
    }


def revolve(curve):
    # A rational quadratic circle at each profile control point preserves the
    # exact radius and axial coordinate throughout the revolution.
    directions = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0),
                  (-1, -1), (0, -1), (1, -1), (1, 0)]
    weights = [1. if i % 2 == 0 else math.sqrt(.5) for i in range(9)]
    surface = NURBS.Surface()
    surface.degree_u = curve.degree
    surface.degree_v = 2
    surface.set_ctrlpts([
        (r * x * w, r * y * w, z * w, w)
        for r, z in curve.ctrlpts for (x, y), w in zip(directions, weights)
    ], len(curve.ctrlpts), len(directions))
    surface.knotvector_u = curve.knotvector
    surface.knotvector_v = [0., 0., 0., .25, .25, .5, .5, .75, .75, 1., 1., 1.]
    return surface


def write_rim_obj(path, surface, radial_samples=49, angular_samples=360, *, ply=None):
    radial = np.linspace(0., 1., radial_samples)
    angular = np.linspace(0., 1., angular_samples, endpoint=False)
    vertices = surface.evaluate_list([(r, a) for r in radial for a in angular])
    rings = np.arange(1, len(vertices) + 1).reshape(radial_samples, angular_samples)
    previous, following = rings[:-1], rings[1:]
    previous_next = np.roll(previous, -1, axis=1)
    following_next = np.roll(following, -1, axis=1)
    faces = np.vstack((
        np.column_stack((previous.ravel(), following.ravel(), following_next.ravel())),
        np.column_stack((previous.ravel(), following_next.ravel(), previous_next.ravel())),
    ))
    with path.open('w') as file:
        file.write('# Fitted front flange, original Dense scene units\no front_flange\n')
        np.savetxt(file, vertices, fmt='v %.9f %.9f %.9f')
        file.write('s 1\n')
        np.savetxt(file, faces, fmt='f %d %d %d')
    if ply is not None:
        with ply.open('w') as file:
            file.write('ply\nformat ascii 1.0\n')
            file.write(f'element vertex {len(vertices)}\nproperty float x\nproperty float y\nproperty float z\n')
            file.write(f'element face {len(faces)}\nproperty list uchar int vertex_indices\nend_header\n')
            np.savetxt(file, vertices, fmt='%.9f %.9f %.9f')
            np.savetxt(file, faces - 1, fmt='3 %d %d %d')


def plot_profile(output, profile, linear, polar, reserved, holdouts):
    from matplotlib import pyplot as plt

    r_edges = np.linspace(profile[0, 0], profile[-1, 0], 17)
    mask = (polar[:, 1] >= r_edges[0]) & (polar[:, 1] <= r_edges[-1])
    angle, radius, axial = polar[mask].T
    residual = axial - np.interp(radius, *profile.T)
    histogram = binned_statistic_2d(angle, radius, residual, statistic='median',
                                   bins=[SECTOR_EDGES, r_edges]).statistic
    counts = np.histogram2d(angle, radius, bins=[SECTOR_EDGES, r_edges])[0]
    histogram[counts < 5] = np.nan
    fig, (profile_ax, residual_ax, count_ax) = plt.subplots(
        3, 1, figsize=(10, 9), layout='constrained',
    )
    train = ~reserved
    profile_ax.scatter(polar[train, 1], polar[train, 2], s=1, alpha=.05, label='Training points')
    profile_ax.plot(*linear.T, color='#b45309', linestyle='--', label='Linear fit')
    profile_ax.plot(*profile.T, color='black', linewidth=2., label='geomdl profile')
    profile_ax.set(xlabel='Radius (scene units)', ylabel='Axial z (scene units)', title='Front flange profile')
    profile_ax.legend(loc='upper left')
    limit = max(.001, np.percentile(abs(residual), 90))
    residual_image = residual_ax.pcolormesh(SECTOR_EDGES, r_edges, histogram.T,
                                            cmap='coolwarm', vmin=-limit, vmax=limit)
    counts_image = count_ax.pcolormesh(SECTOR_EDGES, r_edges, counts.T, cmap='viridis')
    fig.colorbar(residual_image, ax=residual_ax, label='Dense z − profile z (scene units)', extend='both')
    fig.colorbar(counts_image, ax=count_ax, label='Points')
    for ax, title in [(residual_ax, 'Median axial offset'), (count_ax, 'Dense support')]:
        ax.set(xlabel='Object azimuth (°)', ylabel='Radius (scene units)',
               xticks=np.arange(0, 361, 30), title=title)
        for lo, hi in holdouts:
            for bound in (lo, hi):
                ax.axvline(bound, color='black', linestyle='--', linewidth=1.)
            ax.text((lo + hi) / 2, 1.01, 'Reserved', horizontalalignment='center',
                    transform=ax.get_xaxis_transform(), fontsize=8)
    fig.savefig(output, dpi=150)
    plt.close(fig)


def experiment(points, output, radius_range, axial_range, holdouts, *, metadata=None):
    theta = np.degrees(np.arctan2(points[:, 1], points[:, 0])) % 360.
    radius = np.hypot(*points[:, :2].T)
    axial = points[:, 2]
    keep = (radius >= radius_range[0]) & (radius <= radius_range[1])
    keep &= (axial >= axial_range[0]) & (axial <= axial_range[1])
    polar = np.column_stack((theta, radius, axial))[keep]
    masks = [(polar[:, 0] >= lo) & (polar[:, 0] < hi) for lo, hi in holdouts]
    reserved = np.logical_or.reduce(masks)
    sectors = len(SECTOR_EDGES) - 1 - sum((hi - lo) // 10 for lo, hi in holdouts)
    anchors = profile_anchors(polar[~reserved], radius_range, expected_sectors=sectors)
    curve = fit_profile(anchors)
    profile = sample_profile(curve)
    slope = np.polyfit(*anchors.T, 1)
    linear = np.column_stack((profile[:, 0], np.polyval(slope, profile[:, 0])))
    tolerance = .01
    report = {
        **(metadata or {}),
        'units': 'Dense scene units', 'axis': 'original reconstruction +Z through origin',
        'radius_window': radius_range, 'axial_window': axial_range,
        'supported_radius_range': [curve.ctrlpts[0][0], curve.ctrlpts[-1][0]],
        'coverage_tolerance': tolerance, 'cloud_points': len(points),
        'training': score_profile(profile, polar[~reserved], tolerance),
        'holdouts': [
            {
                'azimuth_degrees': [lo, hi],
                'geomdl': score_profile(profile, polar[mask], tolerance, range(lo // 10, hi // 10)),
                'linear': score_profile(linear, polar[mask], tolerance, range(lo // 10, hi // 10)),
            }
            for (lo, hi), mask in zip(holdouts, masks)
        ],
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(prefix='profile-', dir=output.parent) as temp:
        ready = Path(temp) / 'result'
        ready.mkdir()
        surface = revolve(curve)
        write_rim_obj(ready / 'rim.obj', surface, ply=ready / 'rim.ply')
        exchange.export_json(surface, str(ready / 'rim.json'))
        plot_profile(ready / 'profile.png', profile, linear, polar, reserved, holdouts)
        (ready / 'report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')
        ready.rename(output)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cloud', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--radius', type=float, nargs=2, required=True)
    parser.add_argument('--axial', type=float, nargs=2, required=True)
    parser.add_argument('--holdout', type=int, nargs=2, action='append', required=True,
                        metavar=('START_DEGREES', 'END_DEGREES'))
    args = parser.parse_args()
    if any(not 0 <= lo < hi <= 360 or lo % 10 or hi % 10 for lo, hi in args.holdout):
        parser.error('holdouts must be increasing intervals with boundaries at multiples of 10°')
    if any(not np.isfinite(bounds).all() or bounds[0] >= bounds[1]
           for bounds in (args.radius, args.axial)) or args.radius[0] <= 0:
        parser.error('provide finite increasing radius and axial ranges with a positive radius')
    experiment(_read_cloud(args.cloud), args.output, args.radius, args.axial, args.holdout)


if __name__ == '__main__':
    main()
