"""Clip meshed surfaces contradicted by separated RGB-confirmed background views."""

import argparse
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import tempfile

import cv2
import numpy as np
from scipy.spatial import cKDTree

from turntable_free_space import (
    _confidence_map, _depth_map, _project_pixels, _sector_bit, _separated_support,
    load_depth_inputs, load_rgb_fusion_inputs,
)
from turntable_holdout import _read_cloud


def _points_in_free_space(points, projection, limits):
    indices, x, y, z = _project_pixels(points, projection, limits.shape)
    hits = np.zeros(len(points), dtype=bool)
    hits[indices] = z < limits[y, x]
    return hits


def view_depth_space_faces(vertices, faces, projection, limits):
    """Return the triangle indices whose corners, midpoints and center vote for removal."""
    vertex_hits = _points_in_free_space(vertices, projection, limits)
    candidates = np.flatnonzero(np.all(vertex_hits[faces], axis=1))
    if not len(candidates):
        return candidates
    points = vertices[faces[candidates]]
    middle = (points + points[:, [1, 2, 0]]) * .5
    centers = points.mean(axis=1, keepdims=True)
    samples = np.concatenate((middle, centers), axis=1)
    confirmed = _points_in_free_space(samples.reshape(-1, 3), projection, limits)
    return candidates[confirmed.reshape(-1, 4).all(axis=1)]


def free_space_votes(vertices, faces, views):
    """Return the angular sectors with a clear-space vote for each face."""
    votes = np.zeros(len(faces), dtype=np.uint16)
    if not len(faces):
        return votes
    for angle, projection, limits in views:
        votes[view_depth_space_faces(vertices, faces, projection, limits)] |= _sector_bit(angle)
    return votes


def depth_space_faces(vertices, faces, views):
    """Require all triangle probes to lie within clear rays in two separated views."""
    return _separated_support(free_space_votes(vertices, faces, views))


def rgb_space_limits(views, *, margin=0):
    """A confirmed background ray is clear after guarding its image-space boundary."""
    if not isinstance(margin, int) or margin < 0:
        raise ValueError('Expected a nonnegative whole-pixel background margin')
    width = 3 + 2 * margin
    core = np.ones((width, width), dtype=np.uint8)
    for angle, projection, mask in views:
        interior = cv2.erode(mask.astype(np.uint8), core, borderType=cv2.BORDER_CONSTANT, borderValue=0)
        yield angle, projection, np.where(interior, np.inf, 0)


def contradicted_faces(vertices, faces, views):
    return depth_space_faces(vertices, faces, rgb_space_limits(views))


def _coherent_depth_limit(depth):
    observed = np.where((depth > 0) & np.isfinite(depth), depth, 0).astype(np.float32)
    kernel = np.ones((3, 3), dtype=np.uint8)
    near = cv2.erode(observed, kernel, borderType=cv2.BORDER_CONSTANT, borderValue=0)
    far = cv2.dilate(observed, kernel)
    coherent = (near > 0) & ((far - near) <= .01 * near)
    return np.where(coherent, near / 1.02, 0)


def _patch_confidence(confidence):
    confidence = np.where(np.isfinite(confidence), confidence, 0).astype(np.float32)
    return cv2.erode(confidence, np.ones((3, 3), dtype=np.uint8),
                     borderType=cv2.BORDER_CONSTANT, borderValue=0)


def depth_space_limit(depth, confidence):
    """Keep clear space up to the closest confident depth in a coherent 3×3 patch."""
    return np.where(_patch_confidence(confidence) >= .65, _coherent_depth_limit(depth), 0)


def matched_depth_space_limits(depth, raw_confidence, calibrated_confidence):
    """Compare raw and calibrated patch ranks at the same per-view budget."""
    limits = _coherent_depth_limit(depth)
    raw = _patch_confidence(raw_confidence).ravel()
    calibrated = _patch_confidence(calibrated_confidence).ravel()
    coherent = limits.ravel() > 0
    raw_eligible = np.flatnonzero(coherent & (raw >= .65))
    calibrated_eligible = np.flatnonzero(coherent & (calibrated >= .07))
    budget = min(len(raw_eligible), len(calibrated_eligible))
    if len(raw_eligible) > budget:
        rank = np.argsort(-raw[raw_eligible], kind='stable')
        raw_eligible = raw_eligible[rank[:budget]]
    if len(calibrated_eligible) > budget:
        # Prefer the raw score for tied calibrated patches to avoid spatial tie bias.
        rank = np.lexsort((-raw[calibrated_eligible], -calibrated[calibrated_eligible]))
        calibrated_eligible = calibrated_eligible[rank[:budget]]
    raw_limits, calibrated_limits = np.zeros_like(limits), np.zeros_like(limits)
    raw_limits.ravel()[raw_eligible] = limits.ravel()[raw_eligible]
    calibrated_limits.ravel()[calibrated_eligible] = limits.ravel()[calibrated_eligible]
    return raw_limits, calibrated_limits


def _scaled_map_channels(raw, depth):
    _, _, scale, *_ = _depth_map(raw)
    confidence = _confidence_map(raw, depth).astype(np.float32)
    if raw[:2] == b'D2':
        confidence *= struct.unpack_from('<f', raw, 28)[0] / 255
    return depth.astype(np.float32) * scale, confidence


def pcl_guard_depth_limits(depth, limits, executable, radius):
    """Suppress free-space votes near the far side of a PCL depth discontinuity."""
    height, width = depth.shape
    helper = executable.resolve()
    result = subprocess.run(
        [str(helper), str(width), str(height)],
        input=np.asarray(depth, dtype=np.float32).tobytes(),
        capture_output=True,
    )
    if result.returncode:
        error = result.stderr.decode(errors='replace').strip()
        raise RuntimeError(f'{helper.name} failed ({result.returncode}): {error}')
    if len(result.stdout) != depth.size:
        raise ValueError(f'{helper.name} did not return one edge label per depth pixel')
    occluded = np.frombuffer(result.stdout, dtype=np.uint8).reshape(depth.shape)
    kernel = np.ones((2 * radius + 1, 2 * radius + 1), dtype=np.uint8)
    return np.where(cv2.dilate(occluded, kernel) != 0, 0, limits)


def _load_depth_space_views(source, reference=None, *, rank_raw=False,
                            pcl_depth_edges=None, pcl_edge_radius=1):
    entries, angles = load_depth_inputs(source)
    if reference is not None:
        raw_entries, raw_angles = load_depth_inputs(reference)
        if entries.keys() != raw_entries.keys() or raw_angles != angles:
            raise ValueError('Raw and calibrated depth maps must use the same views and angles')
    for name, (_, raw, depth, projection) in entries.items():
        measured, confidence = _scaled_map_channels(raw, depth)
        if reference is None:
            limits = depth_space_limit(measured, confidence)
        else:
            _, original, original_depth, original_projection = raw_entries[name]
            raw_measured, raw_confidence = _scaled_map_channels(original, original_depth)
            if not (raw[2] & 16 and not original[2] & 16 and
                    np.array_equal(measured, raw_measured) and np.array_equal(projection, original_projection)):
                raise ValueError(f'Expected the same depth and camera with raw and calibrated confidence: {name}')
            raw_limits, calibrated_limits = matched_depth_space_limits(measured, raw_confidence, confidence)
            limits = raw_limits if rank_raw else calibrated_limits
        if pcl_depth_edges is not None:
            limits = pcl_guard_depth_limits(measured, limits, pcl_depth_edges, pcl_edge_radius)
        yield angles[name], projection, limits


def unsupported_faces(vertices, faces, points):
    """Check that at least one corner lies within the local cloud sampling radius."""
    if len(points) < 2:
        raise ValueError('The Dense cloud needs at least two points to measure spacing')
    tree = cKDTree(points)
    spacing, _ = tree.query(points, k=[min(7, len(points))])
    spacing = spacing[:, 0]
    positive = spacing[spacing > 0]
    if not len(positive):
        raise ValueError('The Dense cloud must contain spatially distinct points')
    distance, nearest = tree.query(vertices)
    local = spacing[nearest]
    unsupported = distance > 1.5 * np.where(local > 0, local, np.median(positive))
    return np.all(unsupported[faces], axis=1)


def _read_triangle_ply(path):
    types = {b'float': '<f4', b'float32': '<f4', b'uchar': 'u1', b'uint8': 'u1'}
    with path.open('rb') as source:
        header = []
        vertex_fields = []
        elements = {}
        face_layout = []
        element = None
        for line in iter(source.readline, b''):
            header.append(line)
            parts = line.split()
            if parts == [b'end_header']:
                break
            if parts[:1] == [b'element']:
                _, element, count = parts
                elements[element] = int(count)
            if parts[:1] == [b'property']:
                if element == b'vertex':
                    _, kind, name = parts
                    vertex_fields.append((name.decode('ascii'), types[kind]))
                elif element == b'face':
                    face_layout.append(parts[1:])
        if (b'format binary_little_endian 1.0\n' not in header or
                header[-1:] != [b'end_header\n'] or list(elements) != [b'vertex', b'face'] or
                face_layout != [[b'list', b'int', b'int', b'vertex_indices']]):
            raise ValueError(f'Expected a binary Poisson or SurfaceTrimmer triangle PLY: {path}')
        vertices = np.fromfile(source, dtype=vertex_fields, count=elements[b'vertex'])
        face_data = np.fromfile(source, dtype='<i4', count=4 * elements[b'face']).reshape(-1, 4)
        faces = face_data[:, 1:]
        if (len(vertices) != elements[b'vertex'] or len(faces) != elements[b'face'] or
                np.any(face_data[:, 0] != 3) or np.any(faces < 0) or np.any(faces >= len(vertices)) or
                source.read(1)):
            raise ValueError(f'Expected complete triangle PLY records: {path}')
    return b''.join(header), vertices, faces


def write_face_subset(target, header, vertices, surviving):
    """Write a new PLY with the surviving triangles and their original vertex properties."""
    vertex_indices, mapped = np.unique(surviving.ravel(), return_inverse=True)
    data = np.full((len(surviving), 4), 3, dtype='<i4')
    data[:, 1:] = mapped.reshape(-1, 3)
    header = re.sub(rb'(?m)^element vertex \d+$', f'element vertex {len(vertex_indices)}'.encode(), header)
    header = re.sub(rb'(?m)^element face \d+$', f'element face {len(surviving)}'.encode(), header)
    descriptor, temporary = tempfile.mkstemp(dir=target.parent, prefix=f'.{target.name}.')
    try:
        with os.fdopen(descriptor, 'wb') as output:
            output.write(header)
            vertices[vertex_indices].tofile(output)
            data.tofile(output)
        os.link(temporary, target)
    finally:
        os.unlink(temporary)
    return len(vertex_indices)


def trim_ply(source, target, views, *, cloud=None, depth_views=(), combine_free_space=False,
             bria_views=None, bria_margin=0, depth_gap=.02):
    if not np.isfinite(depth_gap) or depth_gap < .02:
        raise ValueError('Use a coherent depth gap of at least 0.02')
    header, vertices, faces = _read_triangle_ply(source)
    xyz = np.column_stack([vertices[axis] for axis in 'xyz']).astype(np.float32, copy=False)
    rgb_votes = free_space_votes(xyz, faces, rgb_space_limits(views))
    if depth_gap != .02:
        depth_views = ((angle, projection, limits * (1.02 / (1 + depth_gap)))
                       for angle, projection, limits in depth_views)
    depth_votes = free_space_votes(xyz, faces, depth_views)
    contradicted = _separated_support(rgb_votes)
    unsupported = unsupported_faces(xyz, faces, cloud) if cloud is not None else np.zeros_like(contradicted)
    depth_contradicted = _separated_support(depth_votes)
    rejected = contradicted | unsupported | depth_contradicted
    if combine_free_space:
        # One vote per sector even when RGB and depth both support removal.
        mixed = _separated_support(rgb_votes | depth_votes) & ~(contradicted | depth_contradicted)
        rejected |= mixed
    if bria_views is not None:
        # A BRIA vote is correlated with the RGB seeds. It never completes a
        # mixed pair, and both of its own views must clear the margin.
        surviving_ids = np.flatnonzero(~rejected)
        bits = free_space_votes(xyz, faces[surviving_ids], rgb_space_limits(bria_views, margin=bria_margin))
        extra = _separated_support(bits)
        rejected[surviving_ids[extra]] = True
    surviving = faces[~rejected]
    vertex_count = write_face_subset(target, header, vertices, surviving)
    report = {'source_faces': len(faces), 'removed_faces': int(rejected.sum()),
              'rgb_contradicted_faces': int(contradicted.sum()),
              'unsupported_cloud_faces': int(unsupported.sum()),
              'depth_contradicted_faces': int(depth_contradicted.sum()),
              'remaining_faces': len(surviving), 'remaining_vertices': vertex_count}
    if combine_free_space:
        report['mixed_contradicted_faces'] = int(mixed.sum())
    if bria_views is not None:
        report['bria_contradicted_faces'] = int(extra.sum())
        report['bria_margin_px'] = bria_margin
    if depth_gap != .02:
        report['depth_gap'] = depth_gap
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('project', 'source', 'mesh', 'output'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--dense-cloud', type=Path, help='also trim faces with no nearby Dense points')
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--depth-space-only', action='store_true',
                       help='use only clear space in front of reliable saved depth patches')
    modes.add_argument('--combine-free-space', action='store_true',
                       help='corroborate RGB background and coherent depth across separated sectors')
    parser.add_argument('--match-raw-confidence', type=Path,
                        help='compare this raw workspace at an equal patch budget with the calibrated source')
    parser.add_argument('--raw-at-matched-budget', action='store_true',
                        help='rank by raw confidence within the shared patch budget')
    parser.add_argument('--pcl-depth-edges', type=Path,
                        help='use this pcl_depth_edges helper to protect depth discontinuities')
    parser.add_argument('--pcl-edge-radius', type=int,
                        help='guard radius around a PCL edge, in depth-map pixels (default 1)')
    args = parser.parse_args()
    if args.raw_at_matched_budget and not args.match_raw_confidence:
        parser.error('--raw-at-matched-budget requires --match-raw-confidence')
    use_depth = args.depth_space_only or args.combine_free_space
    if args.pcl_depth_edges and not use_depth:
        parser.error('--pcl-depth-edges requires a mode with depth evidence')
    if args.match_raw_confidence and not use_depth:
        parser.error('--match-raw-confidence requires a mode with depth evidence')
    radius = 1
    if args.pcl_edge_radius is not None:
        if not args.pcl_depth_edges or args.pcl_edge_radius < 0:
            parser.error('--pcl-edge-radius requires --pcl-depth-edges and a nonnegative radius')
        radius = args.pcl_edge_radius
    if args.depth_space_only and args.dense_cloud:
        parser.error('--dense-cloud cannot be used with --depth-space-only')
    if use_depth:
        depth_views = _load_depth_space_views(args.source, args.match_raw_confidence,
                                              rank_raw=args.raw_at_matched_budget,
                                              pcl_depth_edges=args.pcl_depth_edges, pcl_edge_radius=radius)
    else:
        depth_views = ()
    views = ()
    if not args.depth_space_only:
        _, views, _, _ = load_rgb_fusion_inputs(args.project, args.match_raw_confidence or args.source)
    points = _read_cloud(args.dense_cloud) if args.dense_cloud else None
    report = trim_ply(args.mesh, args.output, views, cloud=points, depth_views=depth_views,
                      combine_free_space=args.combine_free_space)
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
