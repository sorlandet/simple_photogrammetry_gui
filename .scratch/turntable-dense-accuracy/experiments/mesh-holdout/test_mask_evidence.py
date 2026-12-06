import unittest

import numpy as np

from mask_evidence import conservative_background, count_background


class MaskEvidenceTest(unittest.TestCase):
    def test_a_reduced_pixel_is_background_only_if_its_native_block_is_clear(self):
        mask = np.zeros((4, 4), dtype=np.uint8)
        mask[0, 0] = 255
        np.testing.assert_array_equal(conservative_background(mask, (2, 2)),
                                      [[False, True], [True, True]])

    def test_mask_scores_keep_openings_and_metal_separate(self):
        bg = np.array([[True, True, False], [True, False, False], [False, False, False]])
        labels = {"opening": [[[0, 0], [1, 0], [1, 1], [0, 1]]],
                  "spoke": [[[2, 0], [2, 1], [2, 2]]]}
        self.assertEqual(count_background(bg, labels),
                         {"opening": {"pixels": 4, "background": 3}, "spoke": {"pixels": 3, "background": 0}})
