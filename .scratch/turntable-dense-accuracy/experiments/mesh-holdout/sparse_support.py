"""Audit train-only COLMAP tracks against held-out mesh rays."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np
from scipy.spatial import cKDTree

from score_mesh import raster_depth, read_mesh
from turntable_axis import load_matches, load_pose_model, pixel_error, training_tracks
from turntable_colmap_features import camera_parameters
from turntable_spoke_symmetry import load_cameras


def holdout_indices(names, split):
    training, held = map(set, (split["training"], split["held_out"]))
    if not training or not held or training & held or training | held != set(names):
        raise ValueError("Training and held-out views must partition the saved cameras")
    return {i for i, name in enumerate(names) if name in held}


def region_support(mask, surface, xy, depths, radius, tolerance):
    """Require a nearby projected track on the same frontmost surface layer."""
    y, x = np.nonzero(mask & np.isfinite(surface))
    neighbors = cKDTree(xy).query_ball_point(np.column_stack((x, y)), radius)
    counts = np.array([len(row) for row in neighbors], dtype=np.intp)
    pixel = np.repeat(np.arange(len(x)), counts)
    point = np.fromiter((i for row in neighbors for i in row), np.intp, count=len(pixel))
    agrees = np.abs(depths[point] - surface[y[pixel], x[pixel]]) <= tolerance
    return {
        "pixels": len(x),
        "near_projection": int(np.count_nonzero(counts)),
        "depth_matched": len(np.unique(pixel[agrees])),
        "supporting_tracks": len(np.unique(point[agrees])),
    }


def qualified_tracks(orbit, k, xyz, view, track, pixels):
    zero = np.zeros(3)
    errors = pixel_error(orbit, zero, xyz, view, track, pixels, k)
    mean = np.bincount(track, errors) / np.bincount(track)
    r, t = orbit.cameras(zero)
    centers = -(r.transpose(0, 2, 1) @ t)
    rays = xyz[track] - centers[view]
    rays /= np.linalg.norm(rays, axis=1, keepdims=True)
    _, starts = np.unique(track, return_index=True)
    # training_tracks groups observations by track ID.
    angles = np.asarray([np.arccos(np.clip((group @ group.T).min(), -1, 1))
                         for group in np.split(rays, starts[1:])])
    return (mean <= 1.5) & (angles >= np.deg2rad(5))


def label_mask(shape, polygons):
    mask = np.zeros(shape, np.uint8)
    cv2.fillPoly(mask, [np.asarray(poly, np.int32) for poly in polygons], 1)
    return mask != 0


def audit(project, split, marks, observed, baseline, protected):
    size = tuple(marks["size"])
    names, orbit, intrinsic = load_pose_model(project)
    held = holdout_indices(names, split)
    if not marks["frames"].keys() <= set(split["held_out"]):
        raise ValueError("The scoring frames must be held out")
    database = project / "temp/colmap_features/database.db"
    coordinates, pairs = load_matches(database, names)
    xyz, view, track, pixels, _, counts = training_tracks(orbit, intrinsic, coordinates, pairs, held)
    if held & set(view):
        raise ValueError("A held-out observation leaked into sparse triangulation")
    qualified = qualified_tracks(orbit, intrinsic, xyz, view, track, pixels)
    r, t = orbit.cameras(np.zeros(3))
    cameras = load_cameras(project / "temp/dense/sparse", size)
    _, width, height, *_ = camera_parameters(project / "temp/sparse/0")
    sx, sy = size[0] / int(width), size[1] / int(height)
    f, cx, cy = intrinsic
    expected_k = np.array([[f*sx, 0, cx*sx-.5], [0, f*sy, cy*sy-.5], [0, 0, 1]])
    meshes = [read_mesh(path) for path in (observed, baseline, protected)]
    rows = {}
    modes = {"qualified": (qualified, 1.5, .02),
             "qualified_wide": (qualified, 3., .04),
             "all_wide": (np.ones(len(xyz), dtype=bool), 3., .04)}
    for frame, labels in marks["frames"].items():
        rotation, translation, k = cameras[frame]
        index = names.index(frame)
        if not (np.allclose(rotation, r[index], atol=3e-8) and
                np.allclose(translation, t, atol=1e-8) and np.allclose(k, expected_k)):
            raise ValueError(f"Dense and sparse cameras disagree: {frame}")
        before, after, guard = [raster_depth(v @ rotation.T + translation, f, k, size)
                                for v, f in meshes]
        spoke, opening = [label_mask(after.shape, labels[region]) for region in ("spoke", "opening")]
        regions = {
            "lost_spoke": (spoke & ~np.isfinite(after), before),
            "retained_spoke": (spoke, after),
            "remaining_opening": (opening, after),
            "reblocked_opening": (opening & ~np.isfinite(after), guard),
        }
        camera = xyz @ rotation.T + translation
        visible = np.isfinite(camera).all(axis=1) & (camera[:, 2] > 0)
        rows[frame] = {}
        for name, (include, radius, tolerance) in modes.items():
            points = camera[include & visible]
            z = points[:, 2]
            xy = (points @ k.T)[:, :2] / z[:, None]
            rows[frame][name] = {
                tag: region_support(mask, surface, xy, z, radius, tolerance)
                for tag, (mask, surface) in regions.items()
            }
    totals = {
        name: {tag: {metric: sum(row[name][tag][metric] for row in rows.values())
                     for metric in ("pixels", "near_projection", "depth_matched")}
               for tag in regions}
        for name in modes
    }
    return {"training": len(split["training"]), "held_out": split["held_out"],
            "triangulated": counts, "qualified_tracks": int(qualified.sum()),
            "totals": totals, "frames": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "split", "annotations", "observed", "baseline", "protected"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    split = json.loads(args.split.read_text())
    marks = json.loads(args.annotations.read_text())
    result = audit(args.project.resolve(), split, marks, args.observed, args.baseline, args.protected)
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
