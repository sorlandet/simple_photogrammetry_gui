"""Re-trim the frozen SSR meshes with an extra BRIA background margin."""

import argparse
from filecmp import cmp
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from mask_trim import MIN_COMPONENT_AREA
from score_edges import baseline_pairs, edge_coverage
from score_mesh import score
from sparse_support import label_mask
from turntable_free_space import _separated_support, load_rgb_fusion_inputs
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import _read_triangle_ply, free_space_votes, write_face_subset


MARGINS = (0, 4, 8)


def mask_margin_rejections(vertices, faces, views, margin):
    """Require two separated views clear over the 3×3 footprint plus a margin."""
    if not isinstance(margin, int) or margin < 0:
        raise ValueError("Expected a nonnegative whole-pixel margin")
    width = 3 + 2 * margin
    kernel = np.ones((width, width), dtype=np.uint8)

    def limits():
        for angle, projection, background in views:
            core = cv2.erode(background.astype(np.uint8), kernel,
                             borderType=cv2.BORDER_CONSTANT, borderValue=0)
            yield angle, projection, np.where(core, np.inf, 0)

    return _separated_support(free_space_votes(vertices, faces, limits()))


def opening_changes(labels, raster, variants):
    """Measure whole-ray change against baseline, not just first-face removal."""
    results = {name: {} for name in variants}
    for frame, regions in labels["frames"].items():
        stem = Path(frame).stem
        base = np.load(raster / f"baseline-{stem}.npy")
        opening = label_mask(base.shape, regions["opening"])
        blocked = np.isfinite(base[opening])
        for name in variants:
            depth = np.load(raster / f"{name}-{stem}.npy")[opening]
            still_blocked = np.isfinite(depth)
            if np.any(still_blocked & ~blocked):
                raise ValueError("A delete-only trim cannot newly block an opening")
            results[name][frame] = int((blocked & ~still_blocked).sum())
    return results


def evaluate(project, rgb, archived, annotations, tracks, output, edge_labels=None):
    marks, probe_tracks, split = (json.loads(path.read_text()) for path in (annotations, tracks, rgb / "split.json"))
    validate_holdout(split, marks["frames"])
    edges = json.loads(edge_labels.read_text()) if edge_labels else None
    if edges and (edges["size"] != marks["size"] or not edges["frames"].keys() <= marks["frames"].keys()):
        raise ValueError("Edge labels must share the held-out frames and resolution")
    output.mkdir(parents=True)

    # Freeze the mixed RGB/depth trim. Apply the new rule before components so it
    # starts from the same triangles and uses the same area cutoff as the first A/B.
    pre_components = archived / "baseline-trimmed.ply"
    baseline = output / "baseline.ply"
    filter_components(pre_components, baseline, min_area=MIN_COMPONENT_AREA)
    if not cmp(baseline, archived / "baseline.ply", shallow=False):
        raise ValueError("Baseline replay differs from the archived mesh")
    header, props, faces = _read_triangle_ply(pre_components)
    xyz = np.column_stack([props[axis] for axis in "xyz"])
    _, rgb_views, masks, _ = load_rgb_fusion_inputs(project, rgb)
    views = [(angle, projection, mask) for (angle, projection, _), mask in zip(rgb_views, masks, strict=True)]
    candidates = np.arange(len(faces))
    meshes = {"baseline": baseline}
    counts = {"baseline": 0}
    for margin in MARGINS:
        # A stricter margin cannot add a vote. Compact the still-eligible set.
        used, local = np.unique(faces[candidates], return_inverse=True)
        reject = mask_margin_rejections(xyz[used], local.reshape(-1, 3), views, margin)
        candidates = candidates[reject]
        keep = np.ones(len(faces), dtype=bool)
        keep[candidates] = False
        name = f"margin_{margin}"
        trimmed, cleaned = output / f"{name}-trimmed.ply", output / f"{name}.ply"
        write_face_subset(trimmed, header, props, faces[keep])
        filter_components(trimmed, cleaned, min_area=MIN_COMPONENT_AREA)
        if margin == 0 and not cmp(cleaned, archived / "mask.ply", shallow=False):
            raise ValueError("Zero-margin BRIA replay differs from the archived mesh")
        meshes[name] = cleaned
        counts[name] = len(candidates)
        print(f"{output.name}: margin {margin}, {len(candidates):,} additional face rejections", flush=True)

    raster = output / "raster"
    raster.mkdir()
    report = score(project, split, marks, probe_tracks, meshes, raster)
    opened = opening_changes(marks, raster, meshes)
    paired = baseline_pairs(split, probe_tracks, raster, meshes)
    edge_rows = edge_coverage(project, edges, raster, meshes) if edges else None
    for name, row in report["variants"].items():
        row["newly_open_pixels_by_frame"] = opened[name]
        row["newly_open_pixels"] = sum(opened[name].values())
        row["paired_depth_against_baseline"] = paired[name]
        if edge_rows:
            frames = edge_rows[name]
            row["edges"] = {key: sum(frame[key] for frame in frames.values())
                            for key in next(iter(frames.values()))}
            row["edge_frames"] = frames
    report.update(margins_grid_px=MARGINS, additional_rejected_before_components=counts,
                  baseline_and_zero_match_archive=True, min_component_area=MIN_COMPONENT_AREA)
    (output / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "rgb", "archived", "annotations", "tracks", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--edge-labels", type=Path)
    cv2.setNumThreads(1)
    evaluate(**vars(parser.parse_args()))


if __name__ == "__main__":
    main()
