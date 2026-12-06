import unittest

import numpy as np

from opening_rays import point_votes, unproject_hits
from turntable_free_space import _separated_support


class OpeningRayTest(unittest.TestCase):
    def test_camera_depth_recovers_wheel_axis_height_under_tilted_camera(self):
        rotation = np.array([[0, 0, 1], [0, 1, 0], [-1, 0, 0]])
        translation = np.array([1., 2., 4.])
        k = np.array([[10., 0., 2.], [0., 12., 4.], [0., 0., 1.]])
        wheel = np.array([[2., 1., .15], [.4, .8, -.06]])
        camera = wheel @ rotation.T + translation
        pixel = (camera @ k.T)[:, :2] / camera[:, 2, None]
        np.testing.assert_allclose(unproject_hits(pixel, camera[:, 2], rotation, translation, k), wheel)

    def test_a_deeper_measurement_is_free_space_not_foreground_support(self):
        points = np.array([[2., 2., 1.], [4., 4., 2.], [6., 6., 3.]])
        camera = np.column_stack((np.eye(3), np.zeros(3)))
        depth = np.full((5, 5), 2.)
        views = [(5, camera, depth), (95, camera, depth)]
        support = point_votes(points, views, matching_tolerance=.02)
        free_space = point_votes(points, views)
        np.testing.assert_array_equal(_separated_support(support), [False, True, False])
        np.testing.assert_array_equal(_separated_support(free_space), [True, False, False])
