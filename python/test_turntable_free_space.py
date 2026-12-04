import struct
import unittest

import numpy as np

from turntable_free_space import _project_pixels, background_evidence, depth_view_ids, filter_depth_map


class TurntableFreeSpaceTest(unittest.TestCase):
    def test_projection_discards_outside_pixels_before_casting_to_integers(self):
        points = np.asarray([(1, 1, 1), (1e12, 2, 1), (1, 2, 1e-12)], dtype=np.float32)
        projection = np.column_stack((np.eye(3), np.zeros(3)))

        with np.errstate(invalid='raise'):
            indices, x, y, _ = _project_pixels(points, projection, (8, 8))

        np.testing.assert_array_equal(indices, [0])
        np.testing.assert_array_equal(x, [1])
        np.testing.assert_array_equal(y, [1])

    def test_depth_view_count_includes_the_reference_and_stops_before_intrinsics(self):
        name = b'dense/images/frame_0047.png'
        for magic, header_size in ((b'D2', 32), (b'DR', 28)):
            with self.subTest(format=magic):
                header = magic + bytes(header_size - len(magic))
                data = header + struct.pack('<H', len(name)) + name
                data += struct.pack('<4I', 3, 47, 43, 51) + struct.pack('<d', 768.0)
                self.assertEqual(depth_view_ids(data), (47, 43, 51))

    def test_static_texture_requires_two_separated_background_examples(self):
        rng = np.random.default_rng(5)
        background = rng.integers(40, 160, (19, 19, 3), dtype=np.uint8)
        background[10:, 10:] = 85
        changed = background.copy()
        changed[2:7, 2:7] = 220
        seeds = np.ones((19, 19), dtype=bool)
        foreground = np.zeros_like(seeds)
        images = [changed, background, background]
        anchors = [foreground, seeds, seeds]

        supported = background_evidence(images, anchors, [0, 90, 180])[0]
        nearby = background_evidence(images, anchors, [180, 350, 10])[0]
        no_seed = background_evidence(images, [foreground, seeds, foreground], [0, 90, 180])[0]

        self.assertTrue(supported[5, 12])
        self.assertFalse(supported[4, 4])   # The target RGB patch differs.
        self.assertFalse(supported[14, 14])  # A flat patch cannot confirm background.
        self.assertFalse(nearby[5, 12])
        self.assertFalse(no_seed[5, 12])

    def test_only_spatially_corroborated_depth_is_erased(self):
        header = bytearray(32)
        struct.pack_into('<2sBb4I', header, 0, b'D2', 1, 1, 3, 3, 3, 3)
        name = b'dense/images/frame_0001.png'
        pose = np.concatenate((np.eye(3).ravel(), np.eye(3).ravel(), np.zeros(3)))
        prefix = bytes(header) + struct.pack('<H', len(name)) + name
        prefix += struct.pack('<II', 1, 1) + pose.astype('<f8').tobytes()
        depths = np.full((3, 3), 2, dtype='<f2')  # The stored exponent makes depth 4.
        raw = prefix + depths.tobytes() + b'other map channels'

        left = np.zeros((3, 3), dtype=bool)
        right = left.copy()
        left[1, 0] = right[1, 2] = True
        left_camera = np.column_stack((np.eye(3), [-4, 0, 0]))
        right_camera = np.column_stack((np.eye(3), [4, 0, 0]))
        views = [(60, left_camera, left), (150, right_camera, right)]

        filtered = filter_depth_map(raw, 0, views)
        depths[1, 1] = 0
        self.assertEqual(filtered, prefix + depths.tobytes() + b'other map channels')
        self.assertEqual(filter_depth_map(raw, 0, views[:1]), raw)
        self.assertEqual(filter_depth_map(raw, 0, [views[0], (65, right_camera, right)]), raw)


if __name__ == '__main__':
    unittest.main()
