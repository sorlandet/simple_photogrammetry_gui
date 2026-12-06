import unittest

import numpy as np

from training_motion import classify_motion, endpoint_geometry, supporting_pixels


class TrainingMotionTest(unittest.TestCase):
    def test_stationary_and_rotating_models_are_compared_only_when_separable(self):
        start = np.zeros((5, 2))
        expected = np.array([[8., 0.], [8., 0.], [3., 0.], [8., 0.], [8., 0.]])
        tracked = np.array([[.5, 0.], [7.5, 0.], [.5, 0.], [4., 0.], [np.nan, 0.]])
        result = classify_motion(start, expected, tracked, np.ones(5, dtype=bool))
        self.assertEqual(result.tolist(), ["static", "rotating", "unresolved", "other", "unresolved"])

    def test_pcl_support_returns_actual_unique_pixels_in_the_source_map(self):
        xyz = np.array([[2.01, 2., 1.], [2.02, 2., 1.01], [2., 2., 2.], [3., 3., 1.]])
        samples = np.zeros((5, 5))
        samples[2, 2], samples[1, 1] = 1., 2.1
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        xy, depth = supporting_pixels(xyz, projection, samples, .02)
        np.testing.assert_array_equal(xy, [[2, 2]])
        np.testing.assert_array_equal(depth, [1.])

    def test_endpoint_geometry_distinguishes_a_wrong_depth_from_off_ray_motion(self):
        k = np.diag([10., 10., 1.])
        camera = np.eye(3), np.zeros(3), k
        target = np.eye(3), np.array([1., 0., 0.]), k
        xy = np.zeros((2, 2))
        endpoints = np.array([[2., 0.], [2., 3.]])
        distance, alternative = endpoint_geometry(xy, endpoints, camera, target)
        np.testing.assert_allclose(distance, [0, 3])
        self.assertAlmostEqual(alternative[0], 5)
