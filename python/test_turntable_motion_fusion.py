import struct
import unittest

import numpy as np

from turntable_motion_fusion import apply_confidence_weights, motion_weights


class TurntableMotionFusionTest(unittest.TestCase):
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
