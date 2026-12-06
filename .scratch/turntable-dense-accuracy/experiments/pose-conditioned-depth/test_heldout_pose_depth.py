import unittest

import numpy as np

from heldout_pose_depth import depth_change, foreground_points, frozen_lattice_coverage, mesh_availability, paired_support, select_training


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

    def test_depth_change_compares_only_common_foreground_values(self):
        report = depth_change(np.array([2., 0., 4., 2.]), np.array([3., 5., 0., 8.]), np.array([1, 1, 1, 0], bool))
        self.assertEqual(report, {'common_pixels': 1, 'gained_pixels': 1, 'lost_pixels': 1,
                                  'median_ratio': 1.5, 'median_signed_delta': 1., 'absolute_delta_p90': 1.})

    def test_frozen_lattice_coverage_distinguishes_grid_bounds_from_active_cells(self):
        seeds = np.array([[0., 0., 0.], [0., 50., 50.]])
        points = np.array([[1.5, 1.5, 1.5], [0., 30., 0.], [20., 20., 20.]])
        self.assertEqual(frozen_lattice_coverage(seeds, points, voxel=1., band=1.),
                         {'points': 3, 'within_grid': 2, 'within_active_lattice': 1})

    def test_missing_mesh_is_not_counted_as_an_open_window_or_paired_probe(self):
        score = {'paired_probes': 25, 'variants': {'openmvs': {'coverage': {'opening': 2}, 'depth': {'matched': 25, 'p90': .05}}}}
        report = mesh_availability(score, {'openmvs': {'faces': 12}, 'da3': {'status': 'no_depth_in_wheel_volume'}})
        self.assertEqual(report['paired_probes'], 0)
        self.assertEqual(report['variants']['openmvs']['depth']['matched'], 25)
        self.assertIsNone(report['variants']['da3']['coverage'])
        self.assertEqual(report['variants']['da3']['status'], 'no_depth_in_wheel_volume')


if __name__ == '__main__':
    unittest.main()
