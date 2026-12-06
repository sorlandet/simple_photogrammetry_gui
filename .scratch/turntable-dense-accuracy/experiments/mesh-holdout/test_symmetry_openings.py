import unittest

import numpy as np

from symmetry_openings import circular_copies, classify_votes


class SymmetryOpeningTest(unittest.TestCase):
    def test_rotating_wheel_copies_preserves_axis_height(self):
        xyz = np.array([[.4, 0., .15]])
        copies = circular_copies(xyz, (0, 72, 144, 216, 288))
        np.testing.assert_allclose(copies[1, 0], [.4*np.cos(np.deg2rad(72)), .4*np.sin(np.deg2rad(72)), .15])
        np.testing.assert_allclose(np.linalg.norm(copies[:, :, :2], axis=-1), .4)

    def test_disjoint_sector_evidence_does_not_turn_conflict_or_missing_data_into_empty_space(self):
        first, second = 0b000101, 0b101000
        background = np.array([[first, first, first, 0], [second, first, second, 0]], dtype=np.uint16)
        metal = np.array([[0, 0, first, 0], [0, 0, 0, 0]], dtype=np.uint16)
        loose = classify_votes(background, metal, "two")
        strict = classify_votes(background, metal, "disjoint")
        self.assertEqual(loose.tolist(), ["clear", "clear", "conflict", "unknown"])
        self.assertEqual(strict.tolist(), ["clear", "unknown", "conflict", "unknown"])
