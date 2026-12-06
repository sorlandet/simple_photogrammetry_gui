import unittest

import numpy as np

from da3_view_context import alignment_record, group_indices, spread_groups


class Da3ViewContextTest(unittest.TestCase):
    def test_batch_order_stays_frozen_and_neighbors_have_to_match_openmvs(self):
        names = [f'frame_{i:04d}.png' for i in (1, 2, 3, 4, 5, 6)]
        split = {'training': names, 'held_out': ['frame_0007.png'],
                 'training_triplets': [names[:3][::-1], names[3:]]}
        neighbors = {name: [int(other[6:10]) for other in group if other != name]
                     for group in split['training_triplets'] for name in group}
        self.assertEqual(group_indices(names, split, neighbors), [[0, 1, 2], [3, 4, 5]])
        neighbors[names[0]] = [2, 7]
        with self.assertRaisesRegex(ValueError, 'neighbors'):
            group_indices(names, split, neighbors)

    def test_wide_triplets_keep_the_same_views_and_batch_size(self):
        groups = [[3*i+j for j in range(3)] for i in range(6)]
        self.assertEqual(spread_groups(groups), [[0, 6, 12], [3, 9, 15], [1, 7, 13], [4, 10, 16],
                                                 [2, 8, 14], [5, 11, 17]])

    def test_scale_diagnostic_reports_input_units_without_modifying_depth(self):
        ext = np.repeat(np.eye(4)[None], 3, axis=0)
        ext[:, 0, 3] = [0., -1., -2.]
        aligned = np.array(ext)
        aligned[:, 0, 3] *= 2.
        estimated = aligned[:, :3].copy()
        estimated[1, 0, 3] -= .2
        a = alignment_record(estimated, ext, 2., aligned)
        self.assertEqual(a['depth_divisor'], 2.)
        self.assertAlmostEqual(a['input_camera_span'], 2.)
        self.assertAlmostEqual(a['center_error_input_units'][1], .1)
        self.assertAlmostEqual(a['max_error_fraction_of_span'], .05)
        np.testing.assert_allclose(a['native_to_input_chord_ratio'], [2.2, 2., 1.8])
        self.assertEqual(a['input_sigma2_over_sigma1'], 0.)


if __name__ == '__main__':
    unittest.main()
