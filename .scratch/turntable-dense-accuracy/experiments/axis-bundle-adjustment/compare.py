"""Fit a shared orbit using only the training-view links of each angular fold."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import sqlite3

import numpy as np
from scipy.spatial.transform import Rotation

from axis_ba import AxisOrbit, bundle, camera_rotation, project_points, repo, triangulate


def load_pose_model(project):
    model = project / 'temp/sparse/0'
    capture = json.loads((project / 'turntable_capture.json').read_text())
    measured = np.deg2rad(capture['angles_degrees'])
    tilt, roll = np.deg2rad([capture['tilt_degrees'], capture['roll_degrees']])
    with (model / 'images.txt').open() as lines:
        rows = []
        for line in lines:
            if line.strip() and not line.startswith('#'):
                rows.append(line.split(maxsplit=9))
                next(lines)
    rows.sort(key=lambda row: row[9].strip())
    names = [row[9].strip() for row in rows]
    assert len(rows) == len(measured)
    for index, name in enumerate(names, start=1):
        assert Path(name).stem == f'frame_{index:04d}'
    saved = np.array([row[1:8] for row in rows], dtype=float)
    saved_r = Rotation.from_quat(saved[:, [1, 2, 3, 0]]).as_matrix()
    component = camera_rotation(0, tilt, roll).T @ saved[0, 4:]
    radius = np.linalg.norm(component[:2])
    bearing = np.arctan2(component[1], component[0])
    orbit = AxisOrbit(measured, np.array([tilt, roll, bearing]), radius, component[2])
    rotations, translation = orbit.cameras(np.zeros(3))
    np.testing.assert_allclose(rotations, saved_r, rtol=0, atol=3e-8)
    np.testing.assert_allclose(np.broadcast_to(translation, saved[:, 4:].shape), saved[:, 4:], atol=1e-8)
    camera = next(
        line.split() for line in (model / 'cameras.txt').read_text().splitlines()
        if line and not line.startswith('#')
    )
    assert camera[1] == 'SIMPLE_PINHOLE'
    intrinsic = np.array(camera[4:], dtype=float)
    return names, orbit, intrinsic


def load_matches(project, names):
    database = project / 'temp/colmap_features/database.db'
    name_to_index = {name: index for index, name in enumerate(names)}
    with sqlite3.connect(database.as_uri() + '?mode=ro&immutable=1', uri=True) as db:
        index = {
            image_id: name_to_index[name]
            for image_id, name in db.execute('SELECT image_id, name FROM images')
        }
        coordinates = {
            index[image_id]: np.frombuffer(content, '<f4').reshape(rows, cols)[:, :2].astype(float)
            for image_id, rows, cols, content in db.execute('SELECT image_id, rows, cols, data FROM keypoints')
        }
        pairs = []
        for pair_id, content in db.execute('SELECT pair_id, data FROM two_view_geometries WHERE rows > 0 ORDER BY pair_id'):
            i, j = divmod(pair_id, 2147483647)
            pairs.append((index[i], index[j], np.frombuffer(content, '<u4').reshape(-1, 2)))
    return coordinates, pairs


def sampson_distance(rotations, translation, model, first, second, xy1, xy2):
    relative = rotations[second] @ rotations[first].T
    x, y, z = translation - relative @ translation
    skew = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    essential = skew @ relative
    p = np.column_stack(((xy1 - model[1:]) / model[0], np.ones(len(xy1))))
    q = np.column_stack(((xy2 - model[1:]) / model[0], np.ones(len(xy2))))
    l2, l1 = p @ essential.T, q @ essential
    denominator = np.sqrt(np.sum(l1[:, :2]**2 + l2[:, :2]**2, axis=1))
    return abs(np.sum(q * l2, axis=1)) * model[0] / denominator


def angular_span(angles):
    ordered = np.sort(np.mod(angles, 2 * np.pi))
    return 2 * np.pi - np.diff(np.r_[ordered, ordered[0] + 2 * np.pi]).max()


def training_tracks(orbit, intrinsic, coordinates, pairs, held):
    rotations, translation = orbit.cameras(np.zeros(3))
    edges = []
    stats = Counter()
    for first, second, indexes in pairs:
        if first in held or second in held:
            continue
        stats['pairs'] += 1
        xy1 = coordinates[first][indexes[:, 0]]
        xy2 = coordinates[second][indexes[:, 1]]
        errors = sampson_distance(rotations, translation, intrinsic, first, second, xy1, xy2)
        moves = np.linalg.norm(xy1 - xy2, axis=1)
        reliable = (errors <= 4.) & (moves > 3.)
        for (i, j), error in zip(indexes[reliable], errors[reliable]):
            edges.append((error, (first, int(i)), (second, int(j))))
    stats['training_links'] = len(edges)
    parents, groups = {}, {}

    def root(node):
        if node not in parents:
            parents[node] = node
            groups[node] = {node[0]: node[1]}
        while parents[node] != node:
            parents[node] = parents[parents[node]]
            node = parents[node]
        return node

    for _, left, right in sorted(edges):
        l, r = root(left), root(right)
        if l == r or groups[l].keys() & groups[r].keys():
            continue
        if len(groups[l]) < len(groups[r]):
            l, r = r, l
        groups[l].update(groups.pop(r))
        parents[r] = l

    retained = []
    for group in groups.values():
        if len(group) >= 3 and angular_span(orbit.angles[list(group)]) >= np.deg2rad(8.):
            retained.append(sorted(group.items()))
    if not retained:
        raise ValueError('The training views contain no tracks with sufficient angular support')
    stats['tracks_before_triangulation_filter'] = len(retained)
    view = np.array([v for group in retained for v, _ in group])
    idx = np.array([k for group in retained for _, k in group])
    track = np.repeat(np.arange(len(retained)), [len(group) for group in retained])
    pixels = np.array([coordinates[v][k] for v, k in zip(view, idx)])
    xyz = triangulate(rotations, np.broadcast_to(translation, (len(rotations), 3)), view, track, pixels, intrinsic)
    image_points, rays, _ = project_points(orbit, np.zeros(3), xyz, view, track, intrinsic)
    residual = np.linalg.norm(image_points - pixels, axis=1)
    good = np.isfinite(xyz).all(axis=1)
    invalid = (residual > 8.) | (rays[:, 2] < translation[2] * .45) | (rays[:, 2] > translation[2] * 1.55)
    good[track[invalid]] = False
    if not good.any():
        raise ValueError('No training tracks survived the initial triangulation check')
    sample = good[track]
    mapping = np.cumsum(good) - 1
    stats['tracks'] = int(good.sum())
    stats['observations'] = int(sample.sum())
    return (xyz[good], view[sample], mapping[track[sample]], pixels[sample],
            {tuple(obs): int(t) for obs, t in zip(np.column_stack((view[sample], idx[sample])), mapping[track[sample]])},
            dict(stats))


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


def summarize(errors):
    if len(errors) == 0:
        return {}
    return {
        'median': float(np.median(errors)),
        'p90': float(np.percentile(errors, 90)),
        'within_2px': int(np.sum(errors <= 2.)),
    }


def pixel_error(orbit, delta, xyz, view, tracks, targets, intrinsic):
    return np.linalg.norm(project_points(orbit, delta, xyz, view, tracks, intrinsic)[0] - targets, axis=1)


def schur_eigenvalues(result):
    visible = result.jac[:, :3].toarray()
    point = result.jac[:, 3:]
    cross = (point.T @ visible).reshape(-1, 3, 3)
    blocks = (point.T @ point).tobsr(blocksize=(3, 3))
    np.testing.assert_array_equal(blocks.indices, np.arange(len(cross)))
    eliminated = np.sum(cross.transpose(0, 2, 1) @ np.linalg.solve(blocks.data, cross), axis=0)
    reduced = visible.T @ visible - eliminated
    return np.linalg.eigvalsh((reduced + reduced.T) / 2)


def write_pose_model(directory, project, names, orbit, offset):
    directory.mkdir(parents=True, exist_ok=True)
    seed = project / 'temp/sparse/0'
    (directory / 'cameras.txt').write_bytes((seed / 'cameras.txt').read_bytes())
    (directory / 'points3D.txt').write_bytes((seed / 'points3D.txt').read_bytes())
    rotations, translation = orbit.cameras(offset)
    quaternions = Rotation.from_matrix(rotations).as_quat()[:, [3, 0, 1, 2]]
    with (directory / 'images.txt').open('w') as dest:
        for i, (name, quaternion) in enumerate(zip(names, quaternions), start=1):
            dest.write(f'{i} ' + ' '.join(f'{value:.15g}' for value in np.r_[quaternion, translation]) + f' 1 {name}\n\n')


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
    parser.add_argument('--extra-holdout', type=float, help='Reserve one extra 50-degree block from fitting only.')
    args = parser.parse_args()
    project, output = args.project.resolve(), args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    names, orbit, intrinsic = load_pose_model(project)
    coordinates, pairs = load_matches(project, names)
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
