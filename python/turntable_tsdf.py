"""Combine confirmed turntable depths in a narrow-band signed distance field."""

import argparse
from collections import defaultdict
import json
import math
from pathlib import Path

import numpy as np
from scipy.ndimage import maximum_filter, minimum_filter

from turntable_free_space import (
    SECTOR_COUNT, _depth_map, _project_pixels, _sector_bit, _separated_support, load_depth_inputs,
)
from turntable_mesh_free_space import _read_triangle_ply
from turntable_pcl_mesh import _write_mesh


CUBE_EDGES = tuple((corner, corner | axis) for axis in (1, 2, 4)
                   for corner in range(8) if not corner & axis)


def _accumulate_depth_band(points, views, truncation):
    sectors = defaultdict(list)
    for angle, projection, depth in views:
        sectors[_sector_bit(angle)].append((projection, depth))

    total = np.zeros(len(points), dtype=np.float32)
    votes = np.zeros(len(points), dtype=np.uint16)
    positive_votes = np.zeros(len(points), dtype=np.uint16)
    sectors_observed = np.zeros(len(points), dtype=np.uint8)
    for bit, cameras in sectors.items():
        residuals = np.zeros(len(points), dtype=np.float32)
        count = np.zeros(len(points), dtype=np.int32)
        for projection, depth in cameras:
            indices, x, y, z = _project_pixels(points, projection, depth.shape)
            sample = depth[y, x]
            residual = sample - z
            observed = (sample > 0) & (np.abs(residual) <= truncation)
            voxels = indices[observed]
            residuals[voxels] += residual[observed]
            count[voxels] += 1
        supported = count > 0
        total[supported] += residuals[supported] / count[supported]
        votes[supported] |= bit
        positive_votes[residuals > 0] |= bit
        sectors_observed[supported] += 1
    np.divide(total, sectors_observed, where=sectors_observed > 0, out=total)
    return total, votes, positive_votes


def fuse_depth_band(points, views, truncation):
    """Average camera-Z residuals in each sector, then average the observed sectors."""
    values, votes, _ = _accumulate_depth_band(points, views, truncation)
    return values, _separated_support(votes)


def _simple_crossing_patterns():
    face_edges = [[edge for edge, (a, b) in enumerate(CUBE_EDGES) if (a & axis) == (b & axis) == side]
                  for axis in (1, 2, 4) for side in (0, axis)]
    simple = np.zeros(256, dtype=bool)
    for pattern in range(1, 255):
        edges = {index for index, (a, b) in enumerate(CUBE_EDGES)
                 if bool(pattern & (1 << a)) != bool(pattern & (1 << b))}
        intersections = [edges.intersection(face) for face in face_edges]
        if any(len(face) == 4 for face in intersections):
            continue
        connected = {min(edges)}
        for _ in edges:
            for face in intersections:
                if connected & face:
                    connected |= face
        simple[pattern] = connected == edges
    return simple


def recoverable_crossing_cells(field, sectors, positive_votes, *, cell_consensus=False, diagnostics=None):
    """Recover observed cells whose surface edges have corroborated sign changes."""
    separated = _separated_support(np.arange(1 << SECTOR_COUNT, dtype=np.uint16))
    observed = minimum_filter(sectors != 0, size=2, mode='constant', cval=0)
    strict = minimum_filter(separated[sectors], size=2, mode='constant', cval=0)
    upper = np.nonzero(observed & ~strict)
    recovered = np.zeros(field.shape, dtype=bool)
    if not len(upper[0]):
        return recovered

    # Marching Cubes tests the mask at the upper corner of each unit cell.
    corners = [tuple(index + delta - 1 for index, delta in zip(upper, offset, strict=True))
               for offset in np.ndindex(2, 2, 2)]
    signs = [field[corner] > 0 for corner in corners]
    observed_sectors = [sectors[corner] for corner in corners]
    positive_sectors = [positive_votes[corner] for corner in corners]
    crosses = np.zeros(len(upper[0]), dtype=bool)
    edges_share_pairs = np.ones_like(crosses)
    edges_confirmed = np.ones_like(crosses)
    confirming_sectors = np.zeros(len(crosses), dtype=np.uint16)
    for first, second in CUBE_EDGES:
        crossing = signs[first] != signs[second]
        shared = observed_sectors[first] & observed_sectors[second]
        oriented = np.where(signs[first],
                            positive_sectors[first] & ~positive_sectors[second],
                            positive_sectors[second] & ~positive_sectors[first]) & shared
        crosses |= crossing
        edges_share_pairs &= ~crossing | separated[shared]
        edges_confirmed &= ~crossing | (oriented != 0)
        confirming_sectors[crossing] |= oriented[crossing]
    accepted = edges_share_pairs & edges_confirmed
    if cell_consensus:
        patterns = np.zeros(len(crosses), dtype=np.uint8)
        for index, sign in enumerate(signs):
            patterns[sign] |= 1 << index
        accepted |= _simple_crossing_patterns()[patterns] & edges_confirmed & separated[confirming_sectors]
    recovered[upper] = crosses & accepted
    if diagnostics is not None:
        observed_sign = np.where(field > 0, np.int8(1), np.int8(-1))
        observed_sign[sectors == 0] = 0
        has_positive = maximum_filter(observed_sign, size=2, mode='constant', cval=0) > 0
        has_negative = minimum_filter(observed_sign, size=2, mode='constant', cval=0) < 0
        diagnostics.update(
            mixed_sign_cells_with_unknown_corners=int((has_positive & has_negative & ~observed).sum()),
            fully_observed_boundary_crossings=int(crosses.sum()),
            crossings_lacking_shared_pairs=int((crosses & ~edges_share_pairs).sum()),
            paired_crossings_lacking_sign_evidence=int((crosses & edges_share_pairs & ~edges_confirmed).sum()),
        )
    return recovered


def extract_observed_surface(field, observed, origin, voxel, *, extra_cells=None):
    """Extract the zero surface only from cells with observed depth at all eight corners."""
    from skimage.measure import marching_cubes

    # The Marching Cubes mask is tested at each cell's upper corner.
    cells = minimum_filter(observed, size=2, mode='constant', cval=0)
    if extra_cells is not None:
        cells |= extra_cells
    vertices, faces, _, _ = marching_cubes(field, level=0, mask=cells, allow_degenerate=False)
    return vertices * voxel + origin, faces


def _confirmed_views(source, mesh, report):
    entries, angles = load_depth_inputs(source)
    counts = json.loads(report.read_text())['faces_per_view']
    _, properties, faces = _read_triangle_ply(mesh)
    xyz = np.column_stack([properties[axis] for axis in 'xyz'])
    if (counts.keys() != entries.keys() or any(type(count) is not int or count < 0 for count in counts.values())
            or sum(counts.values()) != len(faces)):
        raise ValueError('The mesh report must describe the training maps and all mesh faces')

    views = []
    first = 0
    for name, count in counts.items():
        used = np.unique(faces[first:first + count])
        first += count
        if not count:
            continue
        _, raw, stored, projection = entries[name]
        _, _, scale, *_ = _depth_map(raw)
        depth = stored.astype(np.float32) * scale
        indices, x, y, z = _project_pixels(xyz[used], projection, depth.shape)
        samples = depth[y, x]
        if len(indices) != len(used) or not np.all(np.isclose(samples, z, rtol=1e-5, atol=0)):
            raise ValueError(f'Mesh vertices for {name} must come from its original depth pixels')
        mask = np.zeros_like(depth)
        mask[y, x] = samples
        views.append((angles[name], projection, mask))
    return xyz, views


def _validate_output(output, voxel, truncation):
    if output.exists():
        raise FileExistsError(output)
    if not math.isfinite(voxel) or not math.isfinite(truncation) or not 0 < voxel <= truncation:
        raise ValueError('Expected a positive voxel size and truncation at least one voxel wide')


def reconstruct(source, mesh, report, output, voxel, truncation, *, recover_boundary=None):
    _validate_output(output, voxel, truncation)
    seeds, views = _confirmed_views(source, mesh, report)
    return reconstruct_from_views(seeds, views, output, voxel, truncation,
                                  recover_boundary=recover_boundary)


def reconstruct_from_views(seeds, views, output, voxel, truncation, *, recover_boundary=None):
    """Fuse explicit training views while keeping the seed-defined integration grid."""
    _validate_output(output, voxel, truncation)
    if not len(seeds) or not views:
        raise ValueError('Need a nonempty mesh and its confirmed source depths')
    radius = math.ceil(truncation / voxel) + 1
    origin = (np.floor(seeds.min(axis=0) / voxel) - radius) * voxel
    seed_cells = np.rint((seeds - origin) / voxel).astype(np.int32)
    shape = tuple(seed_cells.max(axis=0) + radius + 1)
    occupied = np.zeros(shape, dtype=bool)
    occupied[tuple(seed_cells.T)] = True
    active = np.nonzero(maximum_filter(occupied, size=2 * radius + 1, mode='constant', cval=0))
    points = np.column_stack(active).astype(np.float32) * voxel + origin
    values, votes, positive_votes = _accumulate_depth_band(points, views, truncation)
    known = _separated_support(votes)
    field = np.zeros(shape, dtype=np.float32)
    observed = np.zeros(shape, dtype=bool)
    field[active] = values
    observed[active] = known
    extra = None
    diagnostics = {}
    if recover_boundary == 'observed':
        observed[active] = votes != 0
    elif recover_boundary:
        sectors = np.zeros(shape, dtype=np.uint16)
        positive = np.zeros(shape, dtype=np.uint16)
        sectors[active], positive[active] = votes, positive_votes
        extra = recoverable_crossing_cells(field, sectors, positive,
                                           cell_consensus=recover_boundary == 'cell', diagnostics=diagnostics)
    vertices, faces = extract_observed_surface(field, observed, origin, voxel, extra_cells=extra)
    _write_mesh(output, vertices, faces)
    result = {'views': len(views), 'grid': [int(size) for size in shape], 'voxel': voxel, 'band': truncation,
              'active': len(points), 'observed': int(known.sum()), 'vertices': len(vertices), 'faces': len(faces)}
    if extra is not None:
        result['recovered_cells'] = int(extra.sum())
        result['boundary'] = diagnostics
    if recover_boundary:
        result['boundary_mode'] = recover_boundary
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='the RGB-filtered training depth workspace')
    parser.add_argument('mesh', type=Path, help='the corresponding confirmed PCL triangle mesh')
    parser.add_argument('report', type=Path, help='JSON report from turntable_pcl_mesh.py')
    parser.add_argument('output', type=Path, help='fresh binary PLY to write')
    parser.add_argument('--voxel', type=float, required=True, help='voxel size in scene units')
    parser.add_argument('--truncation', type=float, required=True, help='half-width of the depth band in scene units')
    parser.add_argument('--recover-boundary', nargs='?', const='edge', choices=('edge', 'cell', 'observed'),
                        help='allow additional cells with edge consensus, cell consensus, or observed corners')
    args = parser.parse_args()
    print(json.dumps(reconstruct(args.source, args.mesh, args.report, args.output,
                                 args.voxel, args.truncation, recover_boundary=args.recover_boundary), indent=2))


if __name__ == '__main__':
    main()
