import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from turntable_tsdf_preview import prepare_raw, publish_pair


class TsdfPreviewTest(unittest.TestCase):
    def test_capture_angles_are_bound_to_prepared_names_without_using_live_depth_maps(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / 'temp'
            images = source / 'dense/images'
            images.mkdir(parents=True)
            (source / 'openmvs_masks').mkdir()
            for name in ('frame_0002.png', 'frame_0001.png', 'README.txt'):
                (images / name).touch()
            for name in ('model_colmap.mvs', 'turntable_neighbors.txt'):
                (source / name).write_text('input')
            live_depth = source / 'depth0001.dmap'
            live_depth.write_bytes(b'live calibrated map')
            (root / 'turntable_capture.json').write_text(json.dumps({'angles_degrees': [15, 90]}))

            raw = root / 'scratch'
            split = prepare_raw(root, raw)

            self.assertEqual(split['angles_degrees'], {'frame_0001.png': 15, 'frame_0002.png': 90})
            self.assertEqual(list(raw.glob('*.dmap')), [])
            self.assertEqual(live_depth.read_bytes(), b'live calibrated map')

    def test_publishes_a_complete_pair_without_replacing_the_existing_tsdf(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / 'experiments'
            output.mkdir()
            existing = output / 'tsdf.ply'
            existing.write_bytes(b'original preview')
            for name in ('baseline.ply', 'protected.ply'):
                (root / name).write_bytes(name.encode())

            pair = publish_pair(root, output, {'training_views': 72})

            manifest = json.loads((output / 'tsdf-comparison.json').read_text())
            self.assertEqual(manifest['generation'], pair.name)
            self.assertEqual((pair / 'baseline.ply').read_bytes(), b'baseline.ply')
            self.assertEqual((pair / 'protected.ply').read_bytes(), b'protected.ply')
            self.assertEqual(existing.read_bytes(), b'original preview')

            (root / 'protected.ply').unlink()
            with self.assertRaises(ValueError):
                publish_pair(root, output, {})
            self.assertEqual(json.loads((output / 'tsdf-comparison.json').read_text()), manifest)
