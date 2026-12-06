import os
import tempfile
import unittest
from pathlib import Path

import numpy as np

from turntable_mesh_free_space import (
    contradicted_faces, depth_space_faces, depth_space_limit, matched_depth_space_limits,
    pcl_guard_depth_limits, trim_ply, unsupported_faces, view_depth_space_faces,
)


class TurntableMeshFreeSpaceTest(unittest.TestCase):
    def test_bria_requires_its_own_separated_pair_and_leaves_room_at_mask_edges(self):
        header = (b'ply\nformat binary_little_endian 1.0\nelement vertex 6\n'
                  b'property float x\nproperty float y\nproperty float z\n'
                  b'element face 2\nproperty list int int vertex_indices\nend_header\n')
        points = np.array([(4, 10, 1), (5, 10, 1), (4, 11, 1),
                           (12, 10, 1), (13, 10, 1), (12, 11, 1)], dtype='<f4')
        faces = np.array([[3, 0, 1, 2], [3, 3, 4, 5]], dtype='<i4')
        projection = np.eye(3, 4)
        mask = np.ones((24, 24), dtype=bool)
        mask[:, :2] = False
        views = [(0, projection, mask), (90, projection, mask)]
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / 'source.ply'
            source.write_bytes(header + points.tobytes() + faces.tobytes())
            guarded = trim_ply(source, root / 'guarded.ply', [], bria_views=views, bria_margin=4)
            no_mixing = trim_ply(source, root / 'no-mixing.ply', views[1:], bria_views=views[:1],
                                 bria_margin=4, combine_free_space=True)
        self.assertEqual(guarded['remaining_faces'], 1)
        self.assertEqual(no_mixing['remaining_faces'], 2)

    @unittest.skipUnless(os.environ.get('SPG_PCL_DEPTH_EDGES'), 'set SPG_PCL_DEPTH_EDGES to the built helper')
    def test_pcl_guard_excludes_only_depth_limits_near_the_far_side(self):
        depth = np.full((9, 13), 4, dtype=np.float32)
        depth[:, 6:] = 8
        depth[0, 0] = 0
        depth[1, 0] = np.nan
        limits = depth_space_limit(depth, np.ones_like(depth))
        filtered = pcl_guard_depth_limits(depth, limits, Path(os.environ['SPG_PCL_DEPTH_EDGES']), 1)
        self.assertGreater(limits[4, 7], 0)
        self.assertEqual(filtered[4, 7], 0)
        self.assertEqual(filtered[4, 4], limits[4, 4])
        self.assertEqual(filtered[4, 8], limits[4, 8])
        self.assertEqual(filtered[0, 0], 0)

    def test_depth_limits_require_a_locally_consistent_confident_patch(self):
        depth = np.full((9, 9), 4, dtype=np.float32)
        confidence = np.ones_like(depth)
        depth[2, 2] = 2
        confidence[2, 6] = .5
        limits = depth_space_limit(depth, confidence)
        self.assertEqual(limits[2, 3], 0)
        self.assertEqual(limits[3, 6], 0)
        self.assertEqual(limits[0, 4], 0)
        self.assertAlmostEqual(limits[6, 6], 4 / 1.02, places=6)

    def test_matched_confidence_keeps_the_patch_budget_and_an_admission_floor(self):
        depth = np.zeros((5, 9), dtype=np.float32)
        depth[1:4, 1:4] = 4
        depth[1:4, 5:8] = 5
        raw = np.full_like(depth, .4)
        raw[1:4, 1:4] = .7
        calibrated = np.full_like(depth, .2)
        calibrated[1:4, 5:8] = .9

        matched_raw, matched = matched_depth_space_limits(depth, raw, calibrated)
        self.assertEqual(np.count_nonzero(matched_raw), 1)
        self.assertEqual(np.count_nonzero(matched), 1)
        self.assertEqual(matched[2, 2], 0)
        self.assertAlmostEqual(matched[2, 6], 5 / 1.02, places=6)
        raw[1:4, 5:8] = .8
        calibrated[1:4, 1:4] = .06
        matched_raw, matched = matched_depth_space_limits(depth, raw, calibrated)
        self.assertEqual(np.count_nonzero(matched_raw), 1)
        self.assertEqual(np.count_nonzero(matched), 1)
        self.assertAlmostEqual(matched_raw[2, 6], 5 / 1.02, places=6)
        matched_raw, matched = matched_depth_space_limits(depth, raw, calibrated * .05)
        self.assertEqual(np.count_nonzero(matched_raw), 0)
        self.assertEqual(np.count_nonzero(matched), 0)

    def test_depth_faces_require_two_separated_views_and_stop_at_observed_surface(self):
        near = np.array([[4, 4, 2], [6, 4, 2], [4, 6, 2]], dtype=np.float32)
        vertices = np.vstack((near, near * 2))
        faces = np.array([[0, 1, 2], [3, 4, 5]])
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        limits = np.full((10, 10), 3, dtype=np.float32)
        separated = [(0, projection, limits), (90, projection, limits)]
        adjacent = [(0, projection, limits), (10, projection, limits)]
        np.testing.assert_array_equal(depth_space_faces(vertices, faces, separated), [True, False])
        np.testing.assert_array_equal(depth_space_faces(vertices, faces, adjacent), [False, False])

    def test_view_votes_identify_faces_with_clear_edges_and_center(self):
        first = np.array([[2, 2, 1], [8, 2, 1], [2, 8, 1]], dtype=np.float32)
        vertices = np.vstack((first, first + [0, 8, 0])).astype(np.float32)
        faces = np.array([[0, 1, 2], [3, 4, 5]], dtype=np.int32)
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        limits = np.full((18, 10), 3, dtype=np.float32)
        limits[4, 4] = 0
        np.testing.assert_array_equal(view_depth_space_faces(vertices, faces, projection, limits), [1])

    def test_cloud_support_keeps_faces_with_any_nearby_supported_vertex(self):
        points = np.array([(x, y, 0) for x in range(3) for y in range(3)])
        vertices = np.array([[0, 0, .1], [0, 1, .1], [1, 0, .1],
                             [0, 0, 10], [0, 1, 10], [1, 0, 10]])
        faces = np.array([[0, 1, 2], [3, 4, 5], [1, 4, 5]])
        np.testing.assert_array_equal(unsupported_faces(vertices, faces, points), [False, True, False])

    def test_two_separated_background_views_are_required_for_the_entire_face(self):
        vertices = np.array([[2, 2, 1], [3, 2, 1], [2, 3, 1],
                             [7, 7, 1], [8, 7, 1], [7, 8, 1]], dtype=np.float32)
        faces = np.array([[0, 1, 2], [0, 4, 2], [3, 4, 5]])
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        first = np.ones((12, 12), dtype=bool)
        second = first.copy()
        second[5:10, 5:10] = False

        views = [(0, projection, first), (90, projection, second)]
        np.testing.assert_array_equal(contradicted_faces(vertices, faces, views), [True, False, False])
        nearby = [(0, projection, first), (10, projection, first)]
        np.testing.assert_array_equal(contradicted_faces(vertices, faces, nearby), [False, False, False])

    def test_rgb_and_depth_votes_can_confirm_the_same_face_from_distant_sectors(self):
        header = (b'ply\nformat binary_little_endian 1.0\nelement vertex 3\n'
                  b'property float x\nproperty float y\nproperty float z\n'
                  b'element face 1\nproperty list int int vertex_indices\nend_header\n')
        points = np.array([(2, 2, 1), (4, 2, 1), (2, 4, 1)], dtype='<f4')
        face = np.array([3, 0, 1, 2], dtype='<i4')
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        rgb_views = [(5, projection, np.ones((8, 8), dtype=bool))]
        limits = np.full((8, 8), 2, dtype=np.float32)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / 'source.ply'
            source.write_bytes(header + points.tobytes() + face.tobytes())
            depth_views = [(90, projection, limits)]
            separate = trim_ply(source, root / 'separate.ply', rgb_views, depth_views=depth_views)
            mixed = trim_ply(source, root / 'mixed.ply', rgb_views, depth_views=depth_views,
                             combine_free_space=True)
            adjacent = trim_ply(source, root / 'adjacent.ply', rgb_views,
                                depth_views=[(35, projection, limits)], combine_free_space=True)

        self.assertEqual(separate['remaining_faces'], 1)
        self.assertEqual(mixed['mixed_contradicted_faces'], 1)
        self.assertEqual(mixed['remaining_faces'], 0)
        self.assertEqual(adjacent['remaining_faces'], 1)

    def test_ply_filter_preserves_vertex_properties_and_reindexes_surviving_faces(self):
        header = (b'ply\nformat binary_little_endian 1.0\nelement vertex 4\n'
                  b'property float x\nproperty float y\nproperty float z\nproperty uchar red\n'
                  b'element face 2\nproperty list int int vertex_indices\nend_header\n')
        vertices = np.array([(1, 1, 1, 11), (7, 7, 1, 22), (1, 2, 1, 33), (2, 1, 1, 44)],
                            dtype=[('x', '<f4'), ('y', '<f4'), ('z', '<f4'), ('red', 'u1')])
        faces = np.array([[3, 0, 2, 3], [3, 0, 1, 2]], dtype='<i4')
        projection = np.column_stack((np.eye(3), np.zeros(3)))
        background = np.ones((12, 12), dtype=bool)
        background[5:, 5:] = False
        with tempfile.TemporaryDirectory() as directory:
            source, target = (Path(directory) / suffix for suffix in ('source.ply', 'output.ply'))
            initial = header + vertices.tobytes() + faces.tobytes()
            source.write_bytes(initial)
            result = trim_ply(source, target, [(0, projection, background), (90, projection, background)])

            self.assertEqual(result['removed_faces'], 1)
            self.assertEqual(source.read_bytes(), initial)
            expected = header.replace(b'vertex 4', b'vertex 3').replace(b'face 2', b'face 1')
            expected += vertices[:3].tobytes() + faces[1:].tobytes()
            self.assertEqual(target.read_bytes(), expected)
            with self.assertRaises(FileExistsError):
                trim_ply(source, target, [])
            self.assertEqual(target.read_bytes(), expected)


if __name__ == '__main__':
    unittest.main()
