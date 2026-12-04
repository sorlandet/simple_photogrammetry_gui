import unittest

import numpy as np

from pose_depth import compare_samples, resize_intrinsic, sample_depth, transfer_depth_scale


class CameraGridTest(unittest.TestCase):
    def test_scale_fit_in_one_sector_uses_no_probes_from_the_evaluated_sector(self):
        first = (np.array([4., 6.]), np.array([4., 6.]), np.array([2., 3.]))
        second = (np.array([10., 12.]), np.array([10., 12.]), np.array([10., 12.]))
        calibrated = transfer_depth_scale({('a', 'b'): first, ('c', 'd'): second})
        self.assertEqual(calibrated['c']['factor'], 2.)
        self.assertAlmostEqual(calibrated['c']['da3']['median'], 11.)
        self.assertEqual(calibrated['a']['factor'], 1.)

    def test_error_uses_common_probes_and_preserves_each_methods_coverage(self):
        report = compare_samples(np.array([2., 3., 4.5]),
                                 np.array([2.1, np.nan, 4.]),
                                 np.array([2.3, 3.1, np.nan]))
        self.assertEqual(report['shared'], 1)
        self.assertEqual(report['openmvs']['valid'], 2)
        self.assertEqual(report['da3']['valid'], 2)
        self.assertAlmostEqual(report['openmvs']['p90'], .1)
        self.assertAlmostEqual(report['da3']['p90'], .3)

    def test_resizing_remaps_the_same_pixel_ray_with_opencv_pixel_centers(self):
        original = np.array([[200., 0., 6.], [0., 160., 5.], [0., 0., 1.]])
        resized = resize_intrinsic(original, (16, 12), (8, 6))
        np.testing.assert_allclose(resized, [[100., 0., 2.75], [0., 80., 2.25], [0., 0., 1.]])

        depth = np.zeros((6, 8), dtype=np.float32)
        depth[2, 3] = 4.5
        sampled = sample_depth(depth, resized, original, [[6.5, 4.5], [0., 0.], [500., 500.]])
        np.testing.assert_allclose(sampled, [4.5, np.nan, np.nan], equal_nan=True)
