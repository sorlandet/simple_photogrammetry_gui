import unittest

import cv2
import numpy as np

from edge_support import same_side_rejections


class EdgeSupportTest(unittest.TestCase):
    def test_same_side_depth_rejects_a_foreground_seed_that_leaks_across_an_rgb_edge(self):
        color = np.zeros((17, 17, 3), np.uint8)
        color[:, :8] = 210
        lab = cv2.cvtColor(color, cv2.COLOR_BGR2LAB)
        candidate = np.array([[8, 8], [7, 8]])
        depths = np.full((17, 17), 4., dtype=np.float32)
        depths[:, :8] = 2.
        depths[8, 8] = 2.  # copied from the other side of the color edge
        clear = np.zeros(depths.shape, dtype=bool)
        np.testing.assert_array_equal(same_side_rejections(lab, depths, clear, candidate, [2., 2.]),
                                      [True, False])

        # The same visible RGB edge is harmless when the surface really has one depth.
        np.testing.assert_array_equal(same_side_rejections(lab, np.full_like(depths, 2.), clear,
                                                         candidate, [2., 2.]), [False, False])
