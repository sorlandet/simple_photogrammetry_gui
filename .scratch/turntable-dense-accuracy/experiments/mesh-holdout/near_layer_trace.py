"""Trace newly visible foreground faces to the identical observed TSDF triangles."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from depth_vote_trace import depth_vote_samples
from opening_rays import unproject_hits
from protect_trim import surface_votes
from score_mesh import raster_depth, read_mesh
from turntable_free_space import _sector_bit, _separated_support, load_rgb_fusion_inputs
from turntable_mesh_components import components_with_areas
from turntable_mesh_free_space import (_load_depth_space_views, _scaled_map_channels,
                                       free_space_votes, rgb_space_limits)
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _confirmed_views


GRID = (640, 360)


def matching_face_ids(vertices, faces, triangle):
    if np.unique(triangle, axis=0).shape != (3, 3):
        raise ValueError('Expected a nondegenerate triangle with three distinct vertices')
    candidate = np.ones(len(faces), dtype=bool)
    for corner in triangle:
        matches = (vertices == corner).all(axis=1)
        candidate &= matches[faces].any(axis=1)
    return np.flatnonzero(candidate)


def source_face_id(vertices, faces, triangle):
    """Match all three original float coordinates despite compacted PLY indices."""
    matches = matching_face_ids(vertices, faces, triangle)
    if len(matches) != 1:
        raise ValueError(f'Expected one geometrically identical observed face, found {len(matches)}')
    return int(matches[0])


def component_evidence(vertices, faces, triangles):
    matches = [matching_face_ids(vertices, faces, triangle) for triangle in triangles]
    if any(len(matches_for_face) > 1 for matches_for_face in matches):
        raise ValueError('Cannot assign a duplicated triangle to a component')
    labels, areas = components_with_areas(vertices, faces)
    sizes = np.bincount(labels, minlength=len(areas))
    rows = []
    for hit in matches:
        if not len(hit):
            rows.append(None)
            continue
        component = labels[hit[0]]
        rows.append({'area': float(areas[component]), 'faces': int(sizes[component])})
    return rows


def add_components(report, observed, baseline_trimmed, protected_trimmed):
    source, faces = read_mesh(observed)
    triangles = source[faces[[row['face_id'] for row in report['rays']]]]
    for key, mesh in (('baseline_pre_component', baseline_trimmed), ('protected_pre_component', protected_trimmed)):
        vertices, tris = read_mesh(mesh)
        for row, component in zip(report['rays'], component_evidence(vertices, tris, triangles), strict=True):
            row[key] = component
    return report


def select_frame_rays(report, *, restored=False):
    """Choose changed tracked probes or the frozen near-layer recovery control."""
    if restored:
        return report['trace_frame'], [
            {'xy': row['xy'], 'reference_depth': row['stages']['observed_tsdf']['camera_z'],
             'reference_face_id': row['observed_face_id']}
            for row in report['upstream_trace'] if row['rejected_by_mixed_trim']
        ]
    selected = []
    for row in report['probes']:
        if row['frame'] != 'frame_0012.png' or row['baseline_depth'] is None or row['protected_depth'] is None:
            continue
        if row['protected_depth'] < row['baseline_depth'] - .02:
            selected.append(row)
    return 'frame_0012.png', selected


def projected_pixel(camera, xyz):
    r, t, k = camera
    uvz = k @ (r @ xyz + t)
    return uvz[:2] / uvz[2] if uvz[2] > 0 else None


def trace(project, run, baseline, protected, reference, tracks, edge_helper, restored=False,
          baseline_trimmed=None, protected_trimmed=None):
    frame, rays = select_frame_rays(json.loads(reference.read_text()), restored=restored)
    views_split = json.loads((run / 'rgb/split.json').read_text())
    if frame not in views_split['held_out']:
        raise ValueError('The traced image must be excluded from Dense')
    cameras = load_cameras(project / 'temp/dense/sparse', GRID)
    rgb_tracks = json.loads(tracks.read_text())['frames']
    r, t, k = cameras[frame]
    observed, source = read_mesh(run / 'observed.ply')
    base_v, base_f = read_mesh(baseline)
    after_v, after_f = read_mesh(protected)
    base = raster_depth(base_v @ r.T + t, base_f, k, GRID)
    after, after_ids = raster_depth(after_v @ r.T + t, after_f, k, GRID, return_faces=True)
    observed_depth = raster_depth(observed @ r.T + t, source, k, GRID)
    rows = []
    for ray in rays:
        x, y = ray['xy']
        z = after[y, x]
        if not np.isfinite(z) or (restored and abs(z - ray['reference_depth']) > .02):
            continue
        if not restored and (abs(base[y, x] - ray['baseline_depth']) > 1e-8
                             or abs(z - ray['protected_depth']) > 1e-8 or base[y, x] - z <= .02):
            raise ValueError('The final depth rasters do not match the transfer report')
        face = source_face_id(observed, source, after_v[after_f[after_ids[y, x]]])
        row = {'xy': [x, y], 'reference_depth': ray['reference_depth'], 'face_id': face,
               'observed_depth': float(observed_depth[y, x]), 'baseline_depth': float(base[y, x]) if np.isfinite(base[y, x]) else None,
               'protected_depth': float(z)}
        if restored:
            row['same_face_as_original_hit'] = face == ray['reference_face_id']
        if frame in rgb_tracks:
            track = rgb_tracks[frame]
            match = next((p for p in track['probes'] if np.array_equal(np.rint(p['start']), [x, y])), None)
            if match and track['target'] in views_split['held_out'] and np.isfinite(base[y, x]):
                xyz = unproject_hits(np.array([match['start']] * 2), np.array([base[y, x], z]), *cameras[frame])
                ends = [projected_pixel(cameras[track['target']], p) for p in xyz]
                row['track_target_reprojection_px'] = {
                    tag: float(np.linalg.norm(uv - match['end'])) if uv is not None else None
                    for tag, uv in zip(('baseline', 'protected'), ends, strict=True)
                }
        rows.append(row)
    if not rows:
        raise ValueError('No finite changed or restored rays')
    ids = np.array([row['face_id'] for row in rows], dtype=np.intp)
    faces = source[ids]
    vertices, inverse = np.unique(faces, return_inverse=True)
    small_v, small_f = observed[vertices], inverse.reshape(-1, 3)
    rgb = run / 'rgb'
    entries, rgb_views, masks, _ = load_rgb_fusion_inputs(project, rgb)
    bria = [(angle, p, mask) for (angle, p, _), mask in zip(rgb_views, masks, strict=True)]
    rgb_bits = free_space_votes(small_v, small_f, rgb_space_limits(rgb_views))
    bria_bits = free_space_votes(small_v, small_f, rgb_space_limits(bria, margin=4))
    _, pcl = _confirmed_views(rgb, run / 'pcl.ply', run / 'pcl.json')
    close_pcl, wide_pcl = surface_votes(small_v, small_f, pcl, (.02, .04))
    for row in rows:
        row['depth_votes'] = []

    base_bits, guarded_bits = np.zeros((2, len(faces)), dtype=np.uint16)
    for (name, (_, raw, stored, p)), (angle, projection, limits) in zip(
            entries.items(), _load_depth_space_views(run / 'calibrated', rgb, pcl_depth_edges=edge_helper), strict=True):
        if not np.array_equal(p, projection):
            raise ValueError(f'Depth view projection mismatch for {name}')
        measured, _ = _scaled_map_channels(raw, stored)
        for i, trace in enumerate(depth_vote_samples(observed[faces], p, measured, limits)):
            if not trace['vote']:
                continue
            bit = _sector_bit(angle)
            base_bits[i] |= bit
            at_four = trace['min_clearance_ratio'] * 1.02 > 1.04
            if at_four:
                guarded_bits[i] |= bit
            px = trace['pixels_yx'][-1][::-1]
            rows[i]['depth_votes'].append({'frame': name, 'angle': angle, 'centroid_xy': px,
                                          'min_patch_gap': trace['min_clearance_ratio'] * 1.02 - 1.,
                                          'votes_at_4_percent': at_four})
    for i, row in enumerate(rows):
        row.update(rgb_sector_bits=int(rgb_bits[i]), bria_sector_bits=int(bria_bits[i]),
                   depth_2_sector_bits=int(base_bits[i]), depth_4_sector_bits=int(guarded_bits[i]),
                   pcl_002_sectors=int(close_pcl[i]).bit_count(), pcl_004_sectors=int(wide_pcl[i]).bit_count(),
                   pcl_002_separated=bool(_separated_support(close_pcl[i:i+1])[0]),
                   pcl_004_separated=bool(_separated_support(wide_pcl[i:i+1])[0]))
        row['baseline_rejected'] = bool(_separated_support((rgb_bits | base_bits)[i:i+1])[0])
        row['protected_rejected'] = bool(_separated_support((rgb_bits | guarded_bits)[i:i+1])[0]
                                         or _separated_support(bria_bits[i:i+1])[0])
        if row['protected_rejected']:
            raise ValueError('The replayed profile rejected a surviving protected triangle')
    report = {'frame': frame, 'group': 'near_layer_restoration' if restored else 'near_layer_regression',
              'training_views': len(entries), 'rays': rows}
    if baseline_trimmed and protected_trimmed:
        return add_components(report, run / 'observed.ply', baseline_trimmed, protected_trimmed)
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'run', 'baseline', 'protected', 'reference', 'tracks', 'edge_helper'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--restored', action='store_true')
    parser.add_argument('--baseline-trimmed', type=Path)
    parser.add_argument('--protected-trimmed', type=Path)
    cv2.setNumThreads(1)
    print(json.dumps(trace(**vars(parser.parse_args())), indent=2, allow_nan=False))
