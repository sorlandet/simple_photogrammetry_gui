"""Filter edge-connected triangle mesh components by surface area."""

import argparse
import json
import math
from pathlib import Path

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components

from turntable_mesh_free_space import _read_triangle_ply, write_face_subset


def components_with_areas(vertices, faces):
    """Group faces that share a full edge and measure each component's 3D area."""
    if not len(faces):
        return np.empty(0, dtype=np.int32), np.empty(0, dtype=np.float64)
    next_corner = faces[:, [1, 2, 0]]
    low = np.minimum(faces, next_corner).astype(np.int64)
    high = np.maximum(faces, next_corner)
    edges = (low * len(vertices) + high).ravel()
    order = np.argsort(edges, kind='stable')
    ordered_edges = edges[order]
    shared = ordered_edges[:-1] == ordered_edges[1:]
    shared &= ~(low == high).ravel()[order[:-1]]
    left = order[:-1][shared] // 3
    right = order[1:][shared] // 3
    adjacency = coo_matrix((np.ones(len(left), dtype=bool), (left, right)),
                           shape=(len(faces), len(faces)))
    count, labels = connected_components(adjacency, directed=False)

    xyz = np.asarray(vertices, dtype=np.float64)
    origin = xyz[faces[:, 0]]
    normals = np.cross(xyz[faces[:, 1]] - origin, xyz[faces[:, 2]] - origin)
    face_areas = .5 * np.linalg.norm(normals, axis=1)
    return labels, np.bincount(labels, weights=face_areas, minlength=count)


def filter_components(source, output, *, min_area=None):
    """Keep components above the area cutoff, or keep the largest when omitted."""
    if output.exists():
        raise FileExistsError(output)
    if min_area is not None and (not math.isfinite(min_area) or min_area < 0):
        raise ValueError('The minimum surface area must be finite and nonnegative')
    header, vertices, faces = _read_triangle_ply(source)
    xyz = np.column_stack([vertices[axis] for axis in 'xyz'])
    labels, areas = components_with_areas(xyz, faces)
    if not len(areas):
        raise ValueError('Need a mesh with at least one face')
    keep = areas >= min_area if min_area is not None else np.arange(len(areas)) == np.argmax(areas)
    surviving = faces[keep[labels]]
    if not len(surviving):
        raise ValueError('No mesh component meets the minimum surface area')
    vertex_count = write_face_subset(output, header, vertices, surviving)
    return {'source_faces': len(faces), 'components': len(areas), 'surface_area': float(areas.sum()),
            'remaining_faces': len(surviving), 'remaining_vertices': vertex_count,
            'remaining_components': int(keep.sum()), 'remaining_area': float(areas[keep].sum())}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='binary triangle PLY')
    parser.add_argument('output', type=Path, help='fresh binary PLY to write')
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--min-area', type=float, help='minimum component surface area in squared scene units')
    mode.add_argument('--largest', action='store_true', help='keep the component with the greatest surface area')
    args = parser.parse_args()
    print(json.dumps(filter_components(args.source, args.output, min_area=args.min_area), indent=2))


if __name__ == '__main__':
    main()
