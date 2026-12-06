"""Attribute the residual loss of annotated metal after a conservative BRIA cut."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from mask_trim import MIN_COMPONENT_AREA
from opening_rays import FACE_BAND, unproject_hits
from score_mesh import raster_depth, read_mesh
from sparse_support import label_mask
from turntable_free_space import _separated_support, load_rgb_fusion_inputs
from turntable_mesh_components import components_with_areas
from turntable_mesh_free_space import _load_depth_space_views, free_space_votes, rgb_space_limits
from turntable_spoke_symmetry import load_cameras


MARGINS = (0, 4, 8)
NEIGHBOR_RADII = (4, 8, 12)


def missing_stage(baseline, trimmed, cleaned, metal):
    """Split newly missing metal rays by where their last hit disappeared."""
    missing = metal & np.isfinite(baseline) & ~np.isfinite(cleaned)
    still_hit = np.isfinite(trimmed)
    return {"trim": missing & ~still_hit, "components": missing & still_hit}


def retained_neighbor_depths(depth, polygon, xy, radius):
    """Sample only retained pixels in the same labeled patch and local disk."""
    x, y = xy
    left, right = max(0, x - radius), min(depth.shape[1], x + radius + 1)
    top, bottom = max(0, y - radius), min(depth.shape[0], y + radius + 1)
    yy, xx = np.ogrid[top:bottom, left:right]
    window = depth[top:bottom, left:right]
    inside = (xx - x) ** 2 + (yy - y) ** 2 <= radius ** 2
    keep = inside & polygon[top:bottom, left:right] & np.isfinite(window)
    return window[keep]


def summarize_layers(baseline, cleaned, region, camera):
    y, x = np.nonzero(region & np.isfinite(baseline))
    original, candidate = baseline[y, x], cleaned[y, x]
    xyz = unproject_hits(np.column_stack((x, y)), original, *camera)
    front = (xyz[:, 2] >= FACE_BAND[0]) & (xyz[:, 2] <= FACE_BAND[1])
    missing = ~np.isfinite(candidate)
    shifted = ~missing & (np.abs(candidate - original) > .02)
    return {"baseline_hits": len(x), "missing": int(missing.sum()), "shifted": int(shifted.sum()),
            "baseline_face_band_hits": int(front.sum()), "face_band_missing": int((front & missing).sum()),
            "face_band_shifted": int((front & shifted).sum())}


def residual_details(baseline, cleaned, polygons, camera, mesh):
    vertices, faces = read_mesh(mesh)
    r, t, k = camera
    height, width = baseline.shape
    trimmed, face_id = raster_depth(vertices @ r.T + t, faces, k, (width, height), return_faces=True)
    masks = [label_mask(baseline.shape, [poly]) for poly in polygons]
    stages = missing_stage(baseline, trimmed, cleaned, np.logical_or.reduce(masks))
    if stages["components"].any():
        components, areas = components_with_areas(vertices, faces)

    details = {}
    for name, group in stages.items():
        y, x = np.nonzero(group)
        xyz = unproject_hits(np.column_stack((x, y)), baseline[y, x], *camera)
        rows = []
        for xi, yi, point in zip(x, y, xyz, strict=True):
            # Compare only with retained neighbors in the same annotated piece of metal.
            region = next(mask for mask in masks if mask[yi, xi])
            row = {"xy": [int(xi), int(yi)], "baseline_camera_z": float(baseline[yi, xi]),
                   "baseline_wheel_xyz": point.tolist(), "retained_same_polygon": {}}
            for radius in NEIGHBOR_RADII:
                depths = retained_neighbor_depths(cleaned, region, (xi, yi), radius)
                row["retained_same_polygon"][radius] = {
                    "samples": len(depths), "median_camera_z": float(np.median(depths)) if len(depths) else None,
                }
            if name == "components":
                index = face_id[yi, xi]
                area = areas[components[index]]
                if not area < MIN_COMPONENT_AREA:
                    raise ValueError("A missed pre-component hit did not belong to a culled component")
                point_after_trim = unproject_hits(np.array([[xi, yi]]), np.array([trimmed[yi, xi]]), *camera)[0]
                row.update(component_area=float(area), pre_component_camera_z=float(trimmed[yi, xi]),
                           pre_component_wheel_z=float(point_after_trim[2]))
            rows.append(row)
        details[name] = rows
    return details


def trace_upstream(project, run, edge_helper, camera, shape, xy):
    """Follow the same held-out rays back to PCL, extraction and mixed trim."""
    r, t, k = camera
    size = shape[::-1]
    x, y = xy.T
    observed_xyz, observed_faces = read_mesh(run / "observed.ply")
    observed, ids = raster_depth(observed_xyz @ r.T + t, observed_faces, k, size, return_faces=True)
    observed_ids = ids[y, x]
    if np.any(observed_ids < 0):
        raise ValueError("An archived baseline hit cannot lack an observed TSDF face")
    traced, inverse = np.unique(observed_ids, return_inverse=True)
    faces = observed_faces[traced]
    used, indexes = np.unique(faces, return_inverse=True)
    vertices, faces = observed_xyz[used], indexes.reshape(-1, 3)
    rgb = run / "rgb"
    _, rgb_views, _, _ = load_rgb_fusion_inputs(project, rgb)
    rgb_bits = free_space_votes(vertices, faces, rgb_space_limits(rgb_views))
    depth_views = _load_depth_space_views(run / "calibrated", rgb, pcl_depth_edges=edge_helper)
    depth_bits = free_space_votes(vertices, faces, depth_views)
    rejected = _separated_support(rgb_bits | depth_bits)
    stages = {"observed_tsdf": observed[y, x]}
    for key, path in (("pcl_triangles", run / "pcl.ply"), ("mixed_trim", run / "trimmed.ply")):
        v, f = read_mesh(path)
        stages[key] = raster_depth(v @ r.T + t, f, k, size)[y, x]

    by_ray = [{"xy": xy[i].tolist(), "observed_face_id": int(observed_ids[i]), "stages": {},
               "rgb_sector_bits": int(rgb_bits[j]), "depth_sector_bits": int(depth_bits[j]),
               "rejected_by_mixed_trim": bool(rejected[j])} for i, j in enumerate(inverse)]
    for name, z in stages.items():
        available = np.flatnonzero(np.isfinite(z))
        xyz = unproject_hits(xy[available], z[available], *camera)
        for row in by_ray:
            row["stages"][name] = None
        for i, point in zip(available, xyz, strict=True):
            by_ray[i]["stages"][name] = {"camera_z": float(z[i]), "wheel_z": float(point[2])}
    return by_ray


def audit(project, split_path, margin_run, annotations, edge_labels=None, trace_frame=None,
          pipeline_run=None, edge_helper=None):
    marks, split = (json.loads(path.read_text()) for path in (annotations, split_path))
    validate_holdout(split, marks["frames"])
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges["size"] != marks["size"] or not edges["frames"].keys() <= marks["frames"].keys()):
        raise ValueError("Edge annotations must match the held-out image grid")
    if trace_frame and trace_frame not in marks["frames"]:
        raise ValueError("The traced frame must be annotated and held out")
    if pipeline_run and (not trace_frame or not edge_helper
                         or json.loads((pipeline_run / "rgb/split.json").read_text()) != split):
        raise ValueError("Upstream tracing requires the matching split, a frame, and the PCL edge helper")
    cameras = load_cameras(project / "temp/dense/sparse", marks["size"])
    layers, trace = {}, {}
    for frame, groups in marks["frames"].items():
        stem = Path(frame).stem
        baseline = np.load(margin_run / "raster" / f"baseline-{stem}.npy")
        regions = {"spoke": label_mask(baseline.shape, groups["spoke"])}
        if edges and frame in edges["frames"]:
            regions["edge"] = label_mask(baseline.shape, edges["frames"][frame])
        layers[frame] = {}
        for margin in MARGINS:
            cleaned = np.load(margin_run / "raster" / f"margin_{margin}-{stem}.npy")
            layers[frame][margin] = {name: summarize_layers(baseline, cleaned, region, cameras[frame])
                                     for name, region in regions.items()}
            if frame == trace_frame and margin in (4, 8):
                trace[margin] = residual_details(baseline, cleaned, groups["spoke"], cameras[frame],
                                                 margin_run / f"margin_{margin}-trimmed.ply")
    report = {"face_band_wheel_z": FACE_BAND, "neighbor_radii_px": NEIGHBOR_RADII, "trace_frame": trace_frame,
              "residual_trace": trace, "frames": layers}
    if pipeline_run:
        points = np.asarray([hit["xy"] for rows in trace[8].values() for hit in rows], dtype=np.intp).reshape(-1, 2)
        report["upstream_trace"] = trace_upstream(project, pipeline_run, edge_helper, cameras[trace_frame],
                                                 tuple(marks["size"][::-1]), points) if len(points) else []
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "split_path", "margin_run", "annotations"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--edge-labels", type=Path)
    parser.add_argument("--trace-frame")
    parser.add_argument("--pipeline-run", type=Path)
    parser.add_argument("--edge-helper", type=Path)
    cv2.setNumThreads(1)
    print(json.dumps(audit(**vars(parser.parse_args())), indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
