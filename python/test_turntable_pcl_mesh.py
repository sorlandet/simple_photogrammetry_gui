import os
from pathlib import Path
import unittest

import numpy as np

from turntable_pcl_mesh import pcl_triangles, supported_triangles


class TurntablePclMeshTest(unittest.TestCase):
    @unittest.skipUnless(os.environ.get('SPG_PCL_TRIANGLES'), 'set SPG_PCL_TRIANGLES to the built helper')
    def test_native_mesher_leaves_missing_depth_and_steps_open(self):
        y, x = np.indices((5, 9))
        z = np.where(x < 5, 4., 8.)
        points = np.stack((x * z / 200, y * z / 200, z), axis=-1)
        points[2, 2] = np.nan

        faces = pcl_triangles(points, Path(os.environ['SPG_PCL_TRIANGLES']))
        samples = z.ravel()[faces]

        self.assertTrue(np.any(samples[:, 0] == 4))
        self.assertTrue(np.any(samples[:, 0] == 8))
        self.assertTrue(np.all(np.ptp(samples, axis=1) == 0))
        self.assertFalse(np.any(faces == 2 * z.shape[1] + 2))

    def test_triangle_needs_agreement_in_one_separated_view(self):
        vertices = np.array([[4, 4, 2], [6, 4, 2], [4, 6, 2]], dtype=np.float32)
        triangle = np.array([[0, 1, 2]], dtype=np.int32)
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        depth = np.full((7, 7), 2, dtype=np.float32)
        occluded = depth.copy()
        occluded[2, 3] = 1.8
        background = depth.copy()
        background[3, 2] = 2.2

        invalid = [(5, projection, depth), (80, projection, depth),
                   (40, projection, occluded), (45, projection, background)]
        np.testing.assert_array_equal(supported_triangles(vertices, triangle, 0, invalid), [False])
        np.testing.assert_array_equal(
            supported_triangles(vertices, triangle, 0, [*invalid, (310, projection, depth)]), [True])

    def test_empty_local_mesh_stays_empty_when_other_view_has_depth(self):
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        views = [(40, projection, np.ones((5, 5), dtype=np.float32))]
        supported = supported_triangles(np.empty((0, 3), dtype=np.float32),
                                        np.empty((0, 3), dtype=np.int32), 0, views)
        np.testing.assert_array_equal(supported, np.empty(0, dtype=bool))


if __name__ == '__main__':
    unittest.main()
