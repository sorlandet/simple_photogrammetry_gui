"""Bench the shared BRIA trim on frozen mixed-trim candidates."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from mask_trim import MIN_COMPONENT_AREA
from score_edges import baseline_pairs, edge_coverage
from score_mesh import score
from turntable_free_space import load_rgb_fusion_inputs
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import trim_ply


def evaluate(project, rgb, gap_run, annotations, tracks, output, edge_labels=None, residual=None):
    labels, marks, split = (json.loads(p.read_text()) for p in (annotations, tracks, rgb / 'split.json'))
    validate_holdout(split, labels['frames'])
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges['size'] != labels['size'] or not edges['frames'].keys() <= labels['frames'].keys()):
        raise ValueError('Edge labels must match the held-out frames and grid')
    trace = json.loads(residual.read_text()) if residual else None
    if trace and trace['trace_frame'] not in labels['frames']:
        raise ValueError('The focused patch must be held out')
    output.mkdir(parents=True)
    _, views, masks, _ = load_rgb_fusion_inputs(project, rgb)
    bria = [(angle, p, mask) for (angle, p, _), mask in zip(views, masks, strict=True)]
    meshes = {'baseline': gap_run / 'baseline.ply'}
    edits = {}
    for gap in ('0.03', '0.04'):
        for margin in (4, 8):
            name = f'gap_{gap}_bria_{margin}'
            trimmed, cleaned = output / f'{name}-trimmed.ply', output / f'{name}.ply'
            stats = trim_ply(gap_run / f'gap_{gap}-trimmed.ply', trimmed, [], bria_views=bria, bria_margin=margin)
            stats['components'] = filter_components(trimmed, cleaned, min_area=MIN_COMPONENT_AREA)
            meshes[name], edits[name] = cleaned, stats
            print(output.name, name, stats['removed_faces'], flush=True)

    raster = output / 'raster'
    raster.mkdir()
    report = score(project, split, labels, marks, meshes, raster)
    paired = baseline_pairs(split, marks, raster, meshes)
    edge_rows = edge_coverage(project, edges, raster, meshes) if edges else None
    for name, row in report['variants'].items():
        row['paired_depth_against_baseline'] = paired[name]
        if edge_rows:
            per_frame = edge_rows[name]
            row['edges'] = {key: sum(sub[key] for sub in per_frame.values()) for key in next(iter(per_frame.values()))}
        if trace:
            depth = np.load(raster / f"{name}-{Path(trace['trace_frame']).stem}.npy")
            rays = [r for r in trace['upstream_trace'] if r['rejected_by_mixed_trim']]
            z = np.array([r['stages']['observed_tsdf']['camera_z'] for r in rays])
            x, y = np.array([r['xy'] for r in rays], dtype=np.intp).reshape(-1, 2).T
            row['trace_patch_near_hits'] = {'restored': int((np.abs(depth[y, x] - z) <= .02).sum()), 'rays': len(z)}
    report['bria_edits'] = edits
    (output / 'report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for p in ('project', 'rgb', 'gap_run', 'annotations', 'tracks', 'output'):
        parser.add_argument(p, type=Path)
    parser.add_argument('--edge-labels', type=Path)
    parser.add_argument('--residual', type=Path)
    cv2.setNumThreads(1)
    evaluate(**vars(parser.parse_args()))
