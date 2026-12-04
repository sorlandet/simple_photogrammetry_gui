import struct
import tempfile
import unittest
from pathlib import Path

from turntable_advancing_front import convert_cloud, openmvs_image_order


class VisibilityExportTest(unittest.TestCase):
    def test_openmvs_import_prefers_binary_image_record_order(self):
        with tempfile.TemporaryDirectory() as directory:
            sparse = Path(directory)
            (sparse / 'images.txt').write_text('1 1 0 0 0 0 0 1 1 first.png\n\n')
            with (sparse / 'images.bin').open('wb') as stream:
                stream.write(struct.pack('<Q', 2))
                for identifier, name in [(3, b'third.png'), (1, b'first.png')]:
                    stream.write(struct.pack('<I7dI', identifier, 1, 0, 0, 0, 0, 0, 1, 1))
                    stream.write(name + b'\x00')
                    stream.write(struct.pack('<Qddq', 1, 12., 15., -1))

            self.assertEqual(openmvs_image_order(sparse), ['third.png', 'first.png'])

    def test_preserves_vertex_order_and_remaps_visibility_by_name(self):
        header = b'''ply
format binary_little_endian 1.0
element vertex 2
property float32 x
property float32 y
property float32 z
property uint8 red
property uint8 green
property uint8 blue
property float32 nx
property float32 ny
property float32 nz
property list uint8 uint32 view_indices
property list uint8 float32 view_weights
end_header
'''
        first = struct.pack('<3f3B3f', 1., 2., 3., 4, 5, 6, 0., 0., 1.)
        second = struct.pack('<3f3B3f', 2., 8., 4., 6, 7, 9, 0., 1., 0.)
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'openmvs.ply'
            fused = Path(directory) / 'fused.ply'
            source.write_bytes(header + first + struct.pack('<BIBf', 1, 0, 1, .9)
                               + second + struct.pack('<BIBf', 1, 1, 1, .8))

            convert_cloud(source, ['rim.png', 'spoke.png'], ['spoke.png', 'rim.png'], fused)

            new_header, records = fused.read_bytes().split(b'end_header\n')
            self.assertIn(b'property uchar red\n', new_header)
            self.assertNotIn(b'property list', new_header)
            self.assertEqual(records, first + second)
            self.assertEqual(fused.with_suffix('.ply.vis').read_bytes(), struct.pack('<Q4I', 2, 1, 1, 1, 0))
