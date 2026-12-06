import unittest

import numpy as np

from shared_source_rgb import prepare_source, reciprocal_score, shared_chart
from layer_support import GRID, RayMesh
from layer_rgb_support import project


class SharedSourceRgbTest(unittest.TestCase):
    def test_both_planes_use_the_same_reference_pixels_but_move_differently(self):
        k = np.diag([100., 100., 1.])
        k[:2, 2] = [40., 30.]
        source = (np.eye(3), np.zeros(3), k)
        target = (np.eye(3), np.array([-1., 0., 0.]), k)
        points = np.array([[.04, 0., 4.], [-.03, 0., 3.]])
        status, data = shared_chart(points, [0., 0., 1.], source)
        self.assertEqual(status, 'ready')
        np.testing.assert_allclose(data['center'], [40., 30.])
        uv, _ = project(data['chart'], source)
        np.testing.assert_allclose(uv[0], uv[1], atol=1e-12)
        self.assertAlmostEqual(np.ptp(project(data['chart'][:, 40], target)[0][:, 0]), 100. / 12.)

    def test_disjoint_windows_are_not_compared(self):
        source = (np.eye(3), np.zeros(3), np.diag([100., 100., 1.]))
        status, data = shared_chart(np.array([[0., 0., 4.], [.3, 0., 3.]]), [0., 0., 1.], source)
        self.assertEqual(status, 'source_centers_separated')
        self.assertAlmostEqual(data['center_separation_px'], 10.)

    def test_the_appraised_source_samples_are_byte_for_byte_identical(self):
        k = np.array([[100., 0., 40.], [0., 100., 30.], [0., 0., 1.]])
        camera = (np.eye(3), np.zeros(3), k)
        y, x = np.indices(GRID[::-1])
        rgb = ((7*x + 9*y).astype(np.float32) % 256, np.ones_like(x, dtype=np.uint8),
               np.zeros_like(x, dtype=np.uint8))
        meshes = {key: RayMesh(np.array([[-2., -2., z], [2., -2., z], [0., 2., z]]), np.array([[0, 1, 2]]))
                  for key, z in (('far', 4.), ('near', 3.))}
        report, (_, values, valid, _) = prepare_source(np.array([[0., 0., 4.], [0., 0., 3.]]),
                                                       [0., 0., 1.], camera, rgb, meshes)
        self.assertEqual(report['source_cross_probes'], 5)
        self.assertEqual(values.shape, (2, 9, 9))
        np.testing.assert_array_equal(values[0], values[1])
        self.assertTrue(valid.all())

    def test_one_direction_is_not_a_reciprocal_comparison(self):
        def result(delta, shift):
            return {'status': 'scored', 'warp_separation_px': shift, 'full': {'advantage': delta}}

        self.assertIsNone(reciprocal_score(result(.4, 2.), result(.5, .8), 'full'))
        self.assertIsNone(reciprocal_score(result(.4, 2.), {'status': 'source_no_support'}, 'full'))
        self.assertEqual(reciprocal_score(result(.4, 2.), result(-.2, 3.), 'full'),
                         {'advantage': .1, 'sign_agrees': False})
        self.assertFalse(reciprocal_score(result(0., 2.), result(0., 3.), 'full')['sign_agrees'])


if __name__ == '__main__':
    unittest.main()
