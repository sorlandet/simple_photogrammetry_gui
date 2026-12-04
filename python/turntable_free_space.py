"""Test RGB free-space evidence on saved turntable depth maps."""

import argparse
import json
from pathlib import Path
import shutil
import struct

import cv2
import numpy as np


SECTOR_COUNT = 12
PATCH_SIZE = (5, 5)


def _angle_distance(a, b):
    return abs((a - b + 180) % 360 - 180)


def _sector_bit(angle):
    return 1 << int((angle % 360) // (360 / SECTOR_COUNT))


def _separated_support(votes):
    supported = np.zeros(votes.shape, dtype=bool)
    all_sectors = (1 << SECTOR_COUNT) - 1
    for sector in range(SECTOR_COUNT):
        bit = 1 << sector
        adjacent = (1 << ((sector - 1) % SECTOR_COUNT)) | (1 << ((sector + 1) % SECTOR_COUNT))
        supported |= ((votes & bit) != 0) & ((votes & (all_sectors ^ (bit | adjacent))) != 0)
    return supported


def background_evidence(images, seed_background, angles):
    """Match fixed textured patches to clear background in two separated views."""
    seed_patches = []
    kernel = np.ones(PATCH_SIZE, dtype=np.uint8)
    for image, seed in zip(images, seed_background, strict=True):
        gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY).astype(np.float32)
        mean = cv2.blur(gray, PATCH_SIZE)
        variance = cv2.blur(gray * gray, PATCH_SIZE) - mean * mean
        interior = cv2.erode(seed.astype(np.uint8), kernel, borderType=cv2.BORDER_CONSTANT,
                             borderValue=0).astype(bool)
        seed_patches.append(interior & (variance >= 36))

    evidence = []
    for image, angle in zip(images, angles, strict=True):
        votes = np.zeros(image.shape[:2], dtype=np.uint16)
        for anchor, seed, anchor_angle in zip(images, seed_patches, angles, strict=True):
            if _angle_distance(angle, anchor_angle) < 20:
                continue
            difference = cv2.cvtColor(cv2.absdiff(image, anchor), cv2.COLOR_BGR2GRAY)
            patch_difference = cv2.boxFilter(difference, cv2.CV_32F, PATCH_SIZE)
            votes[seed & (patch_difference <= 8)] |= _sector_bit(anchor_angle)
        evidence.append(_separated_support(votes))
    return evidence


def _depth_header(data, packed):
    name_offset = 32 if packed else 28
    name_length, = struct.unpack_from('<H', data, name_offset)
    name_start = name_offset + 2
    ids_offset = name_start + name_length
    name = Path(bytes(data[name_start:ids_offset]).decode()).name
    count, = struct.unpack_from('<I', data, ids_offset)
    ids_start = ids_offset + 4
    return name, ids_start, ids_start + 4 * count


def depth_view_ids(data):
    """Read the reference view ID followed by the stereo neighbor IDs."""
    magic = data[:2]
    if magic not in (b'D2', b'DR'):
        raise ValueError('Expected an OpenMVS depth map')
    _, start, end = _depth_header(data, magic == b'D2')
    return struct.unpack_from(f'<{(end - start) // 4}I', data, start)


def _depth_map(data):
    magic, flags, exponent = struct.unpack_from('<2sBb', data)
    if magic not in (b'D2', b'DR') or not flags & 1 or flags & 32:
        raise ValueError('Expected an OpenMVS pinhole depth map')
    width, height = struct.unpack_from('<II', data, 12)
    packed = magic == b'D2'
    name, _, pose_offset = _depth_header(data, packed)
    pose = np.frombuffer(data, '<f8', count=21, offset=pose_offset)
    intrinsics, rotation = pose[:9].reshape(3, 3), pose[9:18].reshape(3, 3)
    depth = np.frombuffer(data, '<f2' if packed else '<f4', count=width * height,
                          offset=pose_offset + 21 * 8).reshape(height, width)
    return name, depth, 2.0 ** exponent if packed else 1.0, intrinsics, rotation, pose[18:]


def _confidence_map(data, depth):
    packed = data[:2] == b'D2'
    flags = data[2]
    if not flags & 4:
        raise ValueError('OpenMVS depth map has no confidence channel')
    _, _, pose_offset = _depth_header(data, packed)
    normal_bytes = (4 if packed else 12) if flags & 2 else 0
    depth_bytes = 2 if packed else 4
    offset = pose_offset + 21 * 8 + depth.size * (depth_bytes + normal_bytes)
    return np.frombuffer(data, 'u1' if packed else '<f4', count=depth.size,
                         offset=offset).reshape(depth.shape)


def _project_pixels(points, projection, shape):
    projected = cv2.transform(points.reshape(-1, 1, 3), projection).reshape(-1, 3)
    depth = projected[:, 2]
    positive = np.flatnonzero((depth > 0) & np.isfinite(projected).all(axis=1))
    with np.errstate(over='ignore'):
        xy = np.rint(projected[positive, :2] / depth[positive, None])
    height, width = shape
    u, v = xy.T
    inside = (u >= 0) & (u < width) & (v >= 0) & (v < height)
    indices = positive[inside]
    x, y = xy[inside].astype(np.int32).T
    return indices, x, y, depth[indices]


def _background_hits(points, projection, background):
    indices, u, v, _ = _project_pixels(points, projection, background.shape)
    hits = np.zeros(len(points), dtype=bool)
    hits[indices] = background[v, u]
    return hits


def filter_depth_map(raw, angle, views):
    """Invalidate depth only after a point projects onto clear background twice."""
    data = bytearray(raw)
    _, depth, scale, intrinsics, rotation, center = _depth_map(data)
    y, x = np.nonzero((depth > 0) & np.isfinite(depth))
    if not len(x):
        return raw
    pixels = np.column_stack((x, y, np.ones(len(x))))
    depth_values = depth[y, x].astype(np.float64) * scale
    camera = (pixels @ np.linalg.inv(intrinsics).T) * depth_values[:, None]
    world = (camera @ rotation + center).astype(np.float32)
    votes = np.zeros(len(x), dtype=np.uint16)
    for view_angle, projection, background in views:
        if _angle_distance(angle, view_angle) < 20:
            continue
        votes[_background_hits(world, projection, background)] |= _sector_bit(view_angle)
    rejected = _separated_support(votes)
    depth[y[rejected], x[rejected]] = 0
    return bytes(data)


def _read_image(path, mode):
    image = cv2.imread(str(path), mode)
    if image is None:
        raise ValueError(f'Could not read {path}')
    return image


def load_depth_inputs(source):
    split = json.loads((source / 'split.json').read_text())
    training = set(split['training'])
    if training & set(split['held_out']):
        raise ValueError('The split contains held-out frames in training')
    entries = {}
    for path in sorted(source.glob('depth*.dmap')):
        raw = path.read_bytes()
        name, depth, _, intrinsics, rotation, center = _depth_map(raw)
        if name not in training or name in entries:
            raise ValueError(f'Unexpected depth map view: {name}')
        translation = -(rotation @ center)
        projection = intrinsics @ np.column_stack((rotation, translation))
        entries[name] = (path.name, raw, depth, projection)
    if set(entries) != training:
        raise ValueError('Depth maps must cover the input views of the split')
    return entries, split['angles_degrees']


def load_rgb_fusion_inputs(project, source):
    entries, capture_angles = load_depth_inputs(source)
    images, seeds, angles, prepared_masks = [], [], [], []
    for name, (_, _, depth, _) in entries.items():
        image = _read_image(source / 'dense/images' / name, cv2.IMREAD_COLOR)
        original = _read_image(project / 'temp/images_scaled' / name, cv2.IMREAD_COLOR)
        native = _read_image(project / 'temp/image_masks' / f'{name}.png', cv2.IMREAD_GRAYSCALE)
        prepared = _read_image(source / 'openmvs_masks' / f'{Path(name).stem}.mask.png',
                               cv2.IMREAD_GRAYSCALE)
        if native.shape != image.shape[:2] or not np.array_equal(original, image):
            raise ValueError(f'BRIA mask for {name} needs mapping to the undistorted RGB grid')
        size = (depth.shape[1], depth.shape[0])
        images.append(cv2.resize(image, size, interpolation=cv2.INTER_AREA))
        seeds.append(cv2.resize(native, size, interpolation=cv2.INTER_AREA) == 0)
        prepared_masks.append(cv2.resize(prepared, size, interpolation=cv2.INTER_NEAREST) > 0)
        angles.append(capture_angles[name])

    evidence = background_evidence(images, seeds, angles)
    projections = [entry[3] for entry in entries.values()]
    views = list(zip(angles, projections, evidence, strict=True))
    return entries, views, seeds, prepared_masks


def prepare_rgb_fusion(project, source, output):
    entries, views, seeds, prepared_masks = load_rgb_fusion_inputs(project, source)
    output.mkdir(parents=True)
    for folder in ('dense', 'openmvs_masks'):
        (output / folder).symlink_to((source / folder).resolve(), target_is_directory=True)
    for filename in ('split.json', 'model_colmap.mvs', 'turntable_neighbors.txt'):
        shutil.copyfile(source / filename, output / filename)

    report = {}
    for (name, (filename, raw, depth, _)), view, seed, prepared in zip(
            entries.items(), views, seeds, prepared_masks, strict=True):
        angle, _, background = view
        filtered = filter_depth_map(raw, angle, views)
        (output / filename).write_bytes(filtered)
        _, new_depth, *_ = _depth_map(filtered)
        valid = np.isfinite(depth) & (depth > 0)
        report[name] = {
            'rgb_background_pixels': int(np.count_nonzero(background)),
            'rgb_background_in_mvs_foreground': int(np.count_nonzero(background & prepared)),
            'bria_background_in_mvs_foreground': int(np.count_nonzero(seed & prepared)),
            'depth_samples': int(np.count_nonzero(valid)),
            'removed_samples': int(np.count_nonzero(valid & (new_depth == 0))),
        }
    (output / 'rgb-evidence.json').write_text(json.dumps(report, indent=2) + '\n')
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    report = prepare_rgb_fusion(args.project, args.source, args.output)
    removed = sum(frame['removed_samples'] for frame in report.values())
    print(f'{len(report)} input depth maps, {removed} samples rejected by RGB free space')


if __name__ == '__main__':
    main()
