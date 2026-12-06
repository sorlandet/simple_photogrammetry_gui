"""Trace RGB motion at the PCL depth samples that support held-out mesh hits."""

import argparse
from collections import Counter
import json
from pathlib import Path

import cv2
import numpy as np

from opening_rays import FACE_BAND, unproject_hits
from turntable_free_space import _angle_distance, _project_pixels, _read_image
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _confirmed_views


CLASSES = ("static", "rotating", "other", "unresolved")


def supporting_pixels(xyz, projection, samples, tolerance):
    _, x, y, z = _project_pixels(xyz, projection, samples.shape)
    depth = samples[y, x]
    agrees = (depth > 0) & (np.abs(depth - z) <= tolerance)
    xy = np.unique(np.column_stack((x[agrees], y[agrees])), axis=0)
    return xy, samples[xy[:, 1], xy[:, 0]]


def classify_motion(start, expected, tracked, reliable):
    static_error = np.linalg.norm(tracked - start, axis=1)
    rotation_error = np.linalg.norm(tracked - expected, axis=1)
    predicted_move = np.linalg.norm(expected - start, axis=1)
    eligible = reliable & np.isfinite(static_error) & np.isfinite(rotation_error) & (predicted_move >= 4.)
    labels = np.full(len(start), "unresolved", dtype="<U10")
    labels[eligible & (static_error <= 1.5) & (rotation_error >= 3.)] = "static"
    labels[eligible & (rotation_error <= 1.5) & (static_error >= 3.)] = "rotating"
    labels[eligible & (static_error >= 3.) & (rotation_error >= 3.)] = "other"
    return labels


def endpoint_geometry(start, endpoint, camera, target):
    """Measure distance to the rotated source ray and solve for a compatible depth."""
    r1, t1, k1 = camera
    r2, t2, k2 = target
    relative = r2 @ r1.T
    baseline = t2 - relative @ t1
    source = np.column_stack((start, np.ones(len(start))))
    observed = np.column_stack((endpoint, np.ones(len(endpoint))))
    direction = source @ np.linalg.inv(k1).T @ relative.T
    line = np.cross(baseline, direction) @ np.linalg.inv(k2)
    norm = np.linalg.norm(line[:, :2], axis=1)
    distance = np.divide(np.abs(np.sum(line * observed, axis=1)), norm,
                         out=np.full(len(norm), np.inf), where=norm > 1e-9)
    normalized = (observed @ np.linalg.inv(k2).T)[:, :2]
    lhs = direction[:, :2] - normalized * direction[:, 2, None]
    rhs = normalized * baseline[2] - baseline[:2]
    denominator = np.sum(lhs * lhs, axis=1)
    depth = np.divide(np.sum(lhs * rhs, axis=1), denominator,
                      out=np.full(len(norm), np.nan), where=denominator > 1e-9)
    in_front = (depth > 0) & (direction[:, 2] * depth + baseline[2] > 0)
    return distance, np.where(in_front, depth, np.nan)


def track_path(images, xy):
    end = np.asarray(xy, dtype=np.float32).copy()
    valid = np.ones(len(xy), dtype=bool)
    settings = dict(winSize=(15, 15), maxLevel=2, minEigThreshold=.0001,
                    criteria=(cv2.TERM_CRITERIA_COUNT | cv2.TERM_CRITERIA_EPS, 30, .01))
    for before, after in zip(images, images[1:]):
        keep = np.flatnonzero(valid)
        if not len(keep):
            break
        here = end[keep, None, :]
        there, status, error = cv2.calcOpticalFlowPyrLK(before, after, here, None, **settings)
        ok = status.ravel().astype(bool) & np.isfinite(there[:, 0]).all(axis=1) & (error.ravel() <= 12)
        valid[keep[~ok]] = False
        if not ok.any():
            continue
        back, checked, _ = cv2.calcOpticalFlowPyrLK(after, before, there[ok], None, **settings)
        cycle = np.linalg.norm(back[:, 0] - here[ok, 0], axis=1)
        valid[keep[ok]] = checked.ravel().astype(bool) & np.isfinite(cycle) & (cycle <= .75)
        end[keep[ok]] = there[ok, 0]
    return end, valid


def comparable_rays(rays, *, radius=(.33, .45)):
    if "bridge_xyz" in rays:
        groups = {"bridge": rays["bridge_xyz"], "spokes": rays["spokes_xyz"]}
    else:
        groups = {"bridge": rays["openings_1"][:, 2:5],
                  "spokes": np.concatenate([rays[f"spokes_{i}"][:, 2:5] for i in (1, 2, 3)])}
    for label, xyz in groups.items():
        radial = np.linalg.norm(xyz[:, :2], axis=1)
        axial = xyz[:, 2]
        keep = (radial >= radius[0]) & (radial <= radius[1]) & (axial >= FACE_BAND[0]) & (axial <= FACE_BAND[1])
        groups[label] = xyz[keep]
    return groups


def audit(project, run, rays_path, *, steps=3):
    rgb = run / "rgb"
    split = json.loads((rgb / "split.json").read_text())
    trained, held = set(split["training"]), set(split["held_out"])
    if trained & held:
        raise ValueError("Training and held-out frames overlap")
    _, confirmed = _confirmed_views(rgb, run / "pcl.ply", run / "pcl.json")
    names = {angle: name for name, angle in split["angles_degrees"].items() if name in trained}
    if len(names) != len(trained) or not all(angle in names for angle, _, _ in confirmed):
        raise ValueError("Expected one distinct capture angle for each training frame")
    depths = {names[angle]: (projection, depth) for angle, projection, depth in confirmed}
    size = confirmed[0][2].shape[::-1]
    cameras = load_cameras(project / "temp/dense/sparse", size)
    order = {int(Path(name).stem.split("_")[-1]): name for name in trained}
    images = {name: cv2.resize(_read_image(rgb / "dense/images" / name, cv2.IMREAD_GRAYSCALE),
                               size, interpolation=cv2.INTER_AREA) for name in trained}
    with np.load(rays_path) as rays:
        groups = comparable_rays(rays)

    results = {}
    for label, xyz in groups.items():
        counts, both, other_geometry, by_view, samples = Counter(), Counter(), Counter(), [], []
        for index, source in sorted(order.items()):
            if source not in depths:
                continue
            projection, depth_values = depths[source]
            rotation, translation, k = cameras[source]
            if not np.allclose(k @ np.column_stack((rotation, translation)), projection, rtol=1e-6, atol=1e-4):
                raise ValueError(f"RGB and depth projection disagree: {source}")
            xy, depth = supporting_pixels(xyz, projection, depth_values, .02)
            if not len(xy):
                continue
            world = unproject_hits(xy, depth, rotation, translation, k)
            view_counts = Counter()
            for direction in (-1, 1):
                path = [order.get(index + i * direction) for i in range(steps + 1)]
                if None in path:
                    continue
                if not all(0 < _angle_distance(split["angles_degrees"][a], split["angles_degrees"][b]) <= 10
                           for a, b in zip(path, path[1:])):
                    continue
                target = path[-1]
                r, t, intrinsics = cameras[target]
                target_points = world @ r.T + t
                expected = (target_points @ intrinsics.T)[:, :2] / target_points[:, 2, None]
                end, good = track_path([images[name] for name in path], xy)
                in_frame = (target_points[:, 2] > 0) & ((expected >= 0) & (expected < size)).all(axis=1)
                categories = classify_motion(xy, expected, end, good & in_frame)
                view_counts.update(categories.tolist())
                other = categories == "other"
                if other.any():
                    line, alternative = endpoint_geometry(xy[other], end[other], cameras[source], cameras[target])
                    on_ray = line <= 1.
                    other_geometry["on_ray"] += int(on_ray.sum())
                    other_geometry["off_ray"] += int((~on_ray).sum())
                    other_geometry["on_ray_other_depth"] += int(
                        (on_ray & np.isfinite(alternative) & (np.abs(alternative - depth[other]) > .02)).sum())
                if target in depths:
                    proj, samples_at_target = depths[target]
                    i, x, y, z = _project_pixels(world, proj, samples_at_target.shape)
                    sample = samples_at_target[y, x]
                    same_layer = (sample > 0) & (np.abs(sample - z) <= .02)
                    both.update(categories[i[same_layer]].tolist())
                for category in CLASSES[:-1]:
                    chosen = np.flatnonzero(categories == category)
                    if len(chosen):
                        j = int(chosen[len(chosen)//2])
                        samples.append({"category": category, "source": source, "target": target,
                                        "start": xy[j].tolist(), "tracked": end[j].tolist(),
                                        "expected": expected[j].tolist()})
            counts.update(view_counts)
            by_view.append({"frame": source, "pcl_seeds": len(xy), "paths": dict(view_counts)})
        results[label] = {"held_out_surface_rays": len(xyz),
                          "pcl_seeds": sum(row["pcl_seeds"] for row in by_view),
                          "paths": {category: counts[category] for category in CLASSES},
                          "paths_with_pcl_at_both_ends": {category: both[category] for category in CLASSES},
                          "other_motion_geometry": dict(other_geometry), "by_view": by_view, "samples": samples}
    return {"training_views": len(trained), "steps": steps,
            "radius": [.33, .45], "matched_pcl_depth_tolerance": .02, "groups": results}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "run", "rays"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--steps", type=int, default=3)
    args = parser.parse_args()
    if args.steps < 1:
        parser.error("--steps must be positive")
    cv2.setNumThreads(1)
    result = audit(args.project, args.run, args.rays, steps=args.steps)
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
