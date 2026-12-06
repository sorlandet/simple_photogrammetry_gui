"""Compare the exact coherent-depth votes against spoke and opening faces."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from mask_vote_trace import triangle_samples
from score_mesh import raster_depth, read_mesh
from sparse_support import label_mask
from turntable_free_space import _project_pixels, _sector_bit, _separated_support, load_rgb_fusion_inputs
from turntable_mesh_free_space import (_load_depth_space_views, _scaled_map_channels,
                                       free_space_votes, rgb_space_limits)
from turntable_spoke_symmetry import load_cameras


# The first value is the existing camera-depth separation. Others are sensitivity controls.
GAPS = (.02, .03, .04, .06, .10)


def depth_vote_samples(triangles, projection, depth, limits):
    """Evaluate the seven production sample positions and retain signed depth gaps."""
    samples = triangle_samples(triangles).reshape(-1, 3)
    indices, x, y, z = _project_pixels(samples, projection, depth.shape)
    measured_gap = np.full(len(samples), np.nan)
    clearance_ratio = np.zeros(len(samples))
    yyxx = np.full((len(samples), 2), -1, dtype=np.intp)
    depth_at_pixel = depth[y, x]
    valid = (depth_at_pixel > 0) & np.isfinite(depth_at_pixel)
    measured_gap[indices[valid]] = depth_at_pixel[valid] / z[valid] - 1.
    clearance_ratio[indices] = limits[y, x] / z
    yyxx[indices] = np.column_stack((y, x))
    rows = []
    for gaps, clearance, pixels in zip(measured_gap.reshape(-1, 7), clearance_ratio.reshape(-1, 7),
                                        yyxx.reshape(-1, 7, 2), strict=True):
        passing = int((clearance > 1.).sum())
        rows.append({"vote": passing == 7, "passing_samples": passing,
                     "min_measured_gap_fraction": float(gaps.min()) if np.isfinite(gaps).all() else None,
                     "centroid_measured_gap_fraction": float(gaps[-1]) if np.isfinite(gaps[-1]) else None,
                     "min_clearance_ratio": float(clearance.min()), "pixels_yx": pixels.tolist()})
    return rows


def trace(project, run, annotations, residual, edge_helper):
    marks, previous, split = (json.loads(p.read_text()) for p in (annotations, residual, run / "rgb/split.json"))
    validate_holdout(split, marks["frames"])
    frame = previous["trace_frame"]
    if frame not in marks["frames"] or not previous["upstream_trace"]:
        raise ValueError("Expected an audited held-out spoke patch")
    size = tuple(marks["size"])
    cameras = load_cameras(project / "temp/dense/sparse", size)
    observed, faces = read_mesh(run / "observed.ply")
    trimmed, trimmed_faces = read_mesh(run / "trimmed.ply")
    affected = [row for row in previous["upstream_trace"] if row["rejected_by_mixed_trim"]]
    spoke = [row["observed_face_id"] for row in affected]
    openings, matching, local_matching = [], [], []
    for name, regions in marks["frames"].items():
        r, t, k = cameras[name]
        original, ids = raster_depth(observed @ r.T + t, faces, k, size, return_faces=True)
        candidate = raster_depth(trimmed @ r.T + t, trimmed_faces, k, size)
        opened = label_mask(candidate.shape, regions["opening"]) & np.isfinite(original) & ~np.isfinite(candidate)
        openings.extend(ids[opened].tolist())
        near = ids[opened & (original >= 3.) & (original <= 3.3)].tolist()
        matching.extend(near)
        if name == frame:
            local_matching.extend(near)
            for row in affected:
                x, y = row["xy"]
                if ids[y, x] != row["observed_face_id"]:
                    raise ValueError("The traced face must match the same held-out first hit")

    ids = np.unique(spoke + openings)
    subset = faces[ids]
    triangles = observed[subset]
    rgb = run / "rgb"
    entries, rgb_views, bria, _ = load_rgb_fusion_inputs(project, rgb)
    rgb_bits = free_space_votes(observed, subset, rgb_space_limits(rgb_views))
    depth_bits = np.zeros((len(GAPS), len(ids)), dtype=np.uint16)
    view_rows = {str(face): [] for face in ids}
    depth_views = _load_depth_space_views(run / "calibrated", rgb, pcl_depth_edges=edge_helper)
    for (name, (_, raw, stored, projection)), rgb_view, mask, guarded in zip(
            entries.items(), rgb_views, bria, depth_views, strict=True):
        angle, expected_projection, limits = guarded
        if not np.array_equal(projection, expected_projection) or angle != rgb_view[0]:
            raise ValueError("Training masks and depth limits must align per view")
        measured, _ = _scaled_map_channels(raw, stored)
        rows = depth_vote_samples(triangles, projection, measured, limits)
        for i, row in enumerate(rows):
            if not row["vote"]:
                continue
            bit = _sector_bit(angle)
            ratio = row["min_clearance_ratio"]
            depth_bits[0, i] |= bit
            for j, gap in enumerate(GAPS[1:], 1):
                if ratio * 1.02 > 1. + gap:
                    depth_bits[j, i] |= bit
            yx = np.array(row.pop("pixels_yx"))
            row.update(frame=name, angle_deg=angle, grid_xy=yx[-1, ::-1].tolist(),
                       bria_foreground_samples=int((~mask[yx[:, 0], yx[:, 1]]).sum()))
            view_rows[str(ids[i])].append(row)

    for row in affected:
        ix = np.searchsorted(ids, row["observed_face_id"])
        if depth_bits[0, ix] != row["depth_sector_bits"] or rgb_bits[ix] != row["rgb_sector_bits"]:
            raise ValueError("Per-view votes do not reproduce the archived selected faces")
    rejected = _separated_support(rgb_bits | depth_bits)
    if not rejected[0, np.searchsorted(ids, openings)].all():
        raise ValueError("A cleared opening's original first hit must qualify for the baseline trim")
    local_depth_only = [i for i in local_matching if rgb_bits[np.searchsorted(ids, i)] == 0]
    groups = {}
    for name, group in (("lost_spoke", spoke), ("cleared_opening", openings), ("near_cleared_opening", matching),
                        ("same_frame_near_opening_no_rgb", local_depth_only)):
        ix = np.searchsorted(ids, group)
        unique = set(group)
        votes = [v for i in unique for v in view_rows[str(i)]]
        gaps = [v["min_measured_gap_fraction"] for v in votes]
        groups[name] = {"rays": len(group), "distinct_faces": len(unique),
                        "rays_with_trim_support": rejected[:, ix].sum(axis=1).tolist(),
                        "face_view_votes": len(votes),
                        "votes_all_bria_foreground": sum(v["bria_foreground_samples"] == 7 for v in votes),
                        "gap_fraction_p10_p50_p90": np.percentile(gaps, [10, 50, 90]).tolist() if gaps else [],
                        "face_ids": sorted(unique)}
    return {"thresholds": GAPS, "trace_frame": frame, "source_votes_verified": True,
            "groups": groups, "votes_by_observed_face_id": view_rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("project", "run", "annotations", "residual", "edge_helper"):
        parser.add_argument(arg, type=Path)
    cv2.setNumThreads(1)
    print(json.dumps(trace(**vars(parser.parse_args())), indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
