"""Exercise the constrained solver on a scene with a known camera offset."""

import unittest

import numpy as np

from axis_ba import AxisOrbit, bundle, project_points
from compare import held_out_observations
from score_dense import transfer_error


class AxisBundleAdjustmentTest(unittest.TestCase):
    def test_recovers_shared_pose_offset_without_changing_angular_steps(self):
        rng = np.random.default_rng(24)
        theta = np.deg2rad(np.arange(0, 360, 20))
        orbit = AxisOrbit(theta, np.array([np.deg2rad(43), 0, 0.9]), 2.5, 2.4)
        expected = np.deg2rad([1.8, -0.6, 1.2])
        points = rng.uniform([-0.7, -0.7, -0.25], [0.7, 0.7, 0.2], (25, 3))
        view = np.tile(np.arange(len(theta)), len(points))
        point = np.repeat(np.arange(len(points)), len(theta))
        intrinsic = np.array([1300., 600., 340.])
        observations = project_points(orbit, expected, points, view, point, intrinsic)[0]
        actual, _, result = bundle(orbit, points, view, point, observations, intrinsic)
        np.testing.assert_allclose(actual, expected, atol=2e-5)
        self.assertLess(result.cost, 1e-4)
        rotations, translation = orbit.cameras(actual)
        centers = -(rotations.transpose(0, 2, 1) @ translation)
        np.testing.assert_allclose(np.linalg.norm(centers[:, :2], axis=1), orbit.radius)
        np.testing.assert_allclose(centers[:, 2], -orbit.height)
        np.testing.assert_allclose(
            rotations[1:] @ rotations[:-1].transpose(0, 2, 1),
            np.broadcast_to(rotations[1] @ rotations[0].T, (len(theta) - 1, 3, 3)),
        )

    def test_held_out_observations_need_agreeing_training_views(self):
        positions = {2: np.array([[3., 4.], [10., 11.], [17., 18.]])}
        training_tracks = {(0, 0): 5, (1, 0): 5, (0, 1): 8, (1, 1): 9}
        pairs = [
            (0, 2, np.array([[0, 0], [1, 1], [0, 2]])),
            (1, 2, np.array([[0, 0], [1, 1]])),
        ]
        ids, views, pixels = held_out_observations(positions, pairs, {2}, training_tracks)
        np.testing.assert_array_equal(ids, [5])
        np.testing.assert_array_equal(views, [2])
        np.testing.assert_array_equal(pixels, [[3., 4.]])

    def test_transfer_scores_a_known_surface_sample_directly_in_rgb(self):
        camera = np.array([[100., 0., 0.], [0., 100., 0.], [0., 0., 1.]])
        poses = {'a': (np.eye(3), np.zeros(3)), 'b': (np.eye(3), np.array([1., 0., 0.]))}
        probes = {'a': {'target': 'b', 'probes': [{'start': [0, 0], 'end': [49., 0]}]}}
        samples, errors = transfer_error(np.array([[0., 0., 2.]]), poses, camera,
                                         {'a', 'b'}, probes, 1.5, 'frontmost')
        self.assertEqual(samples, [('a', 'b', 0, 0)])
        np.testing.assert_allclose(errors, [1.])


if __name__ == '__main__':
    unittest.main()
