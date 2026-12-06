import unittest

import numpy as np

from depth_gap_trim import depth_gap_votes, gap_adjusted_limits


class DepthGapTrimTest(unittest.TestCase):
    def test_replaces_the_existing_two_percent_gap_without_reopening_guarded_pixels(self):
        baseline = np.array([0., 10.4 / 1.02, 20.8 / 1.02], dtype=np.float64)
        np.testing.assert_allclose(gap_adjusted_limits(baseline, .04), [0., 10., 20.])
        np.testing.assert_array_equal(gap_adjusted_limits(baseline, .02), baseline)

    def test_tighter_gaps_withdraw_only_shallow_votes_from_each_sector(self):
        xyz = np.array([[2., 2., 1.], [4., 2., 1.], [2., 4., 1.],
                        [3.6, 1.8, .9], [5.4, 1.8, .9], [3.6, 3.6, .9]])
        faces = np.array([[0, 1, 2], [3, 4, 5]])
        limit = np.full((9, 9), 1.035 / 1.02)
        views = [(0, np.eye(3, 4), limit), (90, np.eye(3, 4), limit)]

        votes = depth_gap_votes(xyz, faces, views)

        np.testing.assert_array_equal(votes, [[9, 9], [9, 9], [0, 9]])


if __name__ == "__main__":
    unittest.main()
