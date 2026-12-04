from io import StringIO
import unittest

import numpy as np

from audit_pixels import Pixel, read_clusters, select_pairs


class FusionPixelAuditTest(unittest.TestCase):
    def test_trace_preserves_seed_and_distinct_pixels_from_the_same_view(self):
        stream = StringIO('# point_index then pixel tuples\n'
                          '0 2 10 30 40 2 10 31 40 4 13 90 20\n'
                          '1 4 13 70 21\n')
        clusters = read_clusters(stream, {0}, 2)
        self.assertEqual(clusters, {0: [Pixel(2, 10, 30, 40), Pixel(2, 10, 31, 40), Pixel(4, 13, 90, 20)]})

    def test_pairs_use_the_frontmost_error_and_nearest_agreeing_control(self):
        pixels = np.array([[0.1, 0.], [0.3, 0.], [0.5, 0.], [0.1, 0.], [2., 0.]])
        depths = np.array([3.80, 4.02, 4.00, 4.09, 2.00])
        # Index 2 has exact depth, yet index 1 is the closer image match.
        self.assertEqual(select_pairs([[0., 0.]], [4.], pixels, depths), [(0, 0, 1)])
        self.assertEqual(select_pairs([[0., 0.]], [3.84], pixels, depths), [])
