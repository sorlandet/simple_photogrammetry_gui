import unittest

import numpy as np

from openmvs_witness_trace import RayMesh, cloud_witnesses, trace_witness


class OpenMVSWitnessTraceTest(unittest.TestCase):
    def test_subpixel_ray_recovers_a_surface_missed_by_the_annotation_ray(self):
        vertices = [[-.8, -1., 2.], [-.2, -1., 2.], [-.5, 1., 2.],
                    [-2., -2., 3.], [2., -2., 3.], [0., 2., 3.]]
        mesh = RayMesh(vertices, [[0, 1, 2], [3, 4, 5]])
        camera = (np.eye(3), np.zeros(3), np.eye(3))
        result = trace_witness(mesh, camera, [-.25, 0.], 2., annotation_hit=3., limit=4.)
        self.assertEqual(result['state'], 'ray_offset_exposes_witness')
        self.assertAlmostEqual(result['exact_first_z'], 2.)
        self.assertAlmostEqual(result['annotation_minus_exact_z'], 1.)
        self.assertAlmostEqual(result['exact_minus_raw_z'], 0.)

    def test_a_foreground_hit_does_not_imply_the_witness_layer_is_missing(self):
        camera = (np.eye(3), np.zeros(3), np.eye(3))
        planes = [[x, y, z] for z in (2., 3.) for x, y in ((-1., -1.), (1., -1.), (0., 1.))]
        retained = trace_witness(RayMesh(planes, [[0, 1, 2], [3, 4, 5]]), camera, [0., 0.], 3., 2., 4.)
        missing = trace_witness(RayMesh(planes, [[0, 1, 2]]), camera, [0., 0.], 3., 2., 4.)
        self.assertEqual(retained['state'], 'occluded_surface_retained')
        self.assertAlmostEqual(retained['hit_in_witness_band_z'], 3.)
        self.assertEqual(missing['state'], 'foreground_hit_no_witness_surface')
        self.assertIsNone(missing['hit_in_witness_band_z'])

    def test_nearest_pixel_and_frontmost_depth_keep_separate_point_provenance(self):
        camera = (np.eye(3), np.zeros(3), np.eye(3))
        cloud = np.array([[.3, 0., 3.], [.4, 0., 2.], [0., 0., -1.]])
        near, empty = cloud_witnesses(cloud, camera, np.array([[0., 0.], [9., 9.]]), .5)
        self.assertEqual(near['nearest']['index'], 0)
        self.assertEqual(near['frontmost']['index'], 1)
        self.assertEqual(empty, {})
