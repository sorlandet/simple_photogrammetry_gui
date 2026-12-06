"""Ablate the return of faces originally discarded as small TSDF components."""

import argparse
import json
from pathlib import Path

import numpy as np

from comparison_transfer import probe_rows, reprojected_tracks
from cross_sector_patch import validate_holdout
from mask_trim import MIN_COMPONENT_AREA
from score_edges import baseline_pairs, edge_coverage
from score_mesh import read_mesh, score
from turntable_mesh_components import components_with_areas, filter_components
from turntable_mesh_free_space import _read_triangle_ply, write_face_subset
from turntable_spoke_symmetry import load_cameras


def reject_previously_culled_faces(baseline_vertices, baseline_faces, protected_vertices, protected_faces, min_area):
    """Find exact old island triangles, not neighboring faces or new connectivity."""
    labels, areas = components_with_areas(baseline_vertices, baseline_faces)
    old_faces = baseline_faces[areas[labels] < min_area]
    if not len(old_faces):
        return np.zeros(len(protected_faces), dtype=bool)
    corners = baseline_vertices[old_faces.ravel()]
    _, ids = np.unique(np.vstack((corners, protected_vertices)), axis=0, return_inverse=True)

    def keys(faces):
        ordered = np.ascontiguousarray(np.sort(faces, axis=1))
        return ordered.view(np.dtype((np.void, ordered.dtype.itemsize * 3))).ravel()

    old_keys = keys(ids[:len(corners)].reshape(-1, 3))
    new_keys = keys(ids[len(corners):][protected_faces])
    return np.isin(new_keys, old_keys)


def evaluate(project, split_path, baseline, baseline_trimmed, protected, protected_trimmed,
             annotations, tracks, output, edge_labels=None, restoration_control=None):
    labels, split, tracks = (json.loads(p.read_text()) for p in (annotations, split_path, tracks))
    validate_holdout(split, labels['frames'])
    cameras = load_cameras(project / 'temp/dense/sparse', labels['size'])
    references, probe_stats = reprojected_tracks(tracks, cameras, set(split['held_out']))
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges['size'] != labels['size'] or not edges['frames'].keys() <= labels['frames'].keys()):
        raise ValueError('Edge labels must match the held-out frames and image grid')
    control = json.loads(restoration_control.read_text()) if restoration_control else None
    if control and control['trace_frame'] not in labels['frames']:
        raise ValueError('Restoration control must be an annotated held-out frame')

    output.mkdir(parents=True)
    base_xyz, base_faces = read_mesh(baseline_trimmed)
    header, props, faces = _read_triangle_ply(protected_trimmed)
    xyz = np.column_stack([props[key] for key in 'xyz'])
    reject = reject_previously_culled_faces(base_xyz, base_faces, xyz, faces, MIN_COMPONENT_AREA)
    trimmed, cleaned = output / 'no-old-islands-trimmed.ply', output / 'no-old-islands.ply'
    write_face_subset(trimmed, header, props, faces[~reject])
    components = filter_components(trimmed, cleaned, min_area=MIN_COMPONENT_AREA)

    raster = output / 'raster'
    raster.mkdir()
    variants = {'baseline': baseline, 'protected': protected, 'no_old_islands': cleaned}
    report = score(project, split, labels, references, variants, raster)
    edge_rows = edge_coverage(project, edges, raster, variants) if edges else None
    depth = baseline_pairs(split, references, raster, variants)
    for name, row in report['variants'].items():
        row['paired_depth_against_baseline'] = depth[name]
        if edge_rows:
            per_frame = edge_rows[name]
            row['edges'] = {key: sum(f[key] for f in per_frame.values()) for key in next(iter(per_frame.values()))}
        if control:
            z = np.load(raster / f"{name}-{Path(control['trace_frame']).stem}.npy")
            affected = [hit for hit in control['upstream_trace'] if hit['rejected_by_mixed_trim']]
            x, y = np.asarray([hit['xy'] for hit in affected], dtype=np.intp).reshape(-1, 2).T
            reference = [hit['stages']['observed_tsdf']['camera_z'] for hit in affected]
            row['restored_near_hits'] = int((np.abs(z[y, x] - reference) <= .02).sum())
    before, after = probe_rows(raster, references), probe_rows(raster, references, candidate='no_old_islands')
    report.update(probes=[dict(a, no_old_islands_depth=b['protected_depth'],
                               no_old_islands_error=b['protected_signed_error']) for a, b in zip(before, after, strict=True)],
                  reference_tracks=probe_stats, newly_rejected_faces=int(reject.sum()), cleanup=components)
    (output / 'report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'split_path', 'baseline', 'baseline_trimmed', 'protected', 'protected_trimmed',
                'annotations', 'tracks', 'output'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--edge-labels', type=Path)
    parser.add_argument('--restoration-control', type=Path)
    evaluate(**vars(parser.parse_args()))
