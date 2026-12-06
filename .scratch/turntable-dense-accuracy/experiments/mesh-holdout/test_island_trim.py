import unittest

import numpy as np

from island_trim import reject_previously_culled_faces


class IslandTrimTest(unittest.TestCase):
    def test_drops_only_exact_old_island_faces_even_after_vertex_renumbering(self):
        xyz = np.array([[0, 0, 0], [.01, 0, 0], [0, .01, 0], [1, 0, 0], [0, 1, 0]], dtype=np.float32)
        baseline = np.array([[0, 1, 2], [0, 3, 4]])
        # The candidate joins both components using a new face, but the old
        # four-decimal-area cutoff failed only the tiny baseline triangle.
        perm = np.array([2, 4, 1, 0, 3])
        protected = np.argsort(perm)[[[4, 3, 0], [2, 0, 1], [0, 1, 4]]]

        reject = reject_previously_culled_faces(xyz, baseline, xyz[perm], protected, .0004)

        np.testing.assert_array_equal(reject, [False, True, False])
