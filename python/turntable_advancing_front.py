"""Export an OpenMVS cloud and its view provenance to a COLMAP mesh workspace."""

import argparse
from pathlib import Path
import shutil
import struct
import tempfile

from turntable_colmap_features import image_poses, run_colmap


VERTEX_SIZE = struct.calcsize('<3f3B3f')
OPENMVS_PROPERTIES = b'''property float32 x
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
'''


def read_vertex_count(source):
    if source.readline() != b'ply\n' or source.readline() != b'format binary_little_endian 1.0\n':
        raise ValueError('Expected a binary little-endian OpenMVS cloud')
    count_line = source.readline().split()
    if count_line[:2] != [b'element', b'vertex'] or len(count_line) != 3:
        raise ValueError('Expected the OpenMVS vertex count')
    count = int(count_line[2])
    if count <= 0 or source.read(len(OPENMVS_PROPERTIES)) != OPENMVS_PROPERTIES or source.readline() != b'end_header\n':
        raise ValueError('Expected nonempty OpenMVS vertices with view indices and weights')
    return count


def convert_cloud(source, training_names, registered_names, fused):
    if (len(set(registered_names)) != len(registered_names)
            or len(training_names) != len(registered_names)
            or set(training_names) != set(registered_names)):
        raise ValueError('The registered reconstruction and OpenMVS view names must match')
    registered = {name: index for index, name in enumerate(registered_names)}
    mapping = [registered[name] for name in training_names]
    visibility = fused.with_suffix('.ply.vis')
    with source.open('rb') as original, fused.open('xb') as output, visibility.open('xb') as rays:
        count = read_vertex_count(original)
        # COLMAP reads scalar vertex properties and takes the view lists from the sidecar.
        properties = OPENMVS_PROPERTIES.split(b'property list', 1)[0]
        output.write(f'ply\nformat binary_little_endian 1.0\nelement vertex {count}\n'.encode())
        output.write(properties.replace(b'float32', b'float').replace(b'uint8', b'uchar') + b'end_header\n')
        rays.write(struct.pack('<Q', count))
        observations = 0
        for _ in range(count):
            vertex = original.read(VERTEX_SIZE)
            length = original.read(1)
            if len(vertex) != VERTEX_SIZE or not length:
                raise ValueError('Truncated OpenMVS point record')
            view_count = length[0]
            views_raw = original.read(4 * view_count)
            weights_length = original.read(1)
            if weights_length != length or len(views_raw) != 4 * view_count:
                raise ValueError('Invalid OpenMVS view or weight list')
            if len(original.read(4 * view_count)) != 4 * view_count:
                raise ValueError('Truncated OpenMVS view weights')
            views = struct.unpack(f'<{view_count}I', views_raw)
            if not views or max(views) >= len(mapping):
                raise ValueError('An OpenMVS point refers to an unknown view')
            output.write(vertex)
            rays.write(struct.pack(f'<{view_count + 1}I', view_count, *(mapping[index] for index in views)))
            observations += view_count
        if original.read(1):
            raise ValueError('Unexpected data after the last OpenMVS point')
    return count, observations


def openmvs_image_order(sparse):
    """InterfaceCOLMAP imports records in file order and prefers the binary model."""
    binary = sparse / 'images.bin'
    if not binary.is_file():
        return list(image_poses(sparse))
    names = []
    with binary.open('rb') as source:
        size = binary.stat().st_size
        count, = struct.unpack('<Q', source.read(8))
        for _ in range(count):
            source.seek(struct.calcsize('<I7dI'), 1)
            name = bytearray()
            for char in iter(lambda: source.read(1), b''):
                if char == b'\x00':
                    break
                name.extend(char)
            else:
                raise ValueError('Truncated COLMAP image name')
            names.append(name.decode())
            observations, = struct.unpack('<Q', source.read(8))
            source.seek(24 * observations, 1)
            if source.tell() > size:
                raise ValueError('Truncated COLMAP image observations')
        if source.tell() != size:
            raise ValueError('Unexpected data after the COLMAP images')
    return names


def prepare_workspace(cloud, sparse, output, colmap):
    if output.exists():
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(prefix='colmap-workspace-', dir=output.parent) as scratch:
        work = Path(scratch)
        ready = work / 'workspace'
        ready.mkdir()
        copied = ready / 'sparse'
        shutil.copytree(sparse, copied)
        training = openmvs_image_order(copied)
        # Bundler exports names in the same registered-image order the mesher uses.
        run_colmap(colmap, work / 'order.log', 'model_converter', '--input_path', copied,
                   '--output_path', work / 'order', '--output_type', 'Bundler', '--skip_distortion', 1)
        registered = (work / 'order.list.txt').read_text().splitlines()
        counts = convert_cloud(cloud, training, registered, ready / 'fused.ply')
        ready.rename(output)
    return counts


def build_mesh(project, colmap):
    temp = project / 'temp'
    cloud = temp / 'model_dense.ply'
    sparse = temp / 'dense/sparse'
    with tempfile.TemporaryDirectory(prefix='advancing-front-', dir=temp) as scratch:
        work = Path(scratch)
        workspace = work / 'input'
        prepare_workspace(cloud, sparse, workspace, colmap)
        result = work / 'mesh.ply'
        run_colmap(colmap, work / 'mesh.log', 'advancing_front_mesher', '--input_path', workspace,
                   '--output_path', result, '--AdvancingFrontMeshing.visibility_filtering', 1,
                   '--AdvancingFrontMeshing.visibility_post_filtering', 1, '--AdvancingFrontMeshing.num_threads', 8)
        with result.open('rb') as file:
            for line in file:
                if line.startswith(b'element face '):
                    if int(line.split()[2]) > 0:
                        break
                    raise ValueError('COLMAP returned a mesh without triangles')
                if line.rstrip() == b'end_header':
                    raise ValueError('COLMAP returned a mesh without faces')
            else:
                raise ValueError('COLMAP returned an invalid mesh')
        result.replace(temp / 'advancing_front.ply')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('--colmap', default='colmap')
    args = parser.parse_args()
    try:
        build_mesh(args.project.resolve(), args.colmap)
    except (OSError, ValueError, struct.error) as error:
        parser.exit(1, f'{error}\n')


if __name__ == '__main__':
    main()
