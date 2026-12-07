import unittest

import cv2
import numpy as np

from heldout_pose_depth import validate_mvsanywhere_sources
from mvsanywhere_depth import benchmark_depth, model_cameras, model_padding


class MVSAnywhereDepthTest(unittest.TestCase):
    def test_same_world_point_projects_to_the_padded_model_pixel_center(self):
        rotation, _ = cv2.Rodrigues(np.array([.2, -.33, .1]))
        w2c = np.eye(4)
        w2c[:3, :3], w2c[:3, 3] = rotation, [.4, -.12, 2.5]
        k = np.array([[360., 0., 223.], [0., 380., 122.], [0., 0., 1.]])
        point = np.array([.2, .1, -.3])
        original_pixel, _ = cv2.projectPoints(point[None], cv2.Rodrigues(rotation)[0], w2c[:3, 3], k, None)
        camera_z = (w2c @ np.r_[point, 1.])[2]

        c2w, model_k = model_cameras(w2c[None], k[None], padding=(2, 3, 1, 4))
        x, y = original_pixel.ravel() + [1.5, 2.5]
        ray = np.linalg.solve(model_k[0], [x, y, 1., 1.])
        actual = c2w[0] @ np.r_[ray[:3] * camera_z, 1.]
        np.testing.assert_allclose(actual, np.r_[point, 1.], atol=1e-7)
        self.assertEqual(k[1, 2], 122.)

    def test_padding_is_cropped_without_resampling_the_predicted_depth(self):
        size = (448, 252)
        pad = model_padding(size)
        self.assertEqual(pad, (2, 2, 0, 0))
        result = np.arange(256 * 448, dtype=np.float32).reshape(256, 448)
        cropped = benchmark_depth(result, size, pad)
        np.testing.assert_array_equal(cropped, result[2:-2])
        with self.assertRaisesRegex(ValueError, 'grid'):
            benchmark_depth(result[::2], size, pad)

    def test_archive_requires_exact_openmvs_neighbors_for_every_reference(self):
        names = ['frame_0001.png', 'frame_0002.png', 'frame_0003.png']
        rows = [{'reference': name, 'sources': [other for other in names if other != name]} for name in names]
        archive = {'estimator': 'mvsanywhere_hero', 'views': rows}
        neighbors = {name: [j+1 for j, other in enumerate(names) if other != name] for name in names}
        validate_mvsanywhere_sources(archive, neighbors)
        rows[0]['sources'][0] = 'frame_0004.png'
        with self.assertRaisesRegex(ValueError, 'neighbors'):
            validate_mvsanywhere_sources(archive, neighbors)
