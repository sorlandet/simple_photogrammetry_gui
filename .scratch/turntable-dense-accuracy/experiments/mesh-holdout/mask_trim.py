"""Compare BRIA and RGB-established free space at the frozen TSDF trim step."""

import argparse
from filecmp import cmp
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from protect_trim import surface_votes
from score_edges import baseline_pairs, edge_coverage
from score_mesh import score
from turntable_free_space import _separated_support, load_rgb_fusion_inputs
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import (
    _load_depth_space_views, _read_triangle_ply, free_space_votes, rgb_space_limits, write_face_subset,
)
from turntable_tsdf import _confirmed_views


SURFACE_TOLERANCE = .02
MIN_COMPONENT_AREA = .0004


def trim_decisions(rgb, depth, mask, pcl):
    """Do not mix any new mask-only vote with RGB or depth to form a pair."""
    baseline = _separated_support(rgb | depth)
    mask_free = _separated_support(mask)
    return {
        "baseline": baseline,
        "mask": baseline | mask_free,
        "mask_no_conflict": baseline | (mask_free & ~_separated_support(pcl)),
    }


def evaluate(project, rgb, calibrated, pcl_mesh, pcl_report, observed, archived_baseline,
             edge_helper, annotations, tracks, output, edge_labels=None):
    split = json.loads((rgb / "split.json").read_text())
    marks, probe_tracks = (json.loads(path.read_text()) for path in (annotations, tracks))
    validate_holdout(split, marks["frames"])
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges["size"] != marks["size"] or not edges["frames"].keys() <= marks["frames"].keys()):
        raise ValueError("Edge labels must share the held-out frames and image grid")
    output.mkdir(parents=True)
    header, props, faces = _read_triangle_ply(observed)
    xyz = np.column_stack([props[axis] for axis in "xyz"])
    print(f"Voting on {len(faces):,} faces in {output.name}", flush=True)
    _, rgb_views, bria_masks, _ = load_rgb_fusion_inputs(project, rgb)
    bria_views = [(angle, projection, mask) for (angle, projection, _), mask
                  in zip(rgb_views, bria_masks, strict=True)]
    rgb_bits = free_space_votes(xyz, faces, rgb_space_limits(rgb_views))
    depth_views = _load_depth_space_views(calibrated, rgb, pcl_depth_edges=edge_helper)
    depth_bits = free_space_votes(xyz, faces, depth_views)
    baseline = _separated_support(rgb_bits | depth_bits)
    surviving = np.flatnonzero(~baseline)
    bria_bits = np.zeros_like(rgb_bits)
    bria_bits[surviving] = free_space_votes(xyz, faces[surviving], rgb_space_limits(bria_views))
    new = np.flatnonzero(_separated_support(bria_bits))
    _, confirmed = _confirmed_views(rgb, pcl_mesh, pcl_report)
    pcl_bits = np.zeros_like(rgb_bits)
    pcl_bits[new], = surface_votes(xyz, faces[new], confirmed, (SURFACE_TOLERANCE,))
    decisions = trim_decisions(rgb_bits, depth_bits, bria_bits, pcl_bits)
    conflicts = int(_separated_support(pcl_bits[new]).sum())
    print(f"{len(new):,} new BRIA candidates, {conflicts:,} with PCL conflicts in {output.name}", flush=True)

    meshes, removed = {}, {}
    for name, rejected in decisions.items():
        trimmed, clean = (output / f"{name}{suffix}.ply" for suffix in ("-trimmed", ""))
        write_face_subset(trimmed, header, props, faces[~rejected])
        filter_components(trimmed, clean, min_area=MIN_COMPONENT_AREA)
        meshes[name] = clean
        removed[name] = int(rejected.sum())
        if name == "baseline" and not cmp(clean, archived_baseline, shallow=False):
            raise ValueError("The frozen RGB/depth baseline differs from the archived mesh")

    raster = output / "raster"
    raster.mkdir()
    metrics = score(project, split, marks, probe_tracks, meshes, raster)
    if edges:
        edge_metrics = edge_coverage(project, edges, raster, meshes)
        for name, frames in edge_metrics.items():
            metrics["variants"][name]["edges"] = {
                key: sum(frame[key] for frame in frames.values()) for key in next(iter(frames.values()))
            }
            metrics["variants"][name]["edge_frames"] = frames
    paired = baseline_pairs(split, probe_tracks, raster, meshes)
    for name, row in metrics["variants"].items():
        row["paired_depth_against_baseline"] = paired[name]
    report = {
        "baseline_matches_archive": True,
        "source_faces": len(faces),
        "removed_before_components": removed,
        "new_mask_candidates": len(new),
        "candidates_conflicting_with_pcl": conflicts,
        "surface_tolerance": SURFACE_TOLERANCE,
        "min_component_area": MIN_COMPONENT_AREA,
        **metrics,
    }
    (output / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "rgb", "calibrated", "pcl_mesh", "pcl_report", "observed",
                 "archived_baseline", "edge_helper", "annotations", "tracks", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--edge-labels", type=Path)
    cv2.setNumThreads(1)
    evaluate(**vars(parser.parse_args()))


if __name__ == "__main__":
    main()
