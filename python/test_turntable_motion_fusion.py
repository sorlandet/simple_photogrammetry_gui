import struct
import unittest

import numpy as np

from turntable_motion_fusion import (
    MotionRejection, View, apply_confidence_weights, motion_diagnostics, motion_weights,
)


class TurntableMotionFusionTest(unittest.TestCase):
    def test_diagnostics_separates_missing_paths_from_source_and_texture_failures(self):
        shape = (8, 8)
        depth = np.ones(shape, dtype=np.float32)
        gray = np.zeros(shape, dtype=np.uint8)
        foreground = np.ones(shape, dtype=np.uint8)
        foreground[1, 2] = 0
        views = {i: View(i * 5., depth, np.eye(3), np.eye(3), np.zeros(3), gray, foreground)
                 for i in range(5)}
        grid = np.stack(np.meshgrid(np.arange(8, dtype=np.float32), np.arange(8, dtype=np.float32)), axis=-1)
        flow = np.zeros((*shape, 2), dtype=np.float32)
        flows = {(i, j): flow for i in views for j in views if abs(i - j) == 1}

        residual, failure = motion_diagnostics(0, 1, views, flows, grid)
        self.assertTrue(np.isnan(residual).all())
        self.assertEqual(failure[1, 2], MotionRejection.SOURCE)
        self.assertEqual(failure[3, 3], MotionRejection.TEXTURE)

        _, no_path = motion_diagnostics(0, -1, views, flows, grid)
        self.assertTrue((no_path == MotionRejection.PATH).all())

    def test_two_contradictory_directions_are_required_for_a_penalty(self):
        forward = np.array([5.0, 5.0, 5.0, 3.25, 1.5])
        backward = np.array([1.0, np.nan, 6.0, 6.0, 6.0])
        np.testing.assert_allclose(motion_weights(forward, backward), [1, 1, .2, .6, 1])
        np.testing.assert_allclose(motion_weights(forward, backward, reject_strong=True),
                                   [1, 1, 0, .6, 1])

    def test_weighting_preserves_depth_pose_normals_and_view_bytes(self):
        header = bytearray(32)
        struct.pack_into('<2sBb4I', header, 0, b'D2', 15, 1, 2, 1, 2, 1)
        name = b'dense/images/frame_0001.png'
        pose = np.concatenate((np.eye(3).ravel(), np.eye(3).ravel(), np.zeros(3)))
        prefix = bytes(header) + struct.pack('<H', len(name)) + name
        prefix += struct.pack('<II', 1, 1) + pose.astype('<f8').tobytes()
        prefix += np.array([2, 0], dtype='<f2').tobytes() + b'NORMALS!'
        tail = b'VIEWSMAP'
        baseline = prefix + bytes([210, 120]) + tail

        weighted = apply_confidence_weights(baseline, np.array([[0.5, 0.5]]))

        self.assertEqual(weighted, prefix + bytes([105, 120]) + tail)
        self.assertEqual(baseline, prefix + bytes([210, 120]) + tail)


if __name__ == '__main__':
    unittest.main()
