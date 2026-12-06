"""Replay mixed trim with stricter coherent-depth gaps and unchanged RGB votes."""

import argparse
from filecmp import cmp
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from mask_trim import MIN_COMPONENT_AREA
from score_edges import baseline_pairs, edge_coverage
from score_mesh import score
from turntable_free_space import _sector_bit, _separated_support, load_rgb_fusion_inputs
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import (
    _load_depth_space_views, _read_triangle_ply, free_space_votes, rgb_space_limits,
    view_depth_space_faces, write_face_subset,
)


BASE_GAP = .02
GAPS = (BASE_GAP, .03, .04)


def gap_adjusted_limits(limits, gap):
    """Rescale guarded depth limits without reviving masked-out vote pixels."""
    if not np.isfinite(gap) or gap < BASE_GAP:
        raise ValueError("Expected a depth gap at least as strict as the existing 2%")
    return limits if gap == BASE_GAP else limits * ((1. + BASE_GAP) / (1. + gap))


def depth_gap_votes(vertices, faces, views):
    bits = np.zeros((len(GAPS), len(faces)), dtype=np.uint16)
    for angle, projection, limits in views:
        candidates = np.arange(len(faces))
        for i, gap in enumerate(GAPS):
            if not len(candidates):
                break
            if i:
                active, indices = np.unique(faces[candidates], return_inverse=True)
                hits = view_depth_space_faces(vertices[active], indices.reshape(-1, 3), projection,
                                              gap_adjusted_limits(limits, gap))
            else:
                hits = view_depth_space_faces(vertices, faces, projection, limits)
            candidates = candidates[hits]
            bits[i, candidates] |= _sector_bit(angle)
    return bits


def evaluate(project, rgb, calibrated, observed, archived, edge_helper, annotations, tracks, output,
             edge_labels=None, residual=None):
    marks, split, probes = (json.loads(p.read_text()) for p in (annotations, rgb / "split.json", tracks))
    validate_holdout(split, marks["frames"])
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges["size"] != marks["size"] or not edges["frames"].keys() <= marks["frames"].keys()):
        raise ValueError("Edge labels must share the held-out frames and grid")
    trace = json.loads(residual.read_text()) if residual else None
    if trace and trace["trace_frame"] not in marks["frames"]:
        raise ValueError("The traced patch must be annotated and held out")
    output.mkdir(parents=True)

    header, props, faces = _read_triangle_ply(observed)
    xyz = np.column_stack([props[axis] for axis in "xyz"])
    _, rgb_views, _, _ = load_rgb_fusion_inputs(project, rgb)
    rgb_bits = free_space_votes(xyz, faces, rgb_space_limits(rgb_views))
    views = _load_depth_space_views(calibrated, rgb, pcl_depth_edges=edge_helper)
    depth_bits = depth_gap_votes(xyz, faces, views)
    rejects = _separated_support(depth_bits | rgb_bits)
    meshes, removed = {}, {}
    for gap, reject in zip(GAPS, rejects, strict=True):
        name = "baseline" if gap == BASE_GAP else f"gap_{gap:.2f}"
        trimmed, clean = output / f"{name}-trimmed.ply", output / f"{name}.ply"
        write_face_subset(trimmed, header, props, faces[~reject])
        filter_components(trimmed, clean, min_area=MIN_COMPONENT_AREA)
        if gap == BASE_GAP and not cmp(clean, archived, shallow=False):
            raise ValueError("The 2% baseline differs from the archived mesh")
        meshes[name], removed[name] = clean, int(reject.sum())
        print(f"{output.name}: gap {gap:.2f}, {removed[name]:,} rejected faces", flush=True)

    raster = output / "raster"
    raster.mkdir()
    report = score(project, split, marks, probes, meshes, raster)
    pairs = baseline_pairs(split, probes, raster, meshes)
    edge_rows = edge_coverage(project, edges, raster, meshes) if edges else None
    for name, row in report["variants"].items():
        row["paired_depth_against_baseline"] = pairs[name]
        if edge_rows:
            per_frame = edge_rows[name]
            row["edges"] = {field: sum(frame[field] for frame in per_frame.values())
                            for field in next(iter(per_frame.values()))}
            row["edge_frames"] = per_frame
        if trace:
            depth = np.load(raster / f"{name}-{Path(trace['trace_frame']).stem}.npy")
            rays = [r for r in trace["upstream_trace"] if r["rejected_by_mixed_trim"]]
            observed_depth = np.array([r["stages"]["observed_tsdf"]["camera_z"] for r in rays])
            x, y = np.array([r["xy"] for r in rays], dtype=np.intp).reshape(-1, 2).T
            close = np.abs(depth[y, x] - observed_depth) <= .02
            row["trace_patch_near_hits"] = {"restored_within_002": int(close.sum()), "rays": len(rays)}
    report.update(gaps=GAPS, baseline_matches_archive=True, min_component_area=MIN_COMPONENT_AREA,
                  rejected_before_components=removed)
    (output / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "rgb", "calibrated", "observed", "archived", "edge_helper", "annotations", "tracks", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--edge-labels", type=Path)
    parser.add_argument("--residual", type=Path)
    cv2.setNumThreads(1)
    evaluate(**vars(parser.parse_args()))


if __name__ == "__main__":
    main()
