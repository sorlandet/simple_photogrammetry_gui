"""Fit a shared orbit using only the training-view links of each angular fold."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import sys

import numpy as np
repo = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(repo / 'python'))
from turntable_axis import (
    bundle, load_matches, load_pose_model, pixel_error, schur_eigenvalues,
    summarize, training_tracks, triangulate, write_pose_model,
)


def held_out_observations(coordinates, pairs, held, membership):
    votes = defaultdict(Counter)
    for i, j, indexes in pairs:
        if (i in held) == (j in held):
            continue
        if i in held:
            i, j = j, i
            indexes = indexes[:, ::-1]
        for train_idx, test_idx in indexes:
            point = membership.get((i, int(train_idx)))
            if point is not None:
                votes[(j, int(test_idx))][point] += 1

    by_track_view = defaultdict(list)
    for (view, index), support in votes.items():
        if len(support) == 1:
            track, count = next(iter(support.items()))
            if count >= 2:
                by_track_view[(track, view)].append(index)
    values = [
        (track, view, coordinates[view][indices[0]])
        for (track, view), indices in sorted(by_track_view.items()) if len(indices) == 1
    ]
    return (np.array([t for t, _, _ in values], dtype=int),
            np.array([v for _, v, _ in values], dtype=int),
            np.array([px for _, _, px in values]).reshape(-1, 2))


def independent_probes(names, orbit, delta, held, intrinsic):
    samples = json.loads((repo / '.scratch/turntable-dense-accuracy/ssr-5-spoke-tracks.json').read_text())['frames']
    rotations, translation = orbit.cameras(delta)
    translated = np.broadcast_to(translation, (len(rotations), 3))
    intrinsics_640 = np.r_[intrinsic[0] * .5, intrinsic[1:] * .5 - .5]
    errors = []
    for first, pair in samples.items():
        i, j = names.index(first), names.index(pair['target'])
        if i not in held or j not in held:
            continue
        samples = pair['probes']
        observed = np.array([value for p in samples for value in (p['start'], p['end'])])
        views = np.tile([i, j], len(samples))
        track = np.repeat(np.arange(len(samples)), 2)
        xyz = triangulate(rotations, translated, views, track, observed, intrinsics_640)
        residual = pixel_error(orbit, delta, xyz, views, track, observed, intrinsics_640)
        errors.extend(residual.reshape(-1, 2).mean(axis=1))
    return {'probes': len(errors), **summarize(np.array(errors))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--match-database', type=Path, help='Read verified matches from this COLMAP database copy.')
    parser.add_argument('--extra-holdout', type=float, help='Reserve one extra 50-degree block from fitting only.')
    args = parser.parse_args()
    project, output = args.project.resolve(), args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    names, orbit, intrinsic = load_pose_model(project)
    database = args.match_database.resolve() if args.match_database else project / 'temp/colmap_features/database.db'
    coordinates, pairs = load_matches(database, names)
    results = {}
    degrees = np.rad2deg(orbit.angles)
    for sector in (30, 300):
        held = set(np.flatnonzero((degrees - sector) % 360 < 50).tolist())
        excluded = held if args.extra_holdout is None else held | set(
            np.flatnonzero((degrees - args.extra_holdout) % 360 < 50).tolist()
        )
        x0, views, points, pixels, membership, counts = training_tracks(
            orbit, intrinsic, coordinates, pairs, excluded,
        )
        print(sector, counts, flush=True)
        reference_delta, reference, fixed = bundle(orbit, x0, views, points, pixels, intrinsic, shared=False)
        delta, fitted, outcome = bundle(orbit, reference, views, points, pixels, intrinsic)
        print(sector, 'axis offsets degrees', np.rad2deg(delta), 'converged', outcome.success, outcome.nfev, flush=True)
        view_track, view, observed = held_out_observations(coordinates, pairs, held, membership)
        eigenvalues = schur_eigenvalues(outcome).tolist()
        assert set(views).isdisjoint(excluded)
        assert set(view) <= held
        assert len(view_track) > 10
        fold = {
            'held_out': [names[i] for i in sorted(held)],
            'training': counts,
            'held_out_tracks': len(np.unique(view_track)),
            'held_out_views': len(np.unique(view)),
            'held_out_observations': len(view),
            'delta_degrees': np.rad2deg(delta).tolist(),
            'fixed_fit_ok': bool(fixed.success),
            'axis_fit_ok': bool(outcome.success),
            'axis_function_evaluations': outcome.nfev,
            'axis_cost': float(outcome.cost),
            'axis_optimality': float(outcome.optimality),
            'axis_schur_eigenvalues': eigenvalues,
        }
        for label, offset, xyz in [('fixed', reference_delta, reference), ('axis', delta, fitted)]:
            fold[label] = {
                'train': summarize(pixel_error(orbit, offset, xyz, views, points, pixels, intrinsic)),
                'held_out': summarize(pixel_error(orbit, offset, xyz, view, view_track, observed, intrinsic)),
                'independent_rgb_640': independent_probes(names, orbit, offset, held, intrinsic),
            }
        write_pose_model(output / str(sector) / 'sparse', project, names, orbit, delta)
        results[str(sector)] = fold
        print(sector, json.dumps(fold, ensure_ascii=False), flush=True)
        (output / 'bundle-results.json').write_text(json.dumps(results, indent=2) + '\n')


if __name__ == '__main__':
    main()
