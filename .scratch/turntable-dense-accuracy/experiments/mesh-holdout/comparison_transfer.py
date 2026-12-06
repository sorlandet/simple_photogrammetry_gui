"""Score the fixed application comparison on another solution of the same capture."""

import argparse
from filecmp import cmp
import json
from pathlib import Path
import subprocess

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from score_edges import baseline_pairs, edge_coverage
from score_mesh import score
from turntable_free_space import _depth_header, load_depth_inputs
from turntable_holdout import _image_rows, prepare_holdout
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf_preview import reconstruct_pair, tool


MAX_REPROJECTION_ERROR = 2.


def triangulate_depth_references(start_camera, target_camera, start, end):
    """Return reference depth in the receiving first camera and two-view pixel error."""
    start, end = np.asarray(start, dtype=np.float64), np.asarray(end, dtype=np.float64)
    cameras = [k @ np.column_stack((r, t)) for r, t, k in (start_camera, target_camera)]
    hom = cv2.triangulatePoints(*cameras, start.T, end.T).T
    z, error = np.full(len(start), np.nan), np.full(len(start), np.inf)
    valid = np.flatnonzero(np.isfinite(hom).all(axis=1) & (np.abs(hom[:, 3]) > 1e-12))
    points = hom[valid] / hom[valid, 3:4]
    first, second = (points @ camera.T for camera in cameras)
    in_front = (first[:, 2] > 0) & (second[:, 2] > 0)
    valid, first, second = valid[in_front], first[in_front], second[in_front]
    z[valid] = first[:, 2]
    error[valid] = np.maximum(np.linalg.norm(first[:, :2] / first[:, 2:] - start[valid], axis=1),
                              np.linalg.norm(second[:, :2] / second[:, 2:] - end[valid], axis=1))
    return z, error


def reprojected_tracks(reference, cameras, holdout):
    """Retriangulate only pairs whose two images are available to evaluation."""
    tracks = {}
    offered = 0
    accepted_errors = []
    for name, row in reference['frames'].items():
        target, probes = row['target'], row['probes']
        if name not in holdout or target not in holdout or not probes:
            continue
        z, error = triangulate_depth_references(cameras[name], cameras[target],
                                                [p['start'] for p in probes], [p['end'] for p in probes])
        selected = np.flatnonzero(np.isfinite(z) & (error <= MAX_REPROJECTION_ERROR))
        tracks[name] = {'target': target, 'probes': [dict(probes[i], reference_depth=float(z[i])) for i in selected]}
        offered += len(probes)
        accepted_errors.extend(error[selected])
    return {**reference, 'frames': tracks}, {
        'offered': offered, 'accepted': len(accepted_errors), 'max_reprojection_px': MAX_REPROJECTION_ERROR,
        'accepted_p90_reprojection_px': float(np.percentile(accepted_errors, 90)) if accepted_errors else None,
    }


def verify_neighbor_headers(work):
    expected = {name: int(row.split()[0]) for _, name, row, _ in _image_rows(work / 'raw/dense/sparse/images.txt')}
    counts = {}
    for stage in ('raw', 'rgb', 'calibrated'):
        entries, _ = load_depth_inputs(work / stage)
        if entries.keys() != expected.keys():
            raise ValueError('Depth map names must match the restricted COLMAP model')
        allowed = set(expected.values())
        for name, (_, blob, _, _) in entries.items():
            _, begin, end = _depth_header(blob, blob[:2] == b'D2')
            ids = np.frombuffer(blob[begin:end], dtype='<u4').tolist()
            if not ids or ids[0] != expected[name] or not set(ids) <= allowed:
                raise ValueError(f'Unexpected reference or neighbor for {stage}/{name}: {ids}')
        counts[stage] = len(entries)
    return counts


def probe_rows(raster, references, candidate='protected'):
    rows = []
    for frame, row in references['frames'].items():
        stem = Path(frame).stem
        baseline, protected = (np.load(raster / f'{key}-{stem}.npy') for key in ('baseline', candidate))
        for mark in row['probes']:
            x, y = np.rint(mark['start']).astype(int)
            ref = mark['reference_depth']
            before, after = baseline[y, x], protected[y, x]
            rows.append({'frame': frame, 'xy': [int(x), int(y)], 'reference_depth': ref,
                         'baseline_depth': float(before) if np.isfinite(before) else None,
                         'protected_depth': float(after) if np.isfinite(after) else None,
                         'baseline_signed_error': float(before - ref) if np.isfinite(before) else None,
                         'protected_signed_error': float(after - ref) if np.isfinite(after) else None})
    return rows


def evaluate(project, anchor, work, annotations, tracks, edge_labels=None):
    labels, reference, split = (json.loads(p.read_text()) for p in (annotations, tracks, work / 'raw/split.json'))
    validate_holdout(split, labels['frames'])
    held = set(split['held_out'])
    cameras = load_cameras(project / 'temp/dense/sparse', reference['image_size'])
    references, tracking = reprojected_tracks(reference, cameras, held)
    evaluated = set(labels['frames']) | set(references['frames']) | {row['target'] for row in references['frames'].values()}
    if any(not cmp(anchor / 'temp/dense/images' / frame, project / 'temp/dense/images' / frame, shallow=False)
           for frame in evaluated):
        raise ValueError('Reusing reference polygons or tracks requires byte-identical Dense images')
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges['size'] != labels['size'] or not edges['frames'].keys() <= labels['frames'].keys()):
        raise ValueError('Edge labels must share the annotated held-out frames and grid')

    verified = verify_neighbor_headers(work)
    variants = {key: work / 'previews' / f'{key}.ply' for key in ('baseline', 'protected')}
    raster = work / 'raster'
    raster.mkdir(exist_ok=True)
    report = score(project, split, labels, references, variants, raster)
    pairs = baseline_pairs(split, references, raster, variants)
    edge_rows = edge_coverage(project, edges, raster, variants) if edges else None
    for name, row in report['variants'].items():
        row['paired_depth_against_baseline'] = pairs[name]
        if edge_rows:
            frames = edge_rows[name]
            row['edge_frames'] = frames
            row['edges'] = {field: sum(frame[field] for frame in frames.values())
                            for field in next(iter(frames.values()))}
    report.update(reference_tracks=tracking, probes=probe_rows(raster, references),
                  verified_depth_maps=verified, byte_identical_images=len(evaluated),
                  run_profile=json.loads((work / 'run-profile.json').read_text()))
    (work / 'score.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('project', 'anchor', 'work', 'annotations', 'tracks'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--tools', type=Path, help='rebuild the held-out pair before scoring')
    parser.add_argument('--pcl-helpers', type=Path)
    parser.add_argument('--start', type=float)
    parser.add_argument('--edge-labels', type=Path)
    args = parser.parse_args()
    cv2.setNumThreads(1)
    work = args.work.resolve()
    if args.tools:
        if args.start is None:
            parser.error('--tools also needs --start for the 50° angular holdout')
        raw = work / 'raw'
        prepare_holdout(args.project, raw, args.start, 50.)
        mvs, pcl = args.tools / 'OpenMVS', args.pcl_helpers or args.tools
        dense = raw / 'dense'
        with (work / 'import.log').open('w') as log:
            subprocess.run([tool(mvs, 'InterfaceCOLMAP'), '--working-folder', dense,
                            '--input-file', dense, '--output-file', raw / 'model_colmap.mvs'],
                           cwd=raw, stdout=log, stderr=subprocess.STDOUT, check=True)
        _, profile = reconstruct_pair(args.project, raw, tool(mvs, 'DensifyPointCloud'),
                                      tool(pcl, 'pcl_depth_edges'), tool(pcl, 'pcl_depth_triangles'))
        (work / 'run-profile.json').write_text(json.dumps(profile, indent=2, allow_nan=False) + '\n')
    evaluate(args.project, args.anchor, work, args.annotations, args.tracks, args.edge_labels)


if __name__ == '__main__':
    main()
