import os
from pathlib import Path
import unittest

import numpy as np

from layer_normal_holdout import anchor_preference, normal_error, paired_scores, pcl_normals
from layer_support import RayMesh


class LayerNormalHoldoutTest(unittest.TestCase):
    def test_normals_have_no_sign_and_missing_normals_are_not_votes(self):
        self.assertAlmostEqual(normal_error([0, 0, 1], [0, 0, -2]), 0.)
        self.assertAlmostEqual(normal_error([0, 0, 1], [1, 0, 0]), 90.)
        self.assertIsNone(normal_error([0, 0, 1], [0, 0, 0]))
        self.assertIsNone(normal_error([0, 0, 1], [0, np.nan, 0]))

    def test_both_rgb_anchors_have_to_prefer_the_same_layer(self):
        self.assertEqual(anchor_preference([2., 1.3]), 'far')
        self.assertEqual(anchor_preference([-2., -1.3]), 'near')
        self.assertEqual(anchor_preference([2., -2.]), 'conflict')
        self.assertEqual(anchor_preference([2., .3]), 'ambiguous')
        self.assertEqual(anchor_preference([None, -2.]), 'missing')

    def test_normal_is_from_the_actual_first_triangle_not_the_rear_surface(self):
        vertices = np.array([[0., 0., 3.], [3., 0., 3.], [0., 3., 3.],
                             [0., 0., 2.], [2., 0., 3.], [0., 2., 2.]])
        mesh = RayMesh(vertices, np.array([[0, 1, 2], [3, 4, 5]]))
        z, normal = mesh.first_normal(np.zeros(3), np.array([.25, .25, 1.]), 4.)
        self.assertAlmostEqual(z, 16. / 7.)
        np.testing.assert_allclose(normal, np.array([-1., 0., 2.]) / np.sqrt(5.))

    def test_depth_control_remains_identical_on_each_normals_subset(self):
        rows = [{'sector': 1, 'depth_advantage': .03125, 'angles': {'openmvs': 30., 'pcl': -30.}},
                {'sector': 2, 'depth_advantage': -.125, 'angles': {'openmvs': None, 'pcl': None}},
                {'sector': 3, 'depth_advantage': .125, 'angles': {'openmvs': 0., 'pcl': None}}]
        result = paired_scores(rows)
        self.assertEqual(result['all_raw']['views'], 3)
        self.assertAlmostEqual(result['all_raw']['raw_advantage'], .03125)
        self.assertEqual(result['common']['views'], 1)
        self.assertAlmostEqual(result['common']['raw_advantage'], .03125)
        self.assertAlmostEqual(result['common']['openmvs_joint_advantage'], .05125)
        self.assertAlmostEqual(result['common']['pcl_joint_advantage'], .01125)
        self.assertEqual(result['openmvs_subset']['views'], 2)
        self.assertEqual(result['pcl_subset']['views'], 1)

    @unittest.skipUnless(os.environ.get('SPG_PCL_DEPTH_NORMALS'), 'native PCL normals helper not built')
    def test_pcl_normals_face_the_camera_on_an_organized_plane_and_keep_the_hole(self):
        y, x = np.indices((45, 45), dtype=np.float32)
        xyz = np.stack(((x - 22.) * .01, (y - 22.) * .01, np.full_like(x, 3.)), axis=-1)
        xyz[22, 25] = np.nan
        normals = pcl_normals(xyz, Path(os.environ['SPG_PCL_DEPTH_NORMALS']))
        np.testing.assert_allclose(normals[16, 15], [0, 0, -1], atol=1e-5)
        self.assertFalse(np.isfinite(normals[22, 25]).any())


if __name__ == '__main__':
    unittest.main()
