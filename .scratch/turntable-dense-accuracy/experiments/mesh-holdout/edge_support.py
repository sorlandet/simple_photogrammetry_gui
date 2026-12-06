"""Compare RGB-edge support filtering on frozen PCL-confirmed training depths."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from opening_rays import FACE_BAND, unproject_hits
from turntable_free_space import _read_image, load_rgb_fusion_inputs
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import _load_depth_space_views, _scaled_map_channels, trim_ply
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import _confirmed_views, reconstruct_from_views


RADIUS = (.33, .65)
STENCIL = [(x * d, y * d) for d in (2, 3, 4)
           for x, y in ((1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1))]


def same_side_rejections(lab, depths, clear, xy, seed_depth):
    """Find seeds whose own color side is mostly farther than their measured depth."""
    seed_depth = np.asarray(seed_depth)
    x, y = xy.T
    color = lab[y, x].astype(np.int16)
    near_same = np.zeros(len(x), dtype=np.uint8)
    far_same = np.zeros_like(near_same)
    near_other = np.zeros_like(near_same)
    for dx, dy in STENCIL:
        u, v = x + dx, y + dy
        i = np.flatnonzero((u >= 0) & (u < lab.shape[1]) & (v >= 0) & (v < lab.shape[0]))
        u, v = u[i], v[i]
        delta = lab[v, u].astype(np.int16) - color[i]
        color_distance = np.linalg.norm(delta, axis=1)
        observed = depths[v, u]
        residual = observed - seed_depth[i]
        close = (observed > 0) & (np.abs(residual) <= .02)
        farther = (observed > 0) & (residual >= np.maximum(.04, .015 * seed_depth[i]))
        same = color_distance <= 12
        other = color_distance >= 22
        near_same[i] += same & close
        far_same[i] += same & (farther | clear[v, u])
        near_other[i] += other & close
    return (far_same >= 3) & (near_other >= 2) & (near_same <= 1)


def edge_masks(image, measured, clear, xyz, xy, seeds):
    low, high = FACE_BAND
    radial = np.linalg.norm(xyz[:, :2], axis=1)
    band = (radial >= RADIUS[0]) & (radial <= RADIUS[1]) & (xyz[:, 2] >= low) & (xyz[:, 2] <= high)
    gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
    edges = cv2.Canny(cv2.GaussianBlur(gray, (3, 3), .7), 35, 75, L2gradient=True)
    near_edge = cv2.dilate(edges, np.ones((3, 3), np.uint8)) != 0
    x, y = xy.T
    strip = band & near_edge[y, x]
    selected = np.flatnonzero(strip)
    directional = np.zeros(len(x), dtype=bool)
    directional[selected] = same_side_rejections(
        cv2.cvtColor(image, cv2.COLOR_BGR2LAB), measured, clear, xy[selected], seeds[selected])
    return band, strip, directional


def filtered_views(project, run):
    rgb = run / "rgb"
    original_points, confirmed = _confirmed_views(rgb, run / "pcl.ply", run / "pcl.json")
    entries, evidence, _, _ = load_rgb_fusion_inputs(project, rgb)
    names = {angle: name for name, (angle, _, _) in zip(entries, evidence, strict=True)}
    clear = {angle: mask for angle, _, mask in evidence}
    size = confirmed[0][2].shape[::-1]
    cameras = load_cameras(project / "temp/dense/sparse", size)
    reports = {"directional": [], "strip": []}
    rng = np.random.default_rng(4836)
    groups = {"directional": [], "strip": [], "directional-random": [], "strip-random": []}
    for angle, projection, depth in confirmed:
        name = names[angle]
        image = cv2.resize(_read_image(rgb / "dense/images" / name, cv2.IMREAD_COLOR),
                           size, interpolation=cv2.INTER_AREA)
        rotation, translation, k = cameras[name]
        if not np.allclose(k @ np.column_stack((rotation, translation)), projection, rtol=1e-6, atol=1e-4):
            raise ValueError(f"RGB and depth projection disagree: {name}")
        y, x = np.nonzero(depth > 0)
        xy = np.column_stack((x, y))
        seeds = depth[y, x]
        xyz = unproject_hits(xy, seeds, rotation, translation, k)
        _, raw, stored, _ = entries[name]
        measured, confidence = _scaled_map_channels(raw, stored)
        trusted = np.where(confidence >= .65, measured, 0)
        band, strip, directional = edge_masks(image, trusted, clear[angle], xyz, xy, seeds)
        for mode, drop in (("directional", directional), ("strip", strip)):
            count = int(drop.sum())
            candidate = depth.copy()
            candidate[y[drop], x[drop]] = 0.
            groups[mode].append((angle, projection, candidate))
            random = depth.copy()
            indices = rng.choice(np.flatnonzero(band), size=count, replace=False)
            random[y[indices], x[indices]] = 0.
            groups[f"{mode}-random"].append((angle, projection, random))
            reports[mode].append({"frame": name, "dropped": count, "in_band": int(band.sum()),
                                  "all_seeds": len(seeds)})
    return original_points, confirmed, groups, reports, evidence


def compare(project, run, output, edge_helper, variants):
    output.mkdir(parents=True)
    points, confirmed, groups, reports, rgb_views = filtered_views(project, run)
    groups["replayed-baseline"] = confirmed
    (output / "seeds.json").write_text(json.dumps(reports, indent=2) + "\n")
    depth_views = list(_load_depth_space_views(run / "calibrated", run / "rgb", pcl_depth_edges=edge_helper))
    for name in variants:
        folder = output / name
        folder.mkdir()
        observed, trimmed, final = [folder / f"{key}.ply" for key in ("observed", "trimmed", "tsdf")]
        print(f"Reconstructing {name}", flush=True)
        result = reconstruct_from_views(points, groups[name], observed, .005, .06, recover_boundary="observed")
        trim = trim_ply(observed, trimmed, rgb_views, depth_views=depth_views, combine_free_space=True)
        components = filter_components(trimmed, final, min_area=.0004)
        report = {"surface": result, "trim": trim, "components": components}
        (folder / "report.json").write_text(json.dumps(report, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "run", "output", "edge_helper"):
        parser.add_argument(name, type=Path)
    parser.add_argument("variants", nargs="+", choices=("directional", "strip", "directional-random",
                                                        "strip-random", "replayed-baseline"))
    args = parser.parse_args()
    cv2.setNumThreads(1)
    compare(**vars(args))


if __name__ == "__main__":
    main()
