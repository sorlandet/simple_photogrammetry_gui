import unittest

import numpy as np

from layer_support import RayMesh, depth_evidence, layer_summary, signed_sector_summary, visibility


class LayerSupportTest(unittest.TestCase):
    def test_mesh_visibility_finds_an_occluding_surface_not_the_proposed_layer(self):
        points = np.array([[0., 0., 3.], [3., 0., 3.], [0., 3., 3.],
                           [0., 0., 2.], [2., 0., 2.], [0., 2., 2.]])
        mesh = RayMesh(points, np.array([[0, 1, 2], [3, 4, 5]]))
        center = np.zeros(3)
        self.assertAlmostEqual(mesh.first_depth(center, np.array([.25, .25, 1.]), 3.02), 2.)
        self.assertIsNone(mesh.first_depth(center, np.array([.25, .25, 1.]), 1.98))
        self.assertIsNone(mesh.first_depth(center, np.array([2., 2., 1.]), 4.))

    def test_closer_observation_is_not_counted_as_support_or_missing_data(self):
        self.assertEqual(depth_evidence(2.0, 3.0)['state'], 'closer_surface')
        self.assertEqual(depth_evidence(3.01, 3.0)['state'], 'agrees')
        self.assertEqual(depth_evidence(3.1, 3.0)['state'], 'behind_hypothesis')
        self.assertEqual(depth_evidence(0., 3.0), {'state': 'unknown', 'signed_error': None})

    def test_a_surface_beyond_the_layer_tolerance_does_not_make_it_visible(self):
        self.assertEqual(visibility(1.9, 2.), 'occluded')
        self.assertEqual(visibility(2.01, 2.), 'exposed')
        self.assertEqual(visibility(2.03, 2.), 'no_mesh_hit')

    def test_pairs_require_two_distinct_foreground_pixels_visible_in_their_own_meshes(self):
        def sample(x, label, measured, pcl, visible='exposed', foreground=True):
            return {'xy': [x, 0], 'mesh_visibility': {label: visible}, 'bria_foreground': foreground,
                    'raw': depth_evidence(measured, 3.), 'pcl': depth_evidence(pcl, 3.)}

        far = sample(0, 'far', 3.01, 3.03)
        rows = [{'sector': 2, 'layers': {'far': far, 'near': near}} for near in (
            sample(1, 'near', 3.1, None),
            sample(0, 'near', 3., 3.),
            sample(1, 'near', 3., 3., visible='occluded'),
            sample(1, 'near', 3., 3., foreground=False),
            sample(1, 'near', 3.05, 3.),
        )]
        summary = layer_summary(rows)
        self.assertEqual(summary['paired_visible_distinct_pixels'],
                         {'same_sample_pixel': 1, 'raw_pairs': 2, 'pcl_pairs': 1})
        self.assertEqual(summary['paired_by_sector']['2'],
                         {'raw': {'far_lower_absolute_error': 2}, 'pcl': {'near_lower_absolute_error': 1}})

    def test_signed_sector_summary_uses_one_median_per_measured_sector(self):
        def vote(sector, error, visible='exposed', foreground=True):
            evidence = depth_evidence(2. + error if error is not None else None, 2.)
            return {'sector': sector, 'layers': {'near': {'raw': evidence,
                    'mesh_visibility': {'near': visible}, 'bria_foreground': foreground}}}

        result = signed_sector_summary([
            vote(0, .125), vote(0, .125), vote(0, -.0625), vote(0, None),
            vote(1, -.0625), vote(1, .5, visible='occluded'),
            vote(2, .015625), vote(2, .5, foreground=False), vote(3, None),
        ])
        self.assertEqual(result['eligible_views'], 7)
        self.assertEqual(result['unknown_views'], 2)
        self.assertEqual(result['behind_views'], 2)
        self.assertEqual(result['behind_fraction'], .4)
        self.assertEqual(result['measured_sectors'], 3)
        self.assertEqual(result['behind_sectors'], 1)
        self.assertEqual(result['sector_balanced_median_signed_error'], .015625)
        self.assertEqual(result['sector_balanced_median_absolute_error'], .0625)
        self.assertIsNone(result['by_sector']['3']['median_signed_error'])


if __name__ == '__main__':
    unittest.main()
