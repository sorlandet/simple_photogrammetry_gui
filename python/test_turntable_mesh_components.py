from pathlib import Path
import tempfile
import unittest

import numpy as np

from turntable_mesh_components import components_with_areas, filter_components
from turntable_mesh_free_space import _read_triangle_ply


class TurntableMeshComponentsTest(unittest.TestCase):
    def test_collapsed_edges_do_not_join_faces_at_a_single_vertex(self):
        vertices = np.asarray([(0, 0, 0), (1, 0, 0), (0, 1, 0)])
        labels, areas = components_with_areas(vertices, np.asarray([(0, 0, 1), (0, 0, 2)]))

        self.assertNotEqual(labels[0], labels[1])
        np.testing.assert_array_equal(areas, [0, 0])

    def test_small_fragment_touching_only_at_vertex_is_removed_by_area(self):
        points = np.array([
            (0, 0, 0, 10), (1, 0, 0, 11), (1, 1, 0, 12), (0, 1, 0, 13),
            (-.1, 0, 0, 14), (0, -.1, 0, 15),
            (3, 0, 0, 16), (4, 0, 0, 17), (3, 1, 0, 18),
        ], dtype=[('x', '<f4'), ('y', '<f4'), ('z', '<f4'), ('red', 'u1')])
        records = np.array([
            (3, 0, 1, 2), (3, 2, 3, 0), (3, 0, 4, 5), (3, 6, 7, 8),
        ], dtype='<i4')
        header = (b'ply\nformat binary_little_endian 1.0\nelement vertex 9\n'
                  b'property float x\nproperty float y\nproperty float z\nproperty uchar red\n'
                  b'element face 4\nproperty list int int vertex_indices\nend_header\n')
        original = header + points.tobytes() + records.tobytes()
        with tempfile.TemporaryDirectory() as directory:
            source, output = (Path(directory) / filename for filename in ('original.ply', 'cleaned.ply'))
            source.write_bytes(original)

            report = filter_components(source, output, min_area=.1)

            self.assertEqual(report['components'], 3)
            self.assertEqual(report['remaining_components'], 2)
            self.assertEqual(report['remaining_faces'], 3)
            _, stored, faces = _read_triangle_ply(output)
            np.testing.assert_array_equal(stored, points[[0, 1, 2, 3, 6, 7, 8]])
            np.testing.assert_array_equal(faces, [(0, 1, 2), (2, 3, 0), (4, 5, 6)])
            self.assertEqual(source.read_bytes(), original)


if __name__ == '__main__':
    unittest.main()
