import unittest

import numpy as np

from score_mesh import paired_errors, raster_depth, select_probes


class MeshRasterTest(unittest.TestCase):
    def test_raster_identifies_the_frontmost_triangle_not_the_first_input_triangle(self):
        points = np.array([[0, 0, 3], [12, 0, 3], [0, 12, 3],
                           [0, 0, 2], [8, 0, 2], [0, 8, 2]], dtype=float)
        faces = np.array([[0, 1, 2], [3, 4, 5]])
        depth, ids = raster_depth(points, faces, np.eye(3), (5, 5), return_faces=True)
        self.assertEqual(depth[1, 1], 2)
        self.assertEqual(ids[1, 1], 1)
        self.assertEqual(ids[4, 4], -1)

    def test_frontmost_surface_uses_perspective_correct_camera_depth(self):
        # The principal point is zero in this test, so the integer pixel
        # centers are at the coordinates below.
        points = np.array([
            [0, 0, 1], [8, 0, 2], [0, 8, 2],
            [0, 0, 3], [12, 0, 3], [0, 12, 3],
        ], dtype=float)
        faces = np.array([[0, 1, 2], [3, 4, 5]])
        depth = raster_depth(points, faces, np.eye(3), (5, 5))

        self.assertAlmostEqual(depth[1, 1], 4 / 3)
        self.assertEqual(depth[2, 2], 2)
        self.assertTrue(np.isinf(depth[3, 3]))
        np.testing.assert_array_equal(
            depth, raster_depth(points, faces[::-1, ::-1], np.eye(3), (5, 5))
        )

    def test_tracks_do_not_leak_and_missing_intersections_do_not_improve_the_score(self):
        tracks = {
            "a": {"target": "c", "probes": [{"start": [0, 1], "reference_depth": 2}]},
            "b": {"target": "a", "probes": [{"start": [2, 3], "reference_depth": 4}]},
        }
        self.assertEqual(
            select_probes(tracks, {"a", "b"}),
            {"b": tracks["b"]["probes"]},
        )
        results = paired_errors({"poisson": [1.5, 9, 0], "tsdf": [1, np.inf, -1]})
        self.assertEqual(results["poisson"], {"matched": 3, "median": .75, "p90": 1.35})
        self.assertEqual(results["tsdf"], {"matched": 2, "median": 1, "p90": 1})
