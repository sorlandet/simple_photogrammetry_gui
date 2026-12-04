import unittest

import numpy as np

from turntable_spoke_symmetry import fivefold_predictions


def points_at_spoke(index, samples):
    angle = np.deg2rad(index * 72.)
    c, s = np.cos(angle), np.sin(angle)
    return [(c * x - s * y, s * x + c * y, z) for x, y, z in samples]


class SpokeSymmetryTest(unittest.TestCase):
    def test_predicts_a_missing_spoke_cell_with_three_agreeing_donors(self):
        points = np.array([
            point
            for index, height in enumerate([.22, .092, .104, .101, .20])
            for point in points_at_spoke(index, [(.455, .025, height)])
        ])
        folds = fivefold_predictions(points, 0., .01, .025)
        self.assertEqual(len(folds), 5)
        target = folds[0]
        np.testing.assert_allclose(target.predicted, [[.455, .025, .101]])
        self.assertEqual(len(target.additions), 0)

        missing = fivefold_predictions(points[1:], 0., .01, .025)[0]
        np.testing.assert_allclose(missing.additions, [[.455, .025, .101]])

    def test_dense_single_spoke_and_ambiguous_depth_do_not_create_votes(self):
        points = []
        for donor in (1, 2):
            points += points_at_spoke(donor, [(.455, .075, .10)] * 100)
        points += points_at_spoke(3, [(.455, .075, .06), (.455, .075, .14)])
        points += points_at_spoke(4, [(.455, .075, .20)])
        target = fivefold_predictions(np.array(points), 0., .01, .025)[0]
        self.assertEqual(len(target.predicted), 0)

    def test_front_layer_requires_more_than_one_high_point_per_spoke(self):
        points = np.array([
            point for donor, upper in [(1, [.10, .107]), (2, [.105, .11]),
                                       (3, [.11, .112]), (4, [.20])]
            for point in points_at_spoke(donor, [(.455, .025, z) for z in [.05, .055, *upper]])
        ])
        baseline = fivefold_predictions(points, 0., .01, .025)[0]
        self.assertEqual(len(baseline.additions), 0)
        front = fivefold_predictions(points, 0., .01, .025, front_layer=True)[0]
        np.testing.assert_allclose(front.additions, [[.455, .025, .1075]])
