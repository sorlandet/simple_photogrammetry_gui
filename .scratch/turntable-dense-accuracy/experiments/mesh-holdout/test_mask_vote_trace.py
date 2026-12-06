import unittest

import numpy as np

from mask_vote_trace import background_components, face_mask_clearance


class MaskVoteTraceTest(unittest.TestCase):
    def test_clearance_counts_the_limiting_sample_and_the_image_border(self):
        background = np.zeros((13, 13), dtype=bool)
        background[:, 2:] = True
        triangles = np.array([[[3, 5, 1], [5, 5, 1], [5, 7, 1]],
                              [[5, 5, 1], [7, 5, 1], [7, 7, 1]],
                              [[11, 5, 1], [12, 5, 1], [13, 7, 1]]], dtype=np.float32)
        np.testing.assert_array_equal(face_mask_clearance(triangles, np.eye(3, 4), background), [2, 4, 0])

    def test_internal_hole_is_separate_from_background_open_to_the_image_boundary(self):
        mask = np.array([[1, 1, 0, 0, 0],
                         [0, 1, 0, 1, 0],
                         [0, 0, 0, 1, 0],
                         [0, 0, 0, 0, 0]], dtype=bool)
        interior = background_components(mask)
        self.assertFalse(interior[1, 1])
        self.assertTrue(interior[1, 3])
        self.assertEqual(interior.sum(), 2)


if __name__ == "__main__":
    unittest.main()
