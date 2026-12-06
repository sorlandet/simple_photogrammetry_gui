"""Trace BRIA triangle votes on frozen held-out opening and metal-edge rays."""

import argparse
import csv
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from score_mesh import raster_depth, read_mesh
from sparse_support import label_mask
from turntable_free_space import _project_pixels, _sector_bit, _separated_support, load_rgb_fusion_inputs
from turntable_mesh_free_space import free_space_votes, rgb_space_limits
from turntable_spoke_symmetry import load_cameras


SHIFT_RADII = (0, 1, 2, 4, 8)


def triangle_samples(triangles):
    middle = (triangles + triangles[:, [1, 2, 0]]) * .5
    return np.concatenate((triangles, middle, triangles.mean(axis=1, keepdims=True)), axis=1)


def grid_clearance(background):
    """Chessboard distance to foreground or off-image, in voting-grid pixels."""
    padded = np.pad(background.astype(np.uint8), 1)
    return cv2.distanceTransform(padded, cv2.DIST_C, 3)[1:-1, 1:-1]


def face_mask_clearance(triangles, projection, background):
    margin, _ = sample_mask_clearance(triangle_samples(triangles), projection, background)
    return margin.min(axis=1)


def sample_mask_clearance(samples, projection, background):
    flat = samples.reshape(-1, 3)
    indices, x, y, _ = _project_pixels(flat, projection, background.shape)
    margin = np.zeros(len(flat), dtype=np.float32)
    pixels = np.full((len(flat), 2), -1, dtype=np.int32)
    margin[indices] = grid_clearance(background)[y, x]
    pixels[indices] = np.column_stack((x, y))
    return margin.reshape(samples.shape[:2]), pixels.reshape(*samples.shape[:2], 2)


def evaluation_rays(project, experiment, labels, edge_labels, csv_log):
    size = labels["size"]
    cameras = load_cameras(project / "temp/dense/sparse", size)
    vertices, faces = read_mesh(experiment / "baseline.ply")
    rows = {}
    for frame, regions in labels["frames"].items():
        r, t, k = cameras[frame]
        stem = Path(frame).stem
        depth, ids = raster_depth(vertices @ r.T + t, faces, k, size, return_faces=True)
        baseline = np.load(experiment / "raster" / f"baseline-{stem}.npy")
        candidate = np.load(experiment / "raster" / f"mask-{stem}.npy")
        if not np.array_equal(depth, baseline):
            raise ValueError(f"The traced baseline raster differs from the archived one for {frame}")
        openings = label_mask(depth.shape, regions["opening"]) & np.isfinite(depth)
        edges = label_mask(depth.shape, edge_labels["frames"][frame]) & np.isfinite(depth)
        candidate_hit = np.isfinite(candidate)
        with np.errstate(invalid="ignore"):
            shifted = np.abs(depth - candidate) > .02
        groups = {
            "opening_cleared": openings & ~candidate_hit,
            "opening_still_blocked": openings & candidate_hit,
            "edge_lost": edges & ~candidate_hit,
            "edge_shifted": edges & candidate_hit & shifted,
            "edge_preserved": edges & candidate_hit & ~shifted,
        }
        rows[frame] = {}
        for group, hit in groups.items():
            y, x = np.nonzero(hit)
            rows[frame][group] = ids[y, x]
            csv_log.writerows(zip([frame] * len(x), [group] * len(x), x, y, ids[y, x], strict=True))
    return vertices, faces, rows


def background_components(mask):
    """A background island disconnected from the raster border is an internal hole."""
    count, components = cv2.connectedComponents(mask.astype(np.uint8), connectivity=8)
    border = np.concatenate((components[0], components[-1], components[:, 0], components[:, -1]))
    interior = np.ones(count, dtype=bool)
    interior[border] = False
    interior[0] = False
    return interior[components]


def trace_votes(project, source, vertices, faces, selected, csv_path):
    entries, views, bria, _ = load_rgb_fusion_inputs(project, source)
    samples = triangle_samples(vertices[faces[selected]])
    bits = np.zeros((len(SHIFT_RADII), len(selected)), dtype=np.uint16)
    inside_bits = np.zeros(len(selected), dtype=np.uint16)
    with csv_path.open("x", newline="") as stream:
        csv_log = csv.writer(stream)
        csv_log.writerow(("baseline_face_id", "training_frame", "angle_deg", "limiting_sample",
                          "grid_x", "grid_y", "native_x", "native_y", "clearance_grid_px", "inside_hole"))
        for name, (angle, projection, _), mask in zip(entries, views, bria, strict=True):
            margin, pixels = sample_mask_clearance(samples, projection, mask)
            least = margin.min(axis=1)
            bit = _sector_bit(angle)
            for i, shift in enumerate(SHIFT_RADII):
                bits[i, least > 1 + shift] |= bit
            voting = np.flatnonzero(least > 1)
            if not len(voting):
                continue
            inner = background_components(mask)
            coords = pixels[voting]
            in_hole = inner[coords[:, :, 1], coords[:, :, 0]].all(axis=1)
            inside_bits[voting[in_hole]] |= bit
            limit = margin[voting].argmin(axis=1)
            pixel = pixels[voting, limit]
            sample = samples[voting, limit]
            p = cv2.transform(sample.reshape(-1, 1, 3), projection).reshape(-1, 3)
            # The RGB loader has already checked the original image and BRIA grid coincide.
            native_mask = project / "temp/image_masks" / f"{name}.png"
            native = cv2.imread(str(native_mask), cv2.IMREAD_GRAYSCALE)
            if native is None:
                raise ValueError(f"Cannot read {native_mask}")
            native_xy = (p[:, :2] / p[:, 2:3] + .5) * (np.array(native.shape[::-1]) / mask.shape[::-1]) - .5
            csv_log.writerows(zip(selected[voting], [name] * len(voting), [angle] * len(voting),
                                  limit, *pixel.T, *native_xy.round(3).T, least[voting], in_hole, strict=True))
    expected = free_space_votes(vertices, faces[selected], rgb_space_limits(
        (angle, proj, mask) for (angle, proj, _), mask in zip(views, bria, strict=True)))
    if not np.array_equal(bits[0], expected):
        raise ValueError("Zero-shift BRIA vote bits differ from the original trim rule")
    return _separated_support(bits), _separated_support(inside_bits)


def audit(project, rgb, trim_run, annotations, edges, output):
    labels, edge_labels, split = (json.loads(p.read_text())
                                  for p in (annotations, edges, rgb / "split.json"))
    validate_holdout(split, labels["frames"])
    if edge_labels["size"] != labels["size"] or edge_labels["frames"].keys() != labels["frames"].keys():
        raise ValueError("Opening and edge labels must share the held-out frames and resolution")
    output.mkdir(parents=True)
    with (output / "evaluation-rays.csv").open("x", newline="") as stream:
        csv_log = csv.writer(stream)
        csv_log.writerow(("held_out_frame", "group", "x", "y", "baseline_face_id"))
        vertices, faces, rays = evaluation_rays(project, trim_run, labels, edge_labels, csv_log)
    selected = np.unique(np.concatenate([ids for frame in rays.values() for ids in frame.values()]))
    supported, inside = trace_votes(project, rgb, vertices, faces, selected, output / "training-votes.csv")

    def tally(ids):
        local = np.searchsorted(selected, ids)
        return {"rays": len(ids), "distinct_faces": len(np.unique(ids)),
                "bria_pair_by_shift_radius": supported[:, local].sum(axis=1).tolist(),
                "bria_pair_in_internal_holes": int(inside[local].sum())}

    groups = list(next(iter(rays.values())))
    report = {"shift_radii_grid_px": SHIFT_RADII, "baseline_raster_exact": True, "zero_shift_votes_exact": True,
              "annotated_frames": sorted(rays), "distinct_faces": len(selected),
              "groups": {group: tally(np.concatenate([row[group] for row in rays.values()])) for group in groups},
              "frames": {frame: {key: tally(ids) for key, ids in row.items()} for frame, row in rays.items()}}
    (output / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "rgb", "trim_run", "annotations", "edges", "output"):
        parser.add_argument(name, type=Path)
    cv2.setNumThreads(1)
    audit(**vars(parser.parse_args()))


if __name__ == "__main__":
    main()
