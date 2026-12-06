import unittest

import numpy as np

from protect_trim import protected_faces, surface_votes


class ProtectionTest(unittest.TestCase):
    def test_a_surface_requires_depth_agreement_across_the_face_and_separated_views(self):
        vertices = np.array([[2, 2, 1], [8, 2, 1], [2, 8, 1]], dtype=np.float32)
        faces = np.array([[0, 1, 2]])
        camera = np.column_stack((np.eye(3), np.zeros(3)))
        perfect = np.ones((10, 10), dtype=np.float32)
        uncertain = perfect.copy()
        uncertain[4, 4] = 0   # The face center is not confirmed, even with three good corners.
        behind = perfect + .03
        views = [(1, camera, perfect), (65, camera, behind), (155, camera, uncertain)]

        near, wide = surface_votes(vertices, faces, views, (.02, .04))
        self.assertEqual(near.tolist(), [0b001])
        self.assertEqual(wide.tolist(), [0b101])

    def test_protection_keeps_measured_faces_without_overruling_separated_rgb_evidence(self):
        surface = np.array([0b10101, 0b10101, 0b011, 0b00101, 0b00101], dtype=np.uint16)
        rgb = np.array([0, 0b101, 0, 0, 0], dtype=np.uint16)
        depth = np.array([0b101, 0, 0b101, 0b101, 0b001], dtype=np.uint16)

        self.assertEqual(protected_faces(surface, rgb, depth).tolist(),
                         [True, False, False, True, False])
        self.assertEqual(protected_faces(surface, rgb, depth, majority=True).tolist(),
                         [True, False, False, False, False])
