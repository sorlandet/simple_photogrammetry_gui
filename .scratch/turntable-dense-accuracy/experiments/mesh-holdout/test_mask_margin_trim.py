import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np

from mask_margin_trim import mask_margin_rejections, opening_changes


class MaskMarginTrimTest(unittest.TestCase):
    def test_extra_margin_protects_the_near_edge_without_removing_deep_background_votes(self):
        mask = np.zeros((24, 24), dtype=bool)
        mask[:, 2:] = True
        projection = np.eye(3, 4)
        xyz = np.array([[3, 10, 1], [4, 10, 1], [3, 11, 1],
                        [12, 10, 1], [13, 10, 1], [12, 11, 1]], dtype=np.float32)
        faces = np.array([[0, 1, 2], [3, 4, 5]])
        votes = [(0, projection, mask), (90, projection, mask)]

        np.testing.assert_array_equal(mask_margin_rejections(xyz, faces, votes, 0), [True, True])
        np.testing.assert_array_equal(mask_margin_rejections(xyz, faces, votes, 4), [False, True])
        np.testing.assert_array_equal(mask_margin_rejections(xyz, faces, votes[:1], 4), [False, False])

    def test_a_deeper_intersection_does_not_count_as_an_open_window(self):
        frame = "frame.png"
        labels = {"frames": {frame: {"opening": [[[0, 0], [1, 0], [1, 1], [0, 1]]]}}}
        with TemporaryDirectory() as folder:
            root = Path(folder)
            np.save(root / "baseline-frame.npy", [[2., 2.], [np.inf, np.inf]])
            np.save(root / "candidate-frame.npy", [[4., np.inf], [np.inf, np.inf]])

            self.assertEqual(opening_changes(labels, root, ["candidate"]), {"candidate": {frame: 1}})


if __name__ == "__main__":
    unittest.main()
