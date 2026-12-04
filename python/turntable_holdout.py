"""Prepare and score an OpenMVS experiment on held-out turntable views."""

import argparse
import json
import math
from pathlib import Path
import re
import struct

import cv2
import numpy as np
from scipy.spatial import cKDTree
from scipy.spatial.transform import Rotation


def _image_rows(path):
    rows = []
    with path.open() as source:
        for line in source:
            if not line.strip() or line.startswith('#'):
                continue
            header = line.strip()
            name = header.split(maxsplit=9)[9]
            match = re.fullmatch(r'frame_(\d+)\.[\w]+', name)
            if match is None:
                raise ValueError(f'Expected a turntable frame name, got {name}')
            rows.append((int(match[1]), name, header, next(source).strip()))
    return rows


def _write_neighbors(path, order, training):
    ids = {name: i for i, name in enumerate(training)}
    with path.open('w') as output:
        for position, name in enumerate(order):
            if name not in ids:
                continue
            neighbors = {}
            for step in range(1, min(4, len(order) - 1) + 1):
                for direction in (-1, 1):
                    neighbor = order[(position + direction * step) % len(order)]
                    if neighbor != name and neighbor in ids:
                        neighbors[ids[neighbor]] = None
            print(ids[name], *neighbors, file=output)


def prepare_holdout(project, output, start, width):
    project, output = Path(project).resolve(), Path(output).resolve()
    if not math.isfinite(start) or not 0 < width < 360:
        raise ValueError('Use a finite sector start and a width between 0 and 360 degrees')
    dense = project / 'temp/dense'
    sparse = dense / 'sparse'
    points = (sparse / 'points3D.txt').read_text()
    if any(line.strip() and not line.startswith('#') for line in points.splitlines()):
        raise ValueError('This experiment expects saved turntable poses with an empty sparse cloud')
    rows = _image_rows(sparse / 'images.txt')
    angles = json.loads((project / 'turntable_capture.json').read_text())['angles_degrees']
    if sorted(row[0] for row in rows) != list(range(1, len(angles) + 1)):
        raise ValueError('The saved poses and capture angles must cover the same frames')
    by_name = {name: angles[number - 1] for number, name, _, _ in rows}
    ordered = [name for _, name, _, _ in sorted(rows)]
    held_out = [name for name in ordered if (by_name[name] - start) % 360 < width]
    kept_rows = [row for row in rows if row[1] not in held_out]
    training = [row[1] for row in kept_rows]
    if not held_out or len(training) < 2:
        raise ValueError('Choose a sector containing test frames and leaving at least two input frames')

    source_masks = project / 'temp/openmvs_masks'
    files = [(dense / 'images' / name, 'dense/images') for name in training]
    files += [(source_masks / f'{Path(name).stem}.mask.png', 'openmvs_masks') for name in training]
    calibration = (sparse / 'cameras.txt').read_text()
    for source, _ in files:
        if not source.is_file():
            raise FileNotFoundError(source)

    output.mkdir(parents=True)
    (output / 'dense/sparse').mkdir(parents=True)
    (output / 'dense/images').mkdir()
    (output / 'openmvs_masks').mkdir()
    (output / 'dense/sparse/cameras.txt').write_text(calibration)
    (output / 'dense/sparse/points3D.txt').write_text(points)
    (output / 'dense/sparse/images.txt').write_text(''.join(
        f'{header}\n{observations}\n' for _, _, header, observations in kept_rows))
    for source, folder in files:
        (output / folder / source.name).symlink_to(source)
    _write_neighbors(output / 'turntable_neighbors.txt', ordered, training)
    split = {
        'sector_start_degrees': start % 360,
        'sector_width_degrees': width,
        'angles_degrees': by_name,
        'training': training,
        'held_out': held_out,
    }
    (output / 'split.json').write_text(json.dumps(split, indent=2) + '\n')
    return split


def score_view(points, rotation, translation, intrinsics, size, annotations, radius):
    camera_points = points @ rotation.T + translation
    projected = camera_points[camera_points[:, 2] > 0] @ intrinsics.T
    pixels = projected[:, :2] / projected[:, 2, None]
    tree = cKDTree(pixels)
    width, height = size
    scores = {}
    for label, polygons in annotations.items():
        mask = np.zeros((height, width), np.uint8)
        for polygon in polygons:
            cv2.fillPoly(mask, [np.asarray(polygon, dtype=np.int32)], 1)
        y, x = np.nonzero(mask)
        distance, _ = tree.query(np.column_stack((x, y)), distance_upper_bound=radius)
        occupied = distance[np.isfinite(distance)]
        scores[label] = {
            'pixels': len(distance),
            'occupied': len(occupied),
            'occupied_p90_px': float(np.percentile(occupied, 90)) if len(occupied) else None,
        }
    return scores


def sample_projected_cloud_depth(probes, pixels, depths, radius):
    """Return the closest projection and visible depth within each probe's radius."""
    valid = np.isfinite(depths) & (depths > 0) & np.isfinite(pixels).all(axis=1)
    pixels, depths = pixels[valid], depths[valid]
    neighborhoods = cKDTree(pixels).query_ball_point(probes, radius)
    nearest, frontmost = np.full((2, len(probes)), np.nan)
    for i, neighbors in enumerate(neighborhoods):
        if not neighbors:
            continue
        offsets = pixels[neighbors] - probes[i]
        nearest[i] = depths[neighbors[np.argmin(np.sum(offsets ** 2, axis=1))]]
        frontmost[i] = np.min(depths[neighbors])
    return nearest, frontmost


def _read_cloud(path):
    data = path.read_bytes()
    header, vertices = data.split(b'end_header\n', 1)
    properties = [line for line in header.splitlines() if line.startswith(b'property ')]
    expected = [b'property float32 ' + axis for axis in (b'x', b'y', b'z')]
    expected += [b'property uint8 ' + channel for channel in (b'red', b'green', b'blue')]
    expected += [b'property float32 ' + axis for axis in (b'nx', b'ny', b'nz')]
    expected += [b'property list uint8 uint32 view_indices',
                 b'property list uint8 float32 view_weights']
    if b'format binary_little_endian 1.0' not in header or properties != expected:
        raise ValueError(f'Expected an OpenMVS dense PLY with view provenance: {path}')
    count = int(re.search(rb'^element vertex (\d+)$', header, re.MULTILINE)[1])
    points = np.empty((count, 3), dtype=np.float32)
    offset = 0
    for i in range(count):
        points[i] = struct.unpack_from('<3f', vertices, offset)
        offset += 27
        offset += 1 + 4 * vertices[offset]
        offset += 1 + 4 * vertices[offset]
    if offset != len(vertices):
        raise ValueError(f'Unexpected data after the OpenMVS cloud vertices: {path}')
    return points


def score_cloud(project, run, points, annotation_path):
    split = json.loads((run / 'split.json').read_text())
    labels = json.loads(annotation_path.read_text())
    names = set(labels['frames'])
    if not names or names - set(split['held_out']):
        raise ValueError('Annotations must refer to frames in the held-out sector')
    sparse = project / 'temp/dense/sparse'
    cameras = {}
    width, height = labels['size']
    for line in (sparse / 'cameras.txt').read_text().splitlines():
        if not line.strip() or line.startswith('#'):
            continue
        camera_id, model, w, h, *params = line.split()
        if model == 'SIMPLE_PINHOLE':
            fx, cx, cy = map(float, params)
            fy = fx
        elif model == 'PINHOLE':
            fx, fy, cx, cy = map(float, params)
        else:
            raise ValueError(f'Expected undistorted pinhole camera, got {model}')
        sx, sy = width / int(w), height / int(h)
        # COLMAP pixel centers start at 0.5. The annotation raster starts at 0.
        cameras[camera_id] = np.array([
            [fx * sx, 0, cx * sx - 0.5], [0, fy * sy, cy * sy - 0.5], [0, 0, 1],
        ])

    views = {}
    for _, name, header, _ in _image_rows(sparse / 'images.txt'):
        if name not in names:
            continue
        fields = header.split()
        qw, qx, qy, qz = map(float, fields[1:5])
        rotation = Rotation.from_quat([qx, qy, qz, qw]).as_matrix()
        translation = np.array(fields[5:8], dtype=float)
        views[name] = score_view(points, rotation, translation, cameras[fields[8]],
                                 (width, height), labels['frames'][name], labels['radius_px'])
    return {'points': len(points), 'views': views}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    prepare = commands.add_parser('prepare')
    prepare.add_argument('project', type=Path)
    prepare.add_argument('output', type=Path)
    prepare.add_argument('--start', type=float, required=True, help='start angle in degrees')
    prepare.add_argument('--width', type=float, required=True, help='sector width in degrees')
    score = commands.add_parser('score')
    score.add_argument('project', type=Path)
    score.add_argument('run', type=Path)
    score.add_argument('annotations', type=Path)
    score.add_argument('cloud', type=Path, nargs='+')
    args = parser.parse_args()
    if args.command == 'prepare':
        split = prepare_holdout(args.project, args.output, args.start, args.width)
        print(f"{len(split['training'])} input frames, {len(split['held_out'])} held out")
    else:
        print(json.dumps({cloud.name: score_cloud(args.project, args.run, _read_cloud(cloud), args.annotations)
                          for cloud in args.cloud}, indent=2))


if __name__ == '__main__':
    main()
