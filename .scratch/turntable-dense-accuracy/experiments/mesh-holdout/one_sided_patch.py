"""Compare frozen depth hypotheses using complete and contour-separated RGB windows."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np
from scipy.ndimage import binary_propagation
from scipy.stats import rankdata

from training_motion import comparable_rays, supporting_pixels
from turntable_free_space import _angle_distance, _depth_header, _depth_map, _read_image, depth_view_ids, load_depth_inputs
from turntable_holdout import _image_rows
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _confirmed_views


OFFSETS = np.array([(x, y) for y in range(-4, 5) for x in range(-4, 5)])
DEPTH_OFFSETS = np.array([-.06, 0., .06])
MODES = ("full", "count_matched", "one_side")


def center_side(edges):
    """Retain the four-connected pixels reachable without crossing a contour."""
    seed = np.zeros_like(edges, dtype=bool)
    y, x = (size // 2 for size in edges.shape[1:])
    seed[:, y, x] = ~edges[:, y, x]
    neighbors = np.zeros((3, 3, 3), dtype=bool)
    neighbors[1, 1, :] = True
    neighbors[1, :, 1] = True
    return binary_propagation(seed, structure=neighbors, mask=~edges)


def masked_ncc(reference, target, use):
    """Uniform ZNCC, leaving flat or empty patches unscored."""
    count = use.sum(axis=-1)
    divisor = np.maximum(count, 1)[..., None]
    a = np.where(use, reference - np.sum(use * reference, axis=-1)[..., None] / divisor, 0)
    b = np.where(use, target - np.sum(use * target, axis=-1)[..., None] / divisor, 0)
    av = (a * a).sum(axis=-1)
    bv = (b * b).sum(axis=-1)
    return np.divide((a*b).sum(axis=-1), np.sqrt(av*bv), out=np.full(count.shape, np.nan),
                     where=(count > 0) & (av >= 9*count) & (bv >= 9*count))


def decode_normals(packed):
    x, y = (packed.astype(np.float64) / 32767.).T
    z = 1. - np.abs(x) - np.abs(y)
    normal = np.column_stack((np.where(z >= 0, x, (1.-np.abs(y))*np.where(x < 0, -1, 1)),
                              np.where(z >= 0, y, (1.-np.abs(x))*np.where(y < 0, -1, 1)), z))
    normal /= np.linalg.norm(normal, axis=1, keepdims=True)
    normal[np.all(packed == -32768, axis=1)] = 0
    return normal


def plane_warp(xy, depth, normals, offsets, source, target):
    """Intersect the source patch rays with the frozen local depth plane."""
    r1, t1, k1 = source
    r2, t2, k2 = target
    patch = xy[:, None, :] + offsets
    rays = np.concatenate((patch, np.ones(patch.shape[:2] + (1,))), axis=2) @ np.linalg.inv(k1).T
    center = np.column_stack((xy, np.ones(len(xy)))) @ np.linalg.inv(k1).T
    plane = np.sum(center*normals, axis=1) * depth
    denom = np.einsum("npi,ni->np", rays, normals)
    z = np.divide(plane[:, None], denom, where=np.abs(denom) > 1e-6, out=np.full_like(denom, np.nan))
    camera = (rays*z[..., None]-t1) @ r1 @ r2.T+t2
    projected = camera @ k2.T
    with np.errstate(divide="ignore", invalid="ignore"):
        location = projected[..., :2] / projected[..., 2, None]
    return location, np.where(z > 0, camera[..., 2], np.nan)


def sample(image, xy, mode):
    xy = xy.astype(np.float32)
    return cv2.remap(image, xy[..., 0], xy[..., 1], mode, borderMode=cv2.BORDER_CONSTANT)


def scores_for_pair(xy, depth, normals, source, target):
    src_camera, src_gray, src_edges, _ = source
    dst_camera, dst_gray, dst_edges, dst_depth = target
    src_xy = xy[:, None, :] + OFFSETS
    h, w = src_gray.shape
    complete = ((src_xy >= 0) & (src_xy < [w, h])).all(axis=(1, 2))
    projections = [plane_warp(xy, depth+d, normals, OFFSETS, src_camera, dst_camera) for d in DEPTH_OFFSETS]
    for location, z in projections:
        complete &= (z > 0).all(axis=1) & ((location >= 0) & (location < [w-1, h-1])).all(axis=(1, 2))
    ids = np.flatnonzero(complete)
    result = np.full((len(xy), len(MODES), len(DEPTH_OFFSETS)), np.nan)
    if not len(ids):
        return result, np.zeros(len(xy), dtype=bool)
    center = len(OFFSETS)//2
    pixel = np.rint(projections[1][0][ids, center]).astype(int)
    observed = dst_depth[pixel[:, 1], pixel[:, 0]]
    # A demonstrably closer depth can occlude the tested point. Missing depth is unknown.
    visible = ~((observed > 0) & (projections[1][1][ids, center] > 1.02*observed))
    ids = ids[visible]
    visible_pairs = np.zeros(len(xy), dtype=bool)
    visible_pairs[ids] = True
    if not len(ids):
        return result, visible_pairs
    src_xy = src_xy[ids]
    reference = src_gray[src_xy[..., 1], src_xy[..., 0]]
    masks = center_side((src_edges[src_xy[..., 1], src_xy[..., 0]] != 0).reshape(-1, 9, 9))
    values = []
    for location, _ in projections:
        projected = location[ids]
        values.append(sample(dst_gray, projected, cv2.INTER_LINEAR))
        edges = sample(dst_edges, projected, cv2.INTER_NEAREST) != 0
        masks &= center_side(edges.reshape(-1, 9, 9))
    one_side = masks.reshape(len(ids), -1)
    count = one_side.sum(axis=1)
    priority = np.argsort(np.argsort(np.sum(OFFSETS**2, axis=1), kind="stable"))
    center_count = priority[None, :] < count[:, None]
    for index, mask in enumerate((np.ones_like(one_side), center_count, one_side)):
        for offset, value in enumerate(values):
            result[ids, index, offset] = masked_ncc(reference, value, mask)
    result[ids[count < 24], 1:] = np.nan
    return result, visible_pairs


def detect_auc(positive, negative):
    rank = rankdata(np.r_[positive, negative])
    n, m = len(positive), len(negative)
    return float((rank[:n].sum() - n*(n+1)/2)/(n*m)) if n and m else None


def audit(project, run, rays_path, pair_mode="native", sample_scores=None, *, radius=(.33, .45)):
    rgb = run / "rgb"
    split = json.loads((rgb / "split.json").read_text())
    training, held = set(split["training"]), set(split["held_out"])
    entries, _ = load_depth_inputs(rgb)
    _, pcl = _confirmed_views(rgb, run / "pcl.ply", run / "pcl.json")
    angle_names = {angle: n for n, angle in split["angles_degrees"].items() if n in training}
    pcl = {angle_names[a]: (p, z) for a, p, z in pcl}
    image_ids = {int(row.split()[0]): n for _, n, row, _ in _image_rows(rgb / "dense/sparse/images.txt")}
    if set(image_ids.values()) != training or held & training:
        raise ValueError("Stereo views must be exactly the training partition")
    size = next(iter(entries.values()))[2].shape[::-1]
    cameras = load_cameras(project / "temp/dense/sparse", size)
    inputs = {}
    for name, (_, raw, stored, projection) in entries.items():
        _, _, scale, k, r, center = _depth_map(raw)
        if not all(np.allclose(a, b, rtol=1e-6, atol=1e-5)
                   for a, b in zip(cameras[name], (r, -r@center, k), strict=True)):
            raise ValueError(f"RGB and depth camera disagree: {name}")
        ids = depth_view_ids(raw)
        if ids[0] not in image_ids or image_ids[ids[0]] != name or not set(ids) <= image_ids.keys():
            raise ValueError(f"Invalid stereo-views header: {name}")
        if raw[:2] != b"D2" or not raw[2] & 2:
            raise ValueError("This experiment expects packed OpenMVS normals")
        _, _, header = _depth_header(raw, True)
        packed = np.frombuffer(raw, "<i2", count=stored.size*2, offset=header+21*8+stored.size*2)
        gray = cv2.resize(_read_image(rgb / "dense/images" / name, cv2.IMREAD_GRAYSCALE),
                          size, interpolation=cv2.INTER_AREA)
        edges = cv2.Canny(cv2.GaussianBlur(gray, (3, 3), .7), 35, 75, L2gradient=True)
        targets = [image_ids[i] for i in ids[1:]]
        if pair_mode == "angular":
            angles = split["angles_degrees"]
            targets = [n for n in sorted(training - set(targets))
                       if 30 <= _angle_distance(angles[name], angles[n]) <= 60]
        inputs[name] = ((cameras[name], gray, edges, stored.astype(np.float32)*scale),
                        packed.reshape(stored.shape+(2,)), targets)

    with np.load(rays_path) as rays:
        groups = comparable_rays(rays, radius=radius)
    pool = {}
    counts = {}
    for label, xyz in groups.items():
        rows = []
        totals = dict(source_pixels=0, potential_pairs=0, visible_pairs=0, full_scored_pairs=0,
                      common_pairs=0, common_source_pixels=0)
        for name, (projection, depth_map) in pcl.items():
            xy, depth = supporting_pixels(xyz, projection, depth_map, .02)
            if not len(xy):
                continue
            info, packed, targets = inputs[name]
            normals = decode_normals(packed[xy[:, 1], xy[:, 0]])
            scores = []
            totals["source_pixels"] += len(xy)
            for target in targets:
                examined, visible = scores_for_pair(xy, depth, normals, info, inputs[target][0])
                scores.append(examined)
                totals["potential_pairs"] += len(xy)
                totals["visible_pairs"] += int(visible.sum())
                totals["full_scored_pairs"] += int(np.isfinite(examined[:, 0]).all(axis=-1).sum())
            if not scores:
                continue
            scores = np.array(scores)
            valid = np.isfinite(scores).all(axis=(2, 3))
            totals["common_pairs"] += int(valid.sum())
            eligible = np.flatnonzero(valid.sum(axis=0) >= 2)
            totals["common_source_pixels"] += len(eligible)
            for i in eligible:
                same_pairs = scores[valid[:, i], i]
                ncc = same_pairs[:, :, 1]
                margin = ncc - same_pairs[:, :, (0, 2)].max(axis=-1)
                rows.append(np.median(np.stack((ncc, margin), axis=-1), axis=0))
        pool[label] = np.asarray(rows).reshape(-1, len(MODES), 2)
        counts[label] = totals
    if sample_scores is not None:
        np.savez_compressed(sample_scores, **pool, modes=MODES, features=("ncc", "margin"))

    metrics = {}
    for mode, name in enumerate(MODES):
        metrics[name] = {}
        for col, feature in enumerate(("ncc", "margin")):
            spoke, bridge = (pool[label][:, mode, col] for label in ("spokes", "bridge"))
            cutoff = float(np.quantile(spoke, .05)) if len(spoke) else None
            metrics[name][feature] = {
                "auc_spoke_over_bridge": detect_auc(spoke, bridge),
                "spoke_median": float(np.median(spoke)) if len(spoke) else None,
                "bridge_median": float(np.median(bridge)) if len(bridge) else None,
                "within_run_cutoff_for_95pct_spoke_retention": cutoff,
                "bridge_rejected_fraction_at_cutoff": float(np.mean(bridge < cutoff))
                if len(bridge) and cutoff is not None else None,
            }
    return {"pair_mode": pair_mode, "counts": counts, "metrics": metrics}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("project", "run", "rays"):
        parser.add_argument(arg, type=Path)
    parser.add_argument("--pairs", choices=("native", "angular"), default="native")
    parser.add_argument("--sample-scores", type=Path, help="save per-source-pixel scores for paired calibration")
    args = parser.parse_args()
    cv2.setNumThreads(1)
    result = audit(args.project, args.run, args.rays, args.pairs, args.sample_scores)
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
