import unittest

import numpy as np

from layer_rgb_holdout import changed_spoke_regions, compare_first_hits, paired_raw_advantage, summarize


class LayerRgbHoldoutTest(unittest.TestCase):
    def test_depth_pair_keeps_missing_and_equivalent_layers_out_of_the_rank(self):
        self.assertEqual(compare_first_hits(None, None), ('neither_hit', None))
        self.assertEqual(compare_first_hits(3., None), ('baseline_only', None))
        self.assertEqual(compare_first_hits(None, 3.), ('protected_only', None))
        self.assertEqual(compare_first_hits(3., 3.019), ('within_tolerance', None))
        self.assertEqual(compare_first_hits(3., 2.8), ('distinct_layers', 'protected'))
        self.assertEqual(compare_first_hits(3., 3.2), ('distinct_layers', 'baseline'))

    def test_common_raw_views_weight_sectors_not_camera_count(self):
        def sample(x, error, label, visibility='exposed'):
            return {'xy': [x, 0], 'raw': {'signed_error': error}, 'bria_foreground': True,
                    'mesh_visibility': {label: visibility}}

        rows = [{'sector': sector, 'layers': {'far': sample(0, far, 'far'),
                 'near': sample(x, near, 'near', visibility)}} for sector, far, near, x, visibility in (
            (0, .125, .375, 1, 'exposed'), (0, .125, .375, 1, 'exposed'),
            (1, -.25, .125, 1, 'exposed'), (2, .0625, .125, 1, 'exposed'),
            (3, .125, None, 1, 'exposed'), (3, .125, .625, 0, 'exposed'),
            (3, .125, .625, 1, 'occluded'),
        )]
        report = paired_raw_advantage(rows)
        self.assertEqual(report['views'], 4)
        self.assertEqual(report['sector_balanced_median'], .0625)
        self.assertEqual(report['by_sector']['1']['median'], -.125)

    def test_rank_reports_missing_pairs_and_does_not_count_small_rgb_differences_as_wins(self):
        def row(status, rgb=None, fraction=None, advantage=None):
            return {'depth_status': status, 'near_minus_far_rgb_error_px': rgb,
                    'near_behind_sector_fraction': fraction, 'paired_raw_advantage': {'sector_balanced_median': advantage}}

        result = summarize([
            row('within_tolerance'), row('baseline_only'), row('distinct_layers', 2., .8, .1),
            row('distinct_layers', -2., .1, -.1), row('distinct_layers', .5, .55, .08),
            row('distinct_layers', 3.), row('distinct_layers', None, .9, .1),
        ])
        self.assertEqual(result['depth_status'], {'within_tolerance': 1, 'baseline_only': 1, 'distinct_layers': 5})
        self.assertEqual(result['near_signal_vs_rgb']['paired'], 3)
        self.assertEqual(result['near_signal_vs_rgb']['spearman_rho'], 1.)
        self.assertEqual(result['paired_raw_preference']['agreement'], 2)
        self.assertEqual(result['paired_raw_preference']['rgb_tie'], 1)
        self.assertEqual(result['paired_raw_preference']['no_common_raw'], 1)
        self.assertEqual(result['paired_raw_preference']['no_rgb_transfer'], 1)

    def test_inventory_does_not_count_single_hits_or_outside_annotation_as_changed_layers(self):
        mask = np.array([[1, 1, 1, 0], [0, 1, 1, 1], [0, 0, 0, 1]], dtype=bool)
        baseline = np.full(mask.shape, 3.)
        baseline[0, 1] = np.inf
        protected = np.array([[2.9, 2.9, 2.99, 2.9], [3., 2.9, 3., 3.], [3., 3., 3., 3.1]])
        report = changed_spoke_regions(mask, baseline, protected)
        self.assertEqual(report['paired_pixels'], 6)
        self.assertEqual(report['protected_nearer_pixels'], 2)
        self.assertEqual(report['baseline_nearer_pixels'], 1)
        self.assertEqual(report['region_sizes_pixels'], [2, 1])


if __name__ == '__main__':
    unittest.main()
