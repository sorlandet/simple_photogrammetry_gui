"""Check a frozen SSR patch-score threshold in independent angular folds."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from one_sided_patch import audit
from opening_rays import unproject_hits
from score_mesh import raster_depth, read_mesh
from sparse_support import label_mask
from turntable_spoke_symmetry import load_cameras


def transfer_counts(scores, total, threshold):
    values = np.asarray(scores)
    scored = values[np.isfinite(values)]
    if len(scored) > total:
        raise ValueError("More scores than available source pixels")
    rejected = int((scored < threshold).sum())
    return {"all": total, "scored": len(scored), "unscored": total-len(scored),
            "rejected": rejected, "scored_kept": len(scored)-rejected}


def validate_holdout(split, frames):
    held, train = set(split["held_out"]), set(split["training"])
    if held & train or not frames or not set(frames) <= held:
        raise ValueError("All evaluation regions must be in held out frames")


def recover_rays(project, labels, split, mesh, output):
    size = labels["size"]
    cameras = load_cameras(project / "temp/dense/sparse", size)
    vertices, faces = read_mesh(mesh)
    frames = labels["frames"]
    validate_holdout(split, frames)
    groups = {"bridge": [], "spokes": []}
    marked = {key: 0 for key in groups}
    for name, polygons in frames.items():
        r, t, k = cameras[name]
        depth = raster_depth(vertices @ r.T + t, faces, k, size)
        for key, label in (("bridge", "opening"), ("spokes", "spoke")):
            region = label_mask(depth.shape, polygons[label])
            marked[key] += int(region.sum())
            y, x = np.nonzero(region & np.isfinite(depth))
            groups[key].append(unproject_hits(np.column_stack((x, y)), depth[y, x], r, t, k))
    points = {key: np.concatenate(values) for key, values in groups.items()}
    np.savez_compressed(output, **{f"{key}_xyz": xyz for key, xyz in points.items()})
    return {key: {"marked": marked[key], "first_hits": len(points[key])} for key in groups}


def compare(project, run, mesh, labels_path, calibration_path, output, radius):
    labels = json.loads(labels_path.read_text())
    split = json.loads((run / "rgb/split.json").read_text())
    thresholds = json.loads(calibration_path.read_text())["angular_transfer_first_to_repeat"]
    output.mkdir(parents=True)
    rays = output / "evaluation-rays.npz"
    samples = output / "angular-scores.npz"
    counts = recover_rays(project, labels, split, mesh, rays)
    report = audit(project, run, rays, "angular", samples, radius=radius)
    transfer = {}
    with np.load(samples) as scores:
        for i, mode in enumerate(scores["modes"]):
            transfer[mode] = {}
            for j, feature in enumerate(scores["features"]):
                threshold = thresholds[mode][feature]["threshold"]
                transfer[mode][feature] = {
                    "threshold": threshold,
                    **{group: transfer_counts(scores[group][:, i, j], report["counts"][group]["source_pixels"], threshold)
                       for group in ("bridge", "spokes")},
                }
    result = {"radius": list(radius), "evaluation_frame_count": len(labels["frames"]),
              "evaluation_rays_before_band": counts, **report, "frozen_threshold": transfer}
    (output / "report.json").write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "run", "mesh", "labels", "calibration", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--radius", type=float, nargs=2, default=(.33, .45))
    args = parser.parse_args()
    if not (0 < args.radius[0] < args.radius[1] and np.isfinite(args.radius).all()):
        parser.error("radius must be finite, positive and increasing")
    cv2.setNumThreads(1)
    compare(args.project, args.run, args.mesh, args.labels, args.calibration, args.output, args.radius)


if __name__ == "__main__":
    main()
