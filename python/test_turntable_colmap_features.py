import unittest

from turntable_colmap_features import adjacent_pairs


class TurntableColmapFeaturesTest(unittest.TestCase):
    def test_full_turn_pairs_cross_the_wrap_at_each_baseline(self):
        frames = [f"frame_{i:04d}.png" for i in range(1, 73)]
        pairs = adjacent_pairs(frames, cyclic=True)

        self.assertEqual(len(pairs), 288)
        for separation in [1, 2, 3, 6]:
            self.assertIn((frames[0], frames[-separation]), pairs)
        self.assertNotIn((frames[0], frames[36]), pairs)

    def test_short_and_open_captures_do_not_duplicate_pairs(self):
        frames = [str(i) for i in range(8)]
        self.assertNotIn(("0", "7"), adjacent_pairs(frames, cyclic=False))
        self.assertEqual(adjacent_pairs(["a", "b"], cyclic=True), [("a", "b")])
