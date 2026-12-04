import json
import math
from pathlib import Path
import tempfile
import unittest

import cv2
import numpy as np

from turntable_poses import camera_rotation, write_model
from turntable_wheel_geometry import fit_wheel, clip_mask, read_dimensions, refine_project


class WheelGeometryTest(unittest.TestCase):
    def test_refit_updates_the_saved_masks_and_preserves_them_on_a_failed_retry(self):
        with tempfile.TemporaryDirectory() as folder:
            project = Path(folder)
            capture = {'angles_degrees': [0, 120, 240], 'tilt_degrees': 43., 'roll_degrees': 0.}
            (project / 'turntable_capture.json').write_text(json.dumps(capture))
            names = [f'frame_{n:04d}.png' for n in (1, 2, 3)]
            write_model(project / 'temp/sparse/0', names, np.deg2rad(capture['angles_degrees']),
                        320, 240, 160.5, 120.5, 370., math.radians(43.), 3.8)
            source = project / 'temp/image_masks'
            source.mkdir()
            images = project / 'temp/images_scaled'
            images.mkdir()
            mask = np.zeros((240, 320), np.uint8)
            cv2.ellipse(mask, (160, 124), (98, 73), 0, 0, 360, 255, -1)
            for name in names:
                cv2.imwrite(str(source / f'{name}.png'), mask)
                cv2.imwrite(str(images / name), mask)
            output = project / 'temp/wheel_fits/axial-no-pcd'
            refine_project(project, output)
            stored = output / 'masks/frame_0001.png.png'
            previous = stored.read_bytes()
            (source / 'frame_0003.png.png').unlink()
            with self.assertRaisesRegex(ValueError, 'Mask does not match'):
                refine_project(project, output, replace=True)
            self.assertEqual(stored.read_bytes(), previous)
            cv2.imwrite(str(source / 'frame_0003.png.png'), mask)
            cv2.circle(mask, (160, 120), 10, 0, -1)
            cv2.imwrite(str(source / 'frame_0001.png.png'), mask)
            with self.assertRaises(FileExistsError):
                refine_project(project, output)
            refine_project(project, output, replace=True)
            self.assertEqual(cv2.imread(str(stored), cv2.IMREAD_GRAYSCALE)[120, 160], 0)
            self.assertNotEqual(stored.read_bytes(), previous)

    def test_unknown_width_clips_outside_the_axial_envelope_and_preserves_the_barrel(self):
        camera = np.array([[760., 0., 320.], [0., 760., 230.], [0., 0., 1.]])
        tilt = math.radians(43.)
        angles = np.linspace(0., math.tau, 720, endpoint=False)
        front = np.column_stack((np.cos(angles), np.sin(angles), np.zeros(len(angles))))
        rvec, _ = cv2.Rodrigues(camera_rotation(0., tilt, 0.))
        projection, _ = cv2.projectPoints(np.vstack((front, front - [0., 0., 2.])), rvec,
                                          np.array([0., 0., 3.8]), camera, None)
        clean = np.zeros((600, 640), np.uint8)
        cv2.fillConvexPoly(clean, cv2.convexHull(np.rint(projection).astype(np.int32)), 255)
        contaminated = clean.copy()
        cv2.rectangle(contaminated, (374, 482), (548, 528), 255, -1)

        fit = fit_wheel([contaminated] * 7, camera, None, [0., 0., 3.9, tilt, 0.])
        clipped = clip_mask(contaminated, fit.envelope, fit.padding)
        self.assertAlmostEqual(math.degrees(fit.parameters[3]), 43., delta=1.0)
        self.assertEqual(clipped[515, 530], 0)
        self.assertEqual(np.count_nonzero(clean & ~clipped), 0)

    def test_factory_size_enables_fitting_without_a_measured_scale(self):
        specification = {
            'nominal_diameter_in': 17., 'nominal_width_in': 8., 'offset_mm': 24.,
            'bolt_count': 4, 'pcd_mm': 100.,
            'outside_diameter_mm': None, 'overall_width_mm': None,
        }
        self.assertEqual(read_dimensions(specification), (None, None, 100.))
        specification.update(outside_diameter_mm=460.)
        with self.assertRaisesRegex(ValueError, 'outside diameter and overall width'):
            read_dimensions(specification)
        specification.update(overall_width_mm=228.)
        self.assertEqual(read_dimensions(specification), (460., 228., 100.))

    def test_table_inside_the_lower_outer_contour_does_not_pull_the_rim_tilt(self):
        camera = np.array([[760., 0., 320.], [0., 760., 230.], [0., 0., 1.]])
        tilt, roll = np.deg2rad([43., 0.])
        phi = np.linspace(0., math.tau, 720, endpoint=False)
        front = np.column_stack((np.cos(phi), np.sin(phi), np.zeros(len(phi))))
        rvec, _ = cv2.Rodrigues(camera_rotation(0., tilt, roll))
        projection, _ = cv2.projectPoints(np.vstack((front, front - [0, 0, .9])), rvec,
                                          np.array([0., 0., 3.8]), camera, None)
        mask = np.zeros((600, 640), np.uint8)
        hull = cv2.convexHull(np.rint(projection).astype(np.int32))
        bottom = int(hull[:, 0, 1].max())
        cv2.fillConvexPoly(mask, hull, 255)
        cv2.rectangle(mask, (226, 365), (454, bottom + 30), 255, -1)

        result = fit_wheel([mask] * 7, camera, .9, [0., 0., 3.8, tilt, roll])
        self.assertAlmostEqual(math.degrees(result.parameters[3]), 43., delta=1.0)
        self.assertEqual(clip_mask(mask, result.envelope, result.padding)[bottom + 25, 350], 0)

    def test_perspective_fit_cuts_outside_regions_and_preserves_openings(self):
        size = (640, 480)
        camera = np.array([[760., 0., 307.], [0., 760., 228.], [0., 0., 1.]])
        tilt, roll = np.deg2rad([43., -5.])
        translation = np.array([.06, .03, 3.8])
        phi = np.linspace(0., math.tau, 720, endpoint=False)
        # Independent OpenCV raster of the two visible lip circles.
        front = np.column_stack((np.cos(phi), np.sin(phi), np.zeros(len(phi))))
        rear = front - [0, 0, .9]
        rvec, _ = cv2.Rodrigues(camera_rotation(0., tilt, roll))
        projection, _ = cv2.projectPoints(np.vstack((front, rear)), rvec, translation, camera, None)
        hull = cv2.convexHull(np.rint(projection).astype(np.int32))
        clean = np.zeros(size[::-1], np.uint8)
        cv2.fillConvexPoly(clean, hull, 255)
        cv2.circle(clean, (305, 247), 14, 0, -1)
        frames = [clean.copy() for _ in range(7)]
        cv2.rectangle(frames[0], (20, 20), (280, 260), 255, 4)
        cv2.circle(frames[0], (35, 411), 12, 255, -1)
        result = fit_wheel(frames, camera, .9, [0., 0., 3.9, tilt - .055, roll + .03])
        adjusted = clip_mask(frames[0], result.envelope, result.padding)
        self.assertAlmostEqual(math.degrees(result.parameters[3]), 43., delta=1.0)
        self.assertEqual(adjusted[411, 35], 0)
        self.assertEqual(adjusted[247, 305], 0)
        self.assertGreater(np.count_nonzero(adjusted & clean) / np.count_nonzero(clean), .99)
        self.assertEqual(np.count_nonzero(clip_mask(clean, result.envelope, result.padding) & ~clean), 0)
