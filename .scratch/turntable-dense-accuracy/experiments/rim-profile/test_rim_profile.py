from pathlib import Path
import tempfile
import unittest

import numpy as np

from turntable_rim_profile import fit_profile, profile_anchors, revolve, sample_profile, score_profile, write_rim_obj


class RimProfileTest(unittest.TestCase):
    def test_reserved_sectors_cannot_pull_the_profile(self):
        angle, radius = np.meshgrid(np.arange(1., 360., 2.), np.linspace(.8, .95, 88))
        z = .1 + 9 * (radius - .87) ** 2
        polar = np.column_stack((angle.ravel(), radius.ravel(), z.ravel()))
        held_out = (polar[:, 0] >= 30.) & (polar[:, 0] < 80.)
        polar[held_out, 2] += .025

        curve = fit_profile(profile_anchors(polar[~held_out], (.8, .95)))
        report = score_profile(sample_profile(curve), polar[held_out])

        self.assertAlmostEqual(report['signed_axial_median'], .025, delta=.001)
        self.assertGreater(report['profile_to_cloud_p90'], .01)

    def test_surface_revolves_the_same_profile_at_each_quadrant(self):
        angle, radius = np.meshgrid(np.arange(1., 360., 2.), np.linspace(.8, .95, 88))
        z = .1 + 9 * (radius - .87) ** 2
        polar = np.column_stack((angle.ravel(), radius.ravel(), z.ravel()))
        curve = fit_profile(profile_anchors(polar, (.8, .95)))
        surface = revolve(curve)

        r, h = curve.evaluate_single(.47)
        self.assertTrue(np.allclose(surface.evaluate_single((.47, 0.)), (r, 0., h)))
        self.assertTrue(np.allclose(surface.evaluate_single((.47, .25)), (0., r, h)))
        self.assertTrue(np.allclose(surface.evaluate_single((.47, 1.)), (r, 0., h)))

        with tempfile.TemporaryDirectory() as scratch:
            output = Path(scratch) / 'rim.obj'
            write_rim_obj(output, surface, radial_samples=3, angular_samples=8)
            mesh = output.read_text().splitlines()
        self.assertEqual(sum(line.startswith('v ') for line in mesh), 24)
        self.assertEqual(sum(line.startswith('f ') for line in mesh), 32)
        self.assertIn('f 8 16 9', mesh)
        self.assertIn('f 8 9 1', mesh)
