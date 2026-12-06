import unittest

import numpy as np

from comparison_transfer import reprojected_tracks, triangulate_depth_references


class ComparisonTransferTest(unittest.TestCase):
    def test_depth_references_use_the_receiving_camera_and_reject_points_behind_it(self):
        k = np.diag([80., 80., 1.])
        start = (np.eye(3), np.zeros(3), k)
        target = (np.eye(3), np.array([-1., 0., 0.]), k)
        z, residual = triangulate_depth_references(start, target, [[20, 10], [20, 10]], [[0, 10], [40, 10]])

        self.assertAlmostEqual(z[0], 4.)
        self.assertAlmostEqual(residual[0], 0.)
        self.assertTrue(np.isnan(z[1]))

    def test_references_use_two_held_out_images_and_do_not_copy_the_old_depth(self):
        k = np.diag([80., 80., 1.])
        cameras = {'a': (np.eye(3), np.zeros(3), k), 'b': (np.eye(3), np.array([-1., 0., 0.]), k)}
        probe = {'start': [20, 10], 'end': [0, 10], 'reference_depth': 99.}
        saved = {'frames': {'a': {'target': 'b', 'probes': [probe]},
                            'c': {'target': 'd', 'probes': [probe]}}}

        tracks, stats = reprojected_tracks(saved, cameras, {'a', 'b', 'c'})

        self.assertEqual(set(tracks['frames']), {'a'})
        self.assertEqual(stats['accepted'], 1)
        self.assertAlmostEqual(tracks['frames']['a']['probes'][0]['reference_depth'], 4.)
        self.assertEqual(probe['reference_depth'], 99.)
