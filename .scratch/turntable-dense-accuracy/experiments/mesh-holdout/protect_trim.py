"""Test whether corroborated depth can protect a TSDF face from mixed trimming."""

import argparse
import json
from pathlib import Path

import numpy as np

from turntable_free_space import (
    SECTOR_COUNT, _project_pixels, _sector_bit, _separated_support, load_rgb_fusion_inputs,
)
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import (
    _load_depth_space_views, _read_triangle_ply, free_space_votes, rgb_space_limits, write_face_subset,
)
from turntable_tsdf import _confirmed_views


TOLERANCES = (.02, .04)


def _surface_disagreement(points, projection, depth):
    indices, x, y, z = _project_pixels(points, projection, depth.shape)
    error = np.full(len(points), np.inf, dtype=np.float32)
    values = depth[y, x]
    valid = (values > 0) & np.isfinite(values)
    error[indices[valid]] = np.abs(values[valid] - z[valid])
    return error


def surface_votes(vertices, faces, views, tolerances):
    """Vote once per sector when all seven face samples match PCL-confirmed depth."""
    votes = np.zeros((len(tolerances), len(faces)), dtype=np.uint16)
    if not len(faces):
        return votes
    used, corners = np.unique(faces, return_inverse=True)
    corners = corners.reshape(-1, 3)
    vertices = vertices[used]
    for angle, projection, depth in views:
        corner_error = _surface_disagreement(vertices, projection, depth)
        error = corner_error[corners].max(axis=1)
        candidates = np.flatnonzero(error <= max(tolerances))
        if not len(candidates):
            continue
        triangle = vertices[corners[candidates]]
        midpoints = (triangle + triangle[:, [1, 2, 0]]) * .5
        samples = np.concatenate((midpoints, triangle.mean(axis=1, keepdims=True)), axis=1)
        extra_error = _surface_disagreement(samples.reshape(-1, 3), projection, depth)
        error = np.maximum(error[candidates], extra_error.reshape(-1, 4).max(axis=1))
        for row, tolerance in enumerate(tolerances):
            votes[row, candidates[error <= tolerance]] |= _sector_bit(angle)
    return votes


def protected_faces(surface, rgb, depth, *, majority=False):
    """Override a mixed/depth rejection only if RGB alone does not confirm it."""
    negative = rgb | depth
    keep = _separated_support(negative) & ~_separated_support(rgb) & _separated_support(surface)
    if majority:
        counts = np.asarray([pattern.bit_count() for pattern in range(1 << SECTOR_COUNT)])
        keep &= counts[surface] > counts[negative]
    return keep


def compare(project, rgb, calibrated, pcl_mesh, pcl_report, observed, edge_helper, output):
    output.mkdir(parents=True)
    header, props, faces = _read_triangle_ply(observed)
    xyz = np.column_stack([props[axis] for axis in "xyz"])
    _, rgb_views, _, _ = load_rgb_fusion_inputs(project, rgb)
    depth_views = _load_depth_space_views(calibrated, rgb, pcl_depth_edges=edge_helper)
    rgb_votes = free_space_votes(xyz, faces, rgb_space_limits(rgb_views))
    depth_votes = free_space_votes(xyz, faces, depth_views)
    reject = _separated_support(rgb_votes | depth_votes)
    candidates = np.flatnonzero(reject & ~_separated_support(rgb_votes))
    print(f"{len(candidates)} depth or mixed candidates", flush=True)
    _, measured_views = _confirmed_views(rgb, pcl_mesh, pcl_report)
    close, wide = surface_votes(xyz, faces[candidates], measured_views, TOLERANCES)
    rescued = {
        "baseline": np.zeros(len(candidates), dtype=bool),
        "pcl-002": protected_faces(close, rgb_votes[candidates], depth_votes[candidates]),
        "pcl-004": protected_faces(wide, rgb_votes[candidates], depth_votes[candidates]),
        "pcl-004-majority": protected_faces(wide, rgb_votes[candidates], depth_votes[candidates], majority=True),
    }
    report = {
        "source_faces": len(faces),
        "rgb_contradicted_faces": int(_separated_support(rgb_votes).sum()),
        "depth_or_mixed_only_faces": len(candidates),
        "surface_tolerance": list(TOLERANCES),
        "variants": {},
    }
    for name, mask in rescued.items():
        kept = ~reject
        kept[candidates[mask]] = True
        trimmed = output / f"{name}-trimmed.ply"
        write_face_subset(trimmed, header, props, faces[kept])
        report["variants"][name] = {
            "protected_faces": int(mask.sum()),
            **filter_components(trimmed, output / f"{name}.ply", min_area=.0004),
        }
        print(name, report["variants"][name], flush=True)
    (output / "trim-report.json").write_text(json.dumps(report, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "rgb", "calibrated", "pcl_mesh", "pcl_report", "observed", "edge_helper", "output"):
        parser.add_argument(name, type=Path)
    compare(**vars(parser.parse_args()))


if __name__ == "__main__":
    main()
