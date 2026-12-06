import unittest

import numpy as np

from layer_rgb_support import chart_parallax, chart_points, depth_patch, paired_patch_scores, sector_summary


class LayerRgbSupportTest(unittest.TestCase):
    def test_competing_depths_use_identical_source_pixels_and_one_shared_orientation(self):
        camera = (np.eye(3), np.zeros(3), np.diag([100., 100., 1.]))
        patches = chart_points([20., 15.], [3.2, 3.], camera, [0., 0., 1.])
        self.assertEqual(patches.shape, (2, 81, 3))
        np.testing.assert_allclose(patches[0, 40], [.64, .48, 3.2])
        np.testing.assert_allclose(patches[1, 40], [.6, .45, 3.])
        np.testing.assert_allclose(patches[0] / 3.2, patches[1] / 3.)

    def test_one_sided_scores_share_the_barrier_under_both_hypotheses(self):
        reference = (np.arange(81) % 9 * 20.).reshape(9, 9)
        unchanged_side = np.indices((9, 9))[1] < 5
        source = np.stack([reference, reference])
        target = np.stack([np.where(unchanged_side, 200. - reference, reference),
                           np.where(unchanged_side, reference, 200. - reference)])
        valid = np.ones((2, 9, 9), bool)
        edge = np.zeros_like(valid)
        edge[0, :, 5] = True
        result = paired_patch_scores(source, target, valid, valid, edge, np.zeros_like(edge))
        self.assertEqual(result['one_side']['pixels'], 45)
        self.assertEqual(result['full']['pixels'], 81)
        np.testing.assert_allclose(result['one_side']['ncc'], [-1, 1])
        target[0] = 100.
        self.assertEqual(paired_patch_scores(source, target, valid, valid, edge, edge)['status'], 'flat_patch')

    def test_sector_summary_does_not_count_many_pairs_as_many_sector_votes(self):
        rows = [{'sectors': [0, 1], 'advantage': .6}] * 10 + [
            {'sectors': [0, 2], 'advantage': -.4}, {'sectors': [2, 3], 'advantage': -.2},
            {'sectors': [3, 4], 'advantage': None},
        ]
        report = sector_summary(rows)
        self.assertEqual(report['scored_pairs'], 12)
        self.assertEqual(report['sector_pairs'], 3)
        self.assertEqual(report['balanced_median'], -.2)

    def test_parallax_controls_the_difference_using_one_source_pixel(self):
        k = np.diag([100., 100., 1.])
        source = (np.eye(3), np.zeros(3), k)
        target = (np.eye(3), np.array([-1., 0., 0.]), k)
        depths = np.array([[0., 0., 4.], [0., 0., 3.]])
        self.assertAlmostEqual(chart_parallax(depths, [0., 0., 1.], source, target), 100. / 12.)
        self.assertEqual(chart_parallax(depths[[0, 0]], [0., 0., 1.], source, target), 0.)

    def test_depth_jump_does_not_count_unknown_samples_as_a_surface(self):
        depth = np.array([[np.nan, 3., 0.], [2.75, 3., 0.], [0., 3., np.inf]])
        result = depth_patch(depth, {'status': 'exposed', 'xy': [1, 1], 'z': 2.9})
        self.assertEqual(result['valid_3x3'], 4)
        self.assertEqual(result['max_neighbor_jump'], .25)
        self.assertAlmostEqual(result['center_error'], .1)


if __name__ == '__main__':
    unittest.main()
