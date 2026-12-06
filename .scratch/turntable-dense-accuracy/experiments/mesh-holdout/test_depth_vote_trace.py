import unittest

import numpy as np

from depth_vote_trace import depth_vote_samples


class DepthVoteTraceTest(unittest.TestCase):
    def test_reports_measured_depth_separately_from_the_admitted_clear_space_limit(self):
        projection = np.eye(3, 4)
        triangle = np.array([[[2., 2., 1.], [4., 2., 1.], [2., 4., 1.]]])
        depth = np.full((8, 8), 1.07)
        limit = np.full((8, 8), 1.04)
        limit[2, 2] = 0.0
        values = depth_vote_samples(triangle, projection, depth, limit)

        self.assertAlmostEqual(values[0]["min_measured_gap_fraction"], .07)
        self.assertEqual(values[0]["passing_samples"], 6)
        self.assertFalse(values[0]["vote"])


if __name__ == "__main__":
    unittest.main()
