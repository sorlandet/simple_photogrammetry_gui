"""Measure held-out openings, spoke interiors and true metal-edge bands."""

import argparse
import json
from pathlib import Path

import numpy as np

from opening_rays import FACE_BAND, unproject_hits
from score_mesh import paired_errors, score, select_probes
from sparse_support import label_mask
from turntable_spoke_symmetry import load_cameras


def edge_coverage(project, edge_labels, where, variants):
    size = edge_labels["size"]
    cameras = load_cameras(project / "temp/dense/sparse", size)
    rows = {name: {} for name in variants}
    for frame, labels in edge_labels["frames"].items():
        stem = Path(frame).stem
        baseline = np.load(where / f"baseline-{stem}.npy")
        shape = (size[1], size[0])
        mask = label_mask(shape, labels)
        y, x = np.nonzero(mask)
        rotation, translation, k = cameras[frame]
        for name in variants:
            candidate = np.load(where / f"{name}-{stem}.npy")
            z = candidate[y, x]
            hits = np.isfinite(z)
            base = baseline[y, x]
            in_both = np.isfinite(base) & hits
            close = np.abs(base[in_both] - z[in_both]) <= .02
            xyz = unproject_hits(np.column_stack((x[hits], y[hits])), z[hits], rotation, translation, k)
            in_band = (xyz[:, 2] >= FACE_BAND[0]) & (xyz[:, 2] <= FACE_BAND[1])
            rows[name][frame] = {"pixels": len(x), "hit": int(hits.sum()),
                                 "at_face_height": int(in_band.sum()),
                                 "baseline_hits": int(np.isfinite(base).sum()),
                                 "preserved_within_002": int(close.sum())}
    return rows


def baseline_pairs(split, tracks, raster, variants):
    probes = select_probes(tracks["frames"], set(split["held_out"]))
    errors = {}
    for name in variants:
        residual = []
        for frame, marks in probes.items():
            depth = np.load(raster / f"{name}-{Path(frame).stem}.npy")
            x, y = np.rint([mark["start"] for mark in marks]).astype(int).T
            residual.extend(depth[y, x] - [mark["reference_depth"] for mark in marks])
        errors[name] = np.asarray(residual)
    baseline = errors["baseline"]
    result = {}
    for name, residual in errors.items():
        pair = paired_errors({"baseline": baseline, "candidate": residual})
        result[name] = {"probes": int((np.isfinite(baseline) & np.isfinite(residual)).sum()),
                        "baseline_p90": pair["baseline"]["p90"],
                        "candidate_p90": pair["candidate"]["p90"]}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("project", "split", "annotations", "tracks", "edge_labels", "raster"):
        parser.add_argument(argument, type=Path)
    parser.add_argument("meshes", nargs="+", help="label=path, including a baseline")
    args = parser.parse_args()
    variants = {key: Path(path) for key, path in (item.split("=", 1) for item in args.meshes)}
    if "baseline" not in variants:
        parser.error("a baseline mesh is required")
    split, marks, tracks, edge_labels = (
        json.loads(p.read_text()) for p in (args.split, args.annotations, args.tracks, args.edge_labels))
    if not edge_labels["frames"].keys() <= marks["frames"].keys() or edge_labels["size"] != marks["size"]:
        parser.error("edge labels must share the same held-out frames and resolution")
    args.raster.mkdir(parents=True, exist_ok=True)
    report = score(args.project, split, marks, tracks, variants, args.raster)
    edges = edge_coverage(args.project, edge_labels, args.raster, variants)
    pairs = baseline_pairs(split, tracks, args.raster, variants)
    for name, row in report["variants"].items():
        row["edge_frames"] = edges[name]
        row["edges"] = {key: sum(frame[key] for frame in edges[name].values())
                        for key in next(iter(edges[name].values()))}
        row["baseline_paired_depth"] = pairs[name]
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
