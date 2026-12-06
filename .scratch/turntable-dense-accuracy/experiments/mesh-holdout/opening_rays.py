"""Trace the first mesh intersections in labeled held-out turntable openings."""

import argparse
import json
from pathlib import Path

import numpy as np

from score_mesh import raster_depth, read_mesh
from sparse_support import label_mask
from turntable_free_space import _project_pixels, _sector_bit, _separated_support, load_rgb_fusion_inputs
from turntable_mesh_free_space import _load_depth_space_views, rgb_space_limits
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _confirmed_views


# Previously selected axial band for the SSR spoke surface. This is not a material label.
FACE_BAND = (.02, .23)


def unproject_hits(xy, z, rotation, translation, intrinsics):
    homogeneous = np.column_stack((xy, np.ones(len(z))))
    camera = (homogeneous @ np.linalg.inv(intrinsics).T) * z[:, None]
    return (camera - translation) @ rotation


def point_votes(points, views, *, matching_tolerance=None):
    votes = np.zeros(len(points), dtype=np.uint16)
    if not len(points):
        return votes
    for angle, camera, samples in views:
        index, x, y, z = _project_pixels(points, camera, samples.shape)
        measured = samples[y, x]
        if matching_tolerance is None:
            agrees = z < measured
        else:
            agrees = (measured > 0) & (np.abs(z - measured) <= matching_tolerance)
        votes[index[agrees]] |= _sector_bit(angle)
    return votes


def report_hits(world):
    axial = world[:, 2]
    radial = np.linalg.norm(world[:, :2], axis=1)
    low, high = FACE_BAND
    return {
        "hits": len(world),
        "behind_face_band": int((axial < low).sum()),
        "at_face_band": int(((axial >= low) & (axial <= high)).sum()),
        "ahead_of_face_band": int((axial > high).sum()),
        "axial_10_50_90": np.percentile(axial, [10, 50, 90]).tolist() if len(world) else [],
        "radius_10_50_90": np.percentile(radial, [10, 50, 90]).tolist() if len(world) else [],
        "radius_over_0835": int((radial >= .835).sum()),
    }


def audit(project, run, marks, frame, edge_helper, rays_path=None):
    split = json.loads((run / "raw/split.json").read_text())
    if frame not in split["held_out"] or frame in split["training"]:
        raise ValueError("The audit frame must have been excluded from reconstruction")
    size = tuple(marks["size"])
    rotation, translation, k = load_cameras(project / "temp/dense/sparse", size)[frame]
    labels = marks["frames"][frame]
    rgb = run / "rgb"
    if json.loads((rgb / "split.json").read_text()) != split:
        raise ValueError("RGB and raw depth workspaces must have the same holdout")
    if json.loads((run / "calibrated/split.json").read_text()) != split:
        raise ValueError("Calibrated and raw depth workspaces must have the same holdout")
    _, rgb_views, _, _ = load_rgb_fusion_inputs(project, rgb)
    rgb_limits = list(rgb_space_limits(rgb_views))
    trusted_limits = list(_load_depth_space_views(run / "calibrated", rgb, pcl_depth_edges=edge_helper))
    _, confirmed_depths = _confirmed_views(rgb, run / "pcl.ply", run / "pcl.json")
    stages = {}
    export = {}
    for name in ("observed", "trimmed", "tsdf"):
        vertices, faces = read_mesh(run / f"{name}.ply")
        depth = raster_depth(vertices @ rotation.T + translation, faces, k, size)
        groups = {"spokes": labels["spoke"], "openings": labels["opening"]}
        stages[name] = {}
        for label, polygons in groups.items():
            rows = []
            for index, polygon in enumerate(polygons, 1):
                mask = label_mask(depth.shape, [polygon])
                y, x = np.nonzero(mask & np.isfinite(depth))
                xy = np.column_stack((x, y))
                world = unproject_hits(xy, depth[y, x], rotation, translation, k)
                row = {"patch": index, "marked": int(mask.sum()), **report_hits(world)}
                if name == "tsdf":
                    rgb_bits = point_votes(world, rgb_limits)
                    depth_bits = point_votes(world, trusted_limits)
                    supporting_bits = point_votes(world, confirmed_depths, matching_tolerance=.02)
                    positive = _separated_support(supporting_bits)
                    negative = _separated_support(rgb_bits | depth_bits)
                    row.update(
                        pcl_matches=int(positive.sum()),
                        rgb_free=int(_separated_support(rgb_bits).sum()),
                        depth_free=int(_separated_support(depth_bits).sum()),
                        mixed_free=int(negative.sum()),
                        conflicting=int((positive & negative).sum()),
                    )
                    if rays_path is not None:
                        export[f"{label}_{index}"] = np.column_stack((xy, world, positive, negative))
                rows.append(row)
            stages[name][label] = rows
    if rays_path is not None:
        np.savez_compressed(rays_path, **export)
    return {"frame": frame, "training_views": len(split["training"]),
            "face_band": list(FACE_BAND), "stages": stages}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("project", "run", "annotations", "edge_helper"):
        parser.add_argument(argument, type=Path)
    parser.add_argument("--frame", default="frame_0028.png")
    parser.add_argument("--rays", type=Path, help="optional NPZ for plotting the geometry and vote classes")
    args = parser.parse_args()
    marks = json.loads(args.annotations.read_text())
    result = audit(args.project, args.run, marks, args.frame, args.edge_helper, args.rays)
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
