"""Benchmark local PCL meshes assembled from posed turntable depth maps."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

import numpy as np

from turntable_free_space import _angle_distance, _depth_map, _project_pixels, load_depth_inputs
from turntable_mesh_free_space import _scaled_map_channels


def pcl_triangles(camera_points, executable):
    """Triangulate an organized camera-space grid with NaN at missing vertices."""
    height, width, _ = camera_points.shape
    helper = executable.resolve()
    result = subprocess.run([str(helper), str(width), str(height)],
                            input=np.asarray(camera_points, dtype=np.float32).tobytes(),
                            capture_output=True)
    if result.returncode:
        error = result.stderr.decode(errors='replace').strip()
        raise RuntimeError(f'{helper.name} failed ({result.returncode}): {error}')
    if len(result.stdout) % 12 != 0:
        raise ValueError(f'{helper.name} returned an incomplete triangle')
    faces = np.frombuffer(result.stdout, dtype=np.int32).reshape(-1, 3)
    if np.any(faces < 0) or np.any(faces >= width * height):
        raise ValueError(f'{helper.name} returned a triangle index outside the depth grid')
    return faces


def supported_triangles(vertices, faces, angle, views):
    """Require all three vertices to agree with depth in the same second view."""
    supported = np.zeros(len(faces), dtype=bool)
    if not len(faces):
        return supported
    for other_angle, projection, depth in views:
        if not 30 <= _angle_distance(angle, other_angle) <= 60:
            continue
        indices, x, y, z = _project_pixels(vertices, projection, depth.shape)
        visible = np.zeros(len(vertices), dtype=bool)
        visible[indices] = np.abs(depth[y, x] - z) <= .01 * z
        supported |= visible[faces].all(axis=1)
        if supported.all():
            break
    return supported


def _write_mesh(path, vertices, faces):
    header = (
        'ply\nformat binary_little_endian 1.0\n'
        f'element vertex {len(vertices)}\n'
        'property float x\nproperty float y\nproperty float z\n'
        f'element face {len(faces)}\n'
        'property list int int vertex_indices\nend_header\n'
    )
    descriptor, temporary = tempfile.mkstemp(dir=path.parent, prefix=f'.{path.name}.')
    try:
        with os.fdopen(descriptor, 'wb') as output:
            output.write(header.encode('ascii'))
            vertices.astype('<f4', copy=False).tofile(output)
            records = np.full((len(faces), 4), 3, dtype='<i4')
            records[:, 1:] = faces
            records.tofile(output)
        os.link(temporary, path)
    finally:
        os.unlink(temporary)


def reconstruct(source, output, executable, *, single_view=False):
    if output.exists():
        raise FileExistsError(output)
    entries, angles = load_depth_inputs(source)
    grids = {}
    views = []
    for name, (_, raw, stored, projection) in entries.items():
        if raw[2] & 16:
            raise ValueError('Use RGB-filtered depth maps with raw matching confidence')
        depth, confidence = _scaled_map_channels(raw, stored)
        trusted = (depth > 0) & np.isfinite(depth) & np.isfinite(confidence) & (confidence >= .65)
        grids[name] = np.where(trusted, depth, np.nan)
        views.append((angles[name], projection, grids[name]))

    vertices, faces = [], []
    faces_per_view = {}
    offset = 0
    input_faces = 0
    for name, (_, raw, _, _) in entries.items():
        _, _, _, intrinsics, rotation, center = _depth_map(raw)
        depth = grids[name]
        y, x = np.indices(depth.shape)
        pixels = np.stack((x, y, np.ones_like(x)), axis=-1)
        camera = (pixels @ np.linalg.inv(intrinsics).T) * depth[..., None]
        triangles = pcl_triangles(camera, executable)
        input_faces += len(triangles)
        used, local = np.unique(triangles.ravel(), return_inverse=True)
        points = (camera.reshape(-1, 3)[used] @ rotation + center).astype(np.float32)
        local = local.reshape(-1, 3)
        if not single_view:
            local = local[supported_triangles(points, local, angles[name], views)]
            kept, indices = np.unique(local.ravel(), return_inverse=True)
            points, local = points[kept], indices.reshape(-1, 3)
        if offset + len(points) > np.iinfo(np.int32).max:
            raise ValueError('Too many vertices for 32-bit PLY triangle indices')
        vertices.append(points)
        faces.append((local + offset).astype(np.int32))
        faces_per_view[name] = len(local)
        offset += len(points)
    if not offset:
        raise ValueError('No triangles passed the depth checks')
    output_faces = np.concatenate(faces)
    _write_mesh(output, np.concatenate(vertices), output_faces)
    return {'views': len(entries), 'local_faces': input_faces, 'faces': len(output_faces),
            'vertices': offset, 'faces_per_view': faces_per_view}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='RGB-filtered depth workspace with split.json')
    parser.add_argument('output', type=Path, help='fresh binary PLY to write')
    parser.add_argument('--pcl-triangles', type=Path, required=True, help='built pcl_depth_triangles executable')
    parser.add_argument('--single-view', action='store_true', help='assemble each view’s local triangles directly')
    args = parser.parse_args()
    print(json.dumps(reconstruct(args.source, args.output, args.pcl_triangles,
                                 single_view=args.single_view), indent=2))


if __name__ == '__main__':
    main()
