import unittest

import numpy as np

from one_sided_patch import center_side, decode_normals, masked_ncc, plane_warp


class OneSidedPatchTest(unittest.TestCase):
    def test_a_patch_cannot_cross_an_rgb_boundary_or_start_on_it(self):
        edges = np.zeros((2, 5, 5), dtype=bool)
        edges[0, :, 3] = True
        edges[1, 2, 2] = True
        side = center_side(edges)
        self.assertTrue(side[0, :, :3].all())
        self.assertFalse(side[0, :, 3:].any())
        self.assertFalse(side[1].any())

    def test_ncc_only_uses_retained_pixels_and_does_not_certify_a_flat_patch(self):
        reference = np.array([[0., 40., 80., 255.]])
        target = np.array([[20., 60., 100., 0.]])
        use = np.array([[True, True, True, False]])
        np.testing.assert_allclose(masked_ncc(reference, target, use), [1.])
        self.assertLess(masked_ncc(reference, target, np.ones_like(use))[0], 0)
        self.assertTrue(np.isnan(masked_ncc(np.zeros_like(reference), target, use)[0]))

    def test_packed_normals_and_plane_warp_use_camera_space(self):
        normals = decode_normals(np.array([[0, 0], [32767, 32767], [-32768, -32768]], dtype=np.int16))
        np.testing.assert_allclose(normals, [[0, 0, 1], [0, 0, -1], [0, 0, 0]])
        k = np.diag([10., 10., 1.])
        source = (np.eye(3), np.zeros(3), k)
        target = (np.eye(3), np.array([1., 0., 0.]), k)
        x, z = plane_warp(np.array([[3., 2.]]), np.array([5.]), normals[:1],
                          np.array([[0, 0], [1, 0]]), source, target)
        np.testing.assert_allclose(x, [[[5., 2.], [6., 2.]]])
        np.testing.assert_allclose(z, [[5., 5.]])
