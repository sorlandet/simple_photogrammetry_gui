from importlib.util import find_spec
import unittest

import numpy as np

from turntable_tsdf import extract_observed_surface, fuse_depth_band, recoverable_crossing_cells


class TurntableTsdfTest(unittest.TestCase):
    def test_correlated_views_share_sector_weight_and_far_depth_is_unknown(self):
        points = np.array([[0, 0, 2], [0, 0, 2.5]], dtype=np.float32)
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        near = np.full((3, 3), 2.06, dtype=np.float32)
        far = np.full((3, 3), 1.94, dtype=np.float32)
        views = [(0, projection, near), (5, projection, near), (90, projection, far)]

        field, known = fuse_depth_band(points, views, .1)

        np.testing.assert_array_equal(known, [True, False])
        self.assertAlmostEqual(float(field[0]), 0, places=6)
        _, adjacent = fuse_depth_band(points, [(0, projection, near), (35, projection, far)], .1)
        self.assertFalse(np.any(adjacent))

    def test_confirmed_crossings_recover_cell_with_single_sector_away_from_surface(self):
        field = np.full((2, 2, 2), -1, dtype=np.float32)
        field[1, 1, 1] = 1
        sectors = np.full(field.shape, 9, dtype=np.uint16)
        sectors[0, 0, 0] = 1
        positive = np.zeros_like(sectors)
        positive[1, 1, 1] = 9

        recovered = recoverable_crossing_cells(field, sectors, positive)

        self.assertEqual(recovered.sum(), 1)
        self.assertTrue(recovered[1, 1, 1])
        sectors[0, 0, 0] = 0
        self.assertFalse(recoverable_crossing_cells(field, sectors, positive).any())

    def test_aggregate_sign_change_without_shared_sector_crossing_is_rejected(self):
        field = np.full((2, 2, 2), -1, dtype=np.float32)
        field[1, 1, 1] = 1
        sectors = np.full(field.shape, 9, dtype=np.uint16)
        sectors[0, 0, 0] = 1
        positive = np.ones_like(sectors)

        self.assertFalse(recoverable_crossing_cells(field, sectors, positive).any())

    def test_sectors_can_confirm_different_edges_of_one_surface(self):
        field = np.ones((2, 2, 2), dtype=np.float32)
        field[:, :, 0] = -1
        sectors = np.full(field.shape, 9, dtype=np.uint16)
        sectors[0, 0, 0] = 1
        positive = np.where(field > 0, sectors, 0).astype(np.uint16)

        self.assertFalse(recoverable_crossing_cells(field, sectors, positive).any())
        self.assertTrue(recoverable_crossing_cells(field, sectors, positive, cell_consensus=True)[1, 1, 1])

        field[:, 1] *= -1
        positive = np.where(field > 0, sectors, 0).astype(np.uint16)
        self.assertFalse(recoverable_crossing_cells(field, sectors, positive, cell_consensus=True).any())

    @unittest.skipUnless(find_spec('skimage'), 'scikit-image is required for the experimental surface test')
    def test_unknown_gap_stays_open_between_observed_sections_of_plane(self):
        shape = (8, 4, 4)
        field = np.broadcast_to(np.arange(shape[-1], dtype=np.float32) - 1.5, shape).copy()
        observed = np.ones(shape, dtype=bool)
        observed[3:5] = False
        field[~observed] = 0

        vertices, faces = extract_observed_surface(field, observed, np.zeros(3), 1)

        self.assertGreater(len(faces), 0)
        self.assertTrue(np.any(vertices[:, 0] <= 2))
        self.assertTrue(np.any(vertices[:, 0] >= 5))
        self.assertTrue(np.all((vertices[:, 0] <= 2) | (vertices[:, 0] >= 5)))
        self.assertTrue(np.all(np.ptp(vertices[faces][:, :, 0], axis=1) <= 1))
        np.testing.assert_allclose(vertices[:, 2], 1.5)


if __name__ == '__main__':
    unittest.main()
