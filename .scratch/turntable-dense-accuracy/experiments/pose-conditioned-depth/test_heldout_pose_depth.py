import unittest

import numpy as np

from heldout_pose_depth import foreground_points, paired_support, select_training


class HeldoutPoseDepthTest(unittest.TestCase):
    def test_training_triplets_span_the_allowed_arc_without_crossing_the_holdout(self):
        names = [f'frame_{i:04d}.png' for i in range(1, 13)]
        split = {'sector_start_degrees': 300, 'sector_width_degrees': 60,
                 'training': names[:10], 'held_out': names[10:],
                 'angles_degrees': dict(zip(names, range(0, 360, 30)))}
        self.assertEqual(select_training(split, groups=2), [names[1:4], names[6:9]])
        split['training'].append(names[-1])
        with self.assertRaisesRegex(ValueError, 'overlap'):
            select_training(split, groups=2)

    def test_backprojection_uses_camera_z_and_preserves_missing_masked_and_outside_counts(self):
        depth = np.array([[2., 0., np.nan], [2., 2., 7.]], dtype=float)
        mask = np.array([[1, 1, 1], [0, 1, 1]], dtype=bool)
        k = np.diag([2., 2., 1.])
        camera = (np.eye(3), np.array([0., 0., 2.]), k)
        box = np.array([[-2., -2., -1.], [2., 2., 1.]])
        accepted, points, s = foreground_points(depth, mask, camera, box)
        np.testing.assert_array_equal(accepted, [[2., 0., 0.], [0., 2., 0.]])
        np.testing.assert_allclose(points, [[0., 0., 0.], [1., 1., 0.]])
        self.assertEqual(s, {'native_valid': 4, 'foreground_valid': 3, 'within_volume': 2})

    def test_shared_support_keeps_each_depth_without_copying_the_other_estimator(self):
        a = np.array([[3., 3.1, np.nan], [0., 3.2, 4.]])
        b = np.array([[3.2, 0., 3.1], [2., -2., 4.1]])
        masked_a, masked_b = paired_support(a, b)
        np.testing.assert_array_equal(masked_a, [[3., 0., 0.], [0., 0., 4.]])
        np.testing.assert_array_equal(masked_b, [[3.2, 0., 0.], [0., 0., 4.1]])


if __name__ == '__main__':
    unittest.main()
