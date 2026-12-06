import unittest

import numpy as np

from mask_trim import trim_decisions


class MaskTrimTest(unittest.TestCase):
    def test_adds_only_separated_mask_votes_and_reports_conflicts(self):
        separated = 1 | (1 << 2)
        adjacent = 1 | (1 << 1)
        rgb = np.array([1, 1, 0, 0, separated], dtype=np.uint16)
        depth = np.array([1 << 2, 0, 0, 1 << 2, 0], dtype=np.uint16)
        mask = np.array([separated, separated, separated, adjacent, 0], dtype=np.uint16)
        pcl = np.array([0, 0, separated, 0, separated], dtype=np.uint16)

        decisions = trim_decisions(rgb, depth, mask, pcl)

        np.testing.assert_array_equal(decisions["baseline"], [True, False, False, False, True])
        np.testing.assert_array_equal(decisions["mask"], [True, True, True, False, True])
        np.testing.assert_array_equal(decisions["mask_no_conflict"], [True, True, False, False, True])


if __name__ == "__main__":
    unittest.main()
