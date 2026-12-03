import unittest

import numpy as np

from turntable_poses import pose_pair_metrics


class TurntableAccuracyTest(unittest.TestCase):
    def test_known_correspondences_distinguish_a_shifted_pose(self):
        points = np.array([
            (x, y, 3 + i / 10)
            for i, (x, y) in enumerate((x, y) for x in (-1, 0, 1) for y in (-1, 0, 1, 2))
        ])
        calibration = [800, 800, 320, 240]

        def camera(center):
            return {
                "rotation": np.eye(3),
                "center": np.array(center),
                "calibration": calibration,
                "size": [640, 480],
            }

        def image_at(center):
            local = points - center
            return 800 * local[:, :2] / local[:, 2:] + [320, 240]

        first, second = camera([0, 0, 0]), camera([1, 0, 0])
        a, b = image_at(first["center"]), image_at(second["center"])
        aligned = pose_pair_metrics(first, second, a, b)
        shifted = pose_pair_metrics(first, camera([1, 0.25, 0]), a, b)
        self.assertEqual(aligned["tracks"], len(points))
        self.assertLess(aligned["p90"], 0.00001)
        self.assertGreater(shifted["p90"], 20)

    def test_too_few_tracks_do_not_report_zero_error(self):
        first = {
            "rotation": np.eye(3),
            "center": np.array([0, 0, 0]),
            "calibration": [800, 800, 320, 240],
            "size": [640, 480],
        }
        second = {**first, "center": np.array([1, 0, 0])}
        result = pose_pair_metrics(first, second, [[320, 240]], [[120, 240]])
        self.assertEqual(result["tracks"], 1)
        self.assertIsNone(result["p50"])
        self.assertIsNone(result["p90"])


if __name__ == "__main__":
    unittest.main()
