"""Bundle adjustment with one turntable axis and known per-frame angles."""

from dataclasses import dataclass
from pathlib import Path
import sys

import numpy as np
from scipy.optimize import least_squares
from scipy.sparse import csr_matrix

repo = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(repo / 'python'))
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
