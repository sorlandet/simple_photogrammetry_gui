import unittest

import numpy as np

from tsdf_ray_trace import cell_states, front_sample, ray_cells


class TsdfRayTraceTest(unittest.TestCase):
    def test_ray_cells_keep_exact_entry_depths_on_a_diagonal(self):
        cells, lo, hi = ray_cells(np.array([-1., -.5, .25]), np.array([1., .5, 0.]),
                                  np.zeros(3), (4, 3, 2), 1.)
        np.testing.assert_array_equal(cells, [[0, 0, 0], [1, 0, 0], [2, 1, 0]])
        np.testing.assert_allclose(lo, [1., 2., 3.])
        np.testing.assert_allclose(hi, [2., 3., 4.])

    def test_unobserved_corners_do_not_supply_a_zero_crossing(self):
        values = np.array([[-1., 1.] * 4] * 3 + [[1.] * 8])
        active = np.ones((4, 8), bool)
        votes = np.ones((4, 8), dtype=int)
        active[0, 0] = False
        votes[1, 0] = 0
        self.assertEqual(cell_states(active, votes, values).tolist(),
                         ['outside_active', 'unknown_corners', 'observed_crossing', 'observed_no_crossing'])

    def test_front_sample_keeps_the_source_point_and_the_off_ray_distance(self):
        pixels = np.array([[.1, 0.], [1.2, 0.], [1.6, 0.]])
        z = np.array([3., 2.9, 2.3])
        row = front_sample(pixels, z, np.zeros(2), 1.5)
        self.assertEqual(row['front_index'], 1)
        self.assertEqual(row['nearest_index'], 0)
        self.assertAlmostEqual(row['front_offset_px'], 1.2)
        self.assertEqual(row['within_radius'], 2)


if __name__ == '__main__':
    unittest.main()
