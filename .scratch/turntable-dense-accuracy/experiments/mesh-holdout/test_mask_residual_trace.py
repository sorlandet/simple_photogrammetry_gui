import unittest

import numpy as np

from mask_residual_trace import missing_stage, retained_neighbor_depths


class MaskResidualTraceTest(unittest.TestCase):
    def test_attributes_only_new_missing_metal_to_the_stage_that_removes_the_last_hit(self):
        baseline = np.array([[2., 2., 2., np.inf, 2.]])
        trimmed = np.array([[np.inf, 3., 3., np.inf, np.inf]])
        cleaned = np.array([[np.inf, np.inf, 3., np.inf, np.inf]])
        metal = np.array([[True, True, True, True, False]])

        stages = missing_stage(baseline, trimmed, cleaned, metal)

        np.testing.assert_array_equal(stages["trim"], [[True, False, False, False, False]])
        np.testing.assert_array_equal(stages["components"], [[False, True, False, False, False]])

    def test_local_reference_does_not_borrow_depth_from_across_the_annotation(self):
        depth = np.array([[1., 3., 5.], [1., np.inf, 7.], [1., 9., 11.]])
        polygon = np.array([[False, True, True], [False, True, False], [False, False, False]])
        values = retained_neighbor_depths(depth, polygon, (1, 1), 2)
        np.testing.assert_array_equal(values, [3., 5.])


if __name__ == "__main__":
    unittest.main()
