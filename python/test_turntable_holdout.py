import json
from pathlib import Path
import tempfile
import unittest

import numpy as np

from turntable_holdout import prepare_holdout, sample_projected_cloud_depth, score_view


class TurntableHoldoutTest(unittest.TestCase):
    def test_wraparound_sector_is_removed_from_scene_masks_and_neighbors(self):
        with tempfile.TemporaryDirectory() as directory:
            project = Path(directory) / 'project'
            dense = project / 'temp/dense'
            sparse = dense / 'sparse'
            masks = project / 'temp/openmvs_masks'
            for folder in (sparse, masks, dense / 'images'):
                folder.mkdir(parents=True)
            angles = [0, 45, 90, 135, 180, 225, 270, 315]
            names = [f'frame_{i:04}.png' for i in range(1, 9)]
            # OpenMVS scene indices follow record order, not angle or image ID.
            order = [5, 8, 1, 2, 3, 4, 6, 7]
            headers = {i: f'{10 * i} 1 0 0 0 0 0 3 1 {names[i - 1]}' for i in order}
            (sparse / 'images.txt').write_text('# images\n' + '\n'.join(
                headers[i] + '\n' for i in order) + '\n')
            (sparse / 'cameras.txt').write_text('1 PINHOLE 20 20 15 15 10 10\n')
            (sparse / 'points3D.txt').write_text('# no sparse points\n')
            (project / 'turntable_capture.json').write_text(json.dumps({'angles_degrees': angles}))
            for name in names:
                (dense / 'images' / name).write_bytes(b'RGB')
                (masks / f'{Path(name).stem}.mask.png').write_bytes(b'mask')

            output = Path(directory) / 'holdout'
            split = prepare_holdout(project, output, 315, 90)

            self.assertEqual(split['held_out'], [names[0], names[7]])
            self.assertEqual(split['training'], [names[i - 1] for i in [5, 2, 3, 4, 6, 7]])
            self.assertEqual((output / 'dense/sparse/images.txt').read_text(),
                             ''.join(headers[i] + '\n\n' for i in [5, 2, 3, 4, 6, 7]))
            self.assertEqual(sorted(file.name for file in (output / 'dense/images').iterdir()), names[1:7])
            self.assertEqual(sorted(file.name for file in (output / 'openmvs_masks').iterdir()),
                             [f'frame_{i:04}.mask.png' for i in range(2, 8)])
            lines = (output / 'turntable_neighbors.txt').read_text().splitlines()
            by_id = {line.split()[0]: line.split()[1:] for line in lines}
            self.assertEqual(by_id['0'], ['3', '4', '2', '5', '1'])
            self.assertEqual(by_id['1'], ['2', '3', '5', '0', '4'])
            self.assertEqual(set(by_id), {str(i) for i in range(6)})

            (masks / 'frame_0002.mask.png').unlink()
            incomplete = Path(directory) / 'incomplete'
            with self.assertRaisesRegex(FileNotFoundError, 'frame_0002.mask.png'):
                prepare_holdout(project, incomplete, 315, 90)
            self.assertFalse(incomplete.exists())

    def test_view_reports_missing_spokes_and_blocked_openings_separately(self):
        points = np.array([[2, 2, 1], [5, 2, 1], [-8, -2, -1]])
        camera = np.eye(3)
        annotations = {
            'spoke': [[(2, 2), (3, 2), (3, 3), (2, 3)]],
            'opening': [[(5, 2), (6, 2), (6, 3), (5, 3)],
                        [(8, 2), (9, 2), (9, 3), (8, 3)]],
        }
        scores = score_view(points, np.eye(3), np.zeros(3), camera, (10, 10),
                            annotations, radius=0.5)
        self.assertEqual(scores['spoke'], {'pixels': 4, 'occupied': 1, 'occupied_p90_px': 0})
        self.assertEqual(scores['opening'], {'pixels': 8, 'occupied': 1, 'occupied_p90_px': 0})

    def test_probe_distinguishes_nearest_projection_from_frontmost_depth(self):
        samples = np.array([[1, 1], [4, 4], [8, 8]])
        positions = np.array([[1.1, 1], [1.3, 1], [4, 4], [8, 8]])
        depths = np.array([4, 2, 3, -1])
        nearest, frontmost = sample_projected_cloud_depth(samples, positions, depths, radius=0.5)
        np.testing.assert_allclose(nearest, [4, 3, np.nan])
        np.testing.assert_allclose(frontmost, [2, 3, np.nan])


if __name__ == '__main__':
    unittest.main()
