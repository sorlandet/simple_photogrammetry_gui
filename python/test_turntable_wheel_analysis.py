import unittest

import numpy as np

from turntable_wheel_analysis import estimate_rim_frame, estimate_spoke_phase


class WheelAnalysisTest(unittest.TestCase):
    def test_sectorwise_reference_ignores_a_local_outlier_and_respects_scene_scale(self):
        azimuth, radius = np.meshgrid(np.linspace(0., 2 * np.pi, 720, endpoint=False),
                                      np.linspace(.90, 1., 16))
        rim = np.column_stack(((radius * np.cos(azimuth)).ravel(),
                               (radius * np.sin(azimuth)).ravel(), np.full(azimuth.size, .15)))
        cloud = np.vstack((rim, np.tile([3., 0., 0.], (500, 1))))
        radius, axial = estimate_rim_frame(cloud)
        scaled_radius, shifted_axial = estimate_rim_frame(cloud * 2. + [0., 0., 4.])
        self.assertAlmostEqual(radius, 1., places=2)
        self.assertAlmostEqual(scaled_radius, radius * 2.)
        self.assertAlmostEqual(shifted_axial, axial * 2. + 4.)
        with self.assertRaisesRegex(ValueError, 'around the rotation axis'):
            estimate_rim_frame(rim[rim[:, 0] > .8])

    def test_phase_requires_repeatable_fivefold_support_at_two_radii(self):
        radii = np.linspace(.36, .71, 45)
        angle, radius = np.meshgrid(np.deg2rad(11. + 72. * np.arange(5)[:, None]
                                               + np.linspace(-6., 6., 25)), radii)
        spokes = np.column_stack(((radius * np.cos(angle)).ravel(),
                                  (radius * np.sin(angle)).ravel()))
        phase, strengths = estimate_spoke_phase(spokes, (.36, .71), .01)
        self.assertAlmostEqual(phase, 11., delta=2.)
        self.assertGreater(min(strengths), .5)
        angle, radius = np.meshgrid(np.linspace(0., 2 * np.pi, 360, endpoint=False), radii)
        ring = np.column_stack(((radius * np.cos(angle)).ravel(),
                                (radius * np.sin(angle)).ravel()))
        with self.assertRaisesRegex(ValueError, 'five-spoke pattern'):
            estimate_spoke_phase(ring, (.36, .71), .01)
