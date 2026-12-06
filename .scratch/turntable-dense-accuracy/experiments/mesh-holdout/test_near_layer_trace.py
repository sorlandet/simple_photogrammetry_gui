import unittest

import numpy as np

from near_layer_trace import source_face_id


class NearLayerTraceTest(unittest.TestCase):
    def test_matches_the_same_triangle_after_reindexing_not_a_nearby_layer(self):
        pts = np.array([(0, 0, 1), (1, 0, 1), (0, 1, 1),
                        (0, 0, 1.01), (1, 0, 1.01), (0, 1, 1.01)], dtype=np.float32)
        faces = np.array([[0, 1, 2], [3, 4, 5]])

        self.assertEqual(source_face_id(pts, faces, pts[[5, 3, 4]]), 1)
        with self.assertRaises(ValueError):
            source_face_id(pts, faces, pts[[0, 1, 5]])


if __name__ == '__main__':
    unittest.main()
