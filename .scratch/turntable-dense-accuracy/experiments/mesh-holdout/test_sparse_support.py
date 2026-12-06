import unittest

import numpy as np

from sparse_support import holdout_indices, region_support


class SparseSupportTest(unittest.TestCase):
    def test_a_nearby_track_only_supports_the_surface_if_its_depth_matches(self):
        surface = np.full((5, 9), np.inf)
        surface[1, 1] = surface[1, 4] = surface[1, 7] = 3.
        mask = np.isfinite(surface)
        xy = np.array([[1., 1.], [1.5, 1.], [4., 1.], [7., 3.]])
        depths = np.array([3.5, 3.01, 2.95, 3.])

        result = region_support(mask, surface, xy, depths, 1.5, .02)

        self.assertEqual(result, {"pixels": 3, "near_projection": 2, "depth_matched": 1,
                                  "supporting_tracks": 1})

    def test_held_out_views_must_be_excluded_from_the_training_partition(self):
        names = ["one", "two", "three"]
        split = {"training": ["three", "one"], "held_out": ["two"]}
        self.assertEqual(holdout_indices(names, split), {1})
        split["training"].append("two")
        with self.assertRaisesRegex(ValueError, "partition"):
            holdout_indices(names, split)
