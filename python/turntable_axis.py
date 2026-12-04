"""Bundle adjustment with one turntable axis and known per-frame angles."""

from dataclasses import dataclass
from collections import Counter
import json
from pathlib import Path
import sqlite3

import numpy as np
from scipy.optimize import least_squares
from scipy.sparse import csr_matrix
from scipy.spatial.transform import Rotation

from turntable_poses import camera_rotation


@dataclass(frozen=True)
class AxisOrbit:
    angles: np.ndarray
    initial: np.ndarray
    radius: float
    height: float

    def cameras(self, delta):
        tilt, roll, bearing = self.initial + delta
        rotations = np.array([camera_rotation(angle, tilt, roll) for angle in self.angles])
        tilt_rotation = camera_rotation(0, tilt, roll)
        translation = tilt_rotation @ np.array([
            self.radius * np.cos(bearing),
            self.radius * np.sin(bearing),
            self.height,
        ])
        return rotations, translation


def project_points(orbit, delta, points, view, track, intrinsic):
    rotations, translation = orbit.cameras(delta)
    rays = np.einsum('nij,nj->ni', rotations[view], points[track]) + translation
    normalized = rays[:, :2] / rays[:, 2, None]
    return normalized * intrinsic[0] + intrinsic[1:], rays, rotations[view]


def triangulate(rotations, translation, view, track, observations, intrinsic):
    projection = np.concatenate((rotations[view], translation[view, :, None]), axis=2)
    normalized = (observations - intrinsic[1:]) / intrinsic[0]
    equations = normalized[:, :, None] * projection[:, 2, None, :] - projection[:, :2, :]
    normal = np.zeros((track.max() + 1, 4, 4))
    np.add.at(normal, track, equations.transpose(0, 2, 1) @ equations)
    _, eigenvectors = np.linalg.eigh(normal)
    point = eigenvectors[:, :, 0]
    return point[:, :3] / point[:, 3, None]


def bundle(orbit, points, view, track, observations, intrinsic, *, shared=True):
    pose_size = 3 if shared else 0
    rows = np.arange(2 * len(observations))
    point_cols = pose_size + np.repeat(track, 2)[:, None] * 3 + np.arange(3)
    cols = np.column_stack((np.broadcast_to(np.arange(pose_size), (len(rows), pose_size)), point_cols))
    sparse_rows = np.repeat(rows, cols.shape[1])
    sparse_cols = cols.ravel()
    step = 1e-6

    def unpack(params):
        delta = params[:pose_size] if shared else np.zeros(3)
        return delta, params[pose_size:].reshape(-1, 3)

    def evaluate(params, jacobian=False):
        delta, xyz = unpack(params)
        predicted, rays, rotations = project_points(orbit, delta, xyz, view, track, intrinsic)
        if not jacobian:
            return (predicted - observations).ravel()
        n = len(view)
        derivatives = np.zeros((n, 2, 3))
        derivatives[:, 0, 0] = derivatives[:, 1, 1] = intrinsic[0] / rays[:, 2]
        derivatives[:, :, 2] = -intrinsic[0] * rays[:, :2] / rays[:, 2, None]**2
        point_jacobian = (derivatives @ rotations).reshape(-1, 3)
        if shared:
            pose_jacobian = []
            for parameter in range(3):
                offset = np.eye(3)[parameter] * step
                plus = project_points(orbit, delta + offset, xyz, view, track, intrinsic)[0]
                minus = project_points(orbit, delta - offset, xyz, view, track, intrinsic)[0]
                pose_jacobian.append(((plus - minus) / (2 * step)).ravel())
            values = np.column_stack((*pose_jacobian, point_jacobian))
        else:
            values = point_jacobian
        return csr_matrix((values.ravel(), (sparse_rows, sparse_cols)), shape=(len(rows), len(params)))

    initial = np.r_[np.zeros(pose_size), points.ravel()]
    limits = np.r_[np.deg2rad([10, 10, 10])[:pose_size], np.full(points.size, np.inf)]
    result = least_squares(
        evaluate, initial, jac=lambda p: evaluate(p, jacobian=True), bounds=(-limits, limits),
        loss='soft_l1', f_scale=2.0, x_scale='jac', tr_solver='lsmr',
        tr_options={'atol': 1e-9, 'btol': 1e-9}, ftol=1e-7, max_nfev=180,
    )
    delta, adjusted = unpack(result.x)
    return delta, adjusted, result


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
    expected = [f'frame_{index:04d}' for index in range(1, len(measured) + 1)]
    if [Path(name).stem for name in names] != expected or len(names) < 3:
        raise ValueError('The saved video angles and camera model must cover the same frames')
    saved = np.array([row[1:8] for row in rows], dtype=float)
    saved_r = Rotation.from_quat(saved[:, [1, 2, 3, 0]]).as_matrix()
    component = camera_rotation(0, tilt, roll).T @ saved[0, 4:]
    radius = np.linalg.norm(component[:2])
    bearing = np.arctan2(component[1], component[0])
    orbit = AxisOrbit(measured, np.array([tilt, roll, bearing]), radius, component[2])
    rotations, translation = orbit.cameras(np.zeros(3))
    if (not np.allclose(rotations, saved_r, rtol=0, atol=3e-8)
            or not np.allclose(translation, saved[:, 4:], atol=1e-8)):
        raise ValueError('The saved camera model does not match the turntable capture')
    camera = next(
        line.split() for line in (model / 'cameras.txt').read_text().splitlines()
        if line and not line.startswith('#')
    )
    if camera[1] != 'SIMPLE_PINHOLE':
        raise ValueError('Pose refinement requires the shared SIMPLE_PINHOLE turntable camera')
    intrinsic = np.array(camera[4:], dtype=float)
    return names, orbit, intrinsic


def load_matches(database, names):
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
    (directory / 'points3D.txt').write_text('# No 3D points in the turntable camera model\n')
    rotations, translation = orbit.cameras(offset)
    quaternions = Rotation.from_matrix(rotations).as_quat()[:, [3, 0, 1, 2]]
    with (directory / 'images.txt').open('w') as dest:
        for i, (name, quaternion) in enumerate(zip(names, quaternions), start=1):
            dest.write(f'{i} ' + ' '.join(f'{value:.15g}' for value in np.r_[quaternion, translation]) + f' 1 {name}\n\n')
