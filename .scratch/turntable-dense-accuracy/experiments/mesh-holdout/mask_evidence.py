"""Audit existing masks as sources of turntable opening evidence."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from cross_sector_patch import validate_holdout
from sparse_support import label_mask
from symmetry_openings import RADIAL_BAND, audit_groups
from training_motion import comparable_rays
from turntable_colmap_features import camera_parameters, image_poses
from turntable_free_space import _read_image, load_rgb_fusion_inputs
from turntable_tsdf import _confirmed_views
from turntable_wheel_geometry import clip_mask, fit_wheel, read_dimensions


def conservative_background(mask, size):
    foreground = cv2.resize((mask > 0).astype(np.float32), size, interpolation=cv2.INTER_AREA)
    return foreground == 0


def count_background(mask, labels):
    report = {}
    for label, polygons in labels.items():
        region = label_mask(mask.shape, polygons)
        report[label] = {"pixels": int(region.sum()), "background": int((region & mask).sum())}
    return report


def fit_from_training(project, training, read_raw):
    model = project / "temp/sparse/0"
    camera, w, h, f, u, v = camera_parameters(model)
    if camera != "SIMPLE_PINHOLE":
        raise ValueError("Rim mask audit expects the SSR pinhole model")
    w, h, f, u, v = int(w), int(h), float(f), float(u), float(v)
    k = np.array([[f, 0, u-.5], [0, f, v-.5], [0, 0, 1.]])
    poses = image_poses(model)
    capture = json.loads((project / "turntable_capture.json").read_text())
    tilt_roll = np.deg2rad([capture["tilt_degrees"], capture["roll_degrees"]])
    dimensions = project / "wheel_geometry.json"
    settings = json.loads(dimensions.read_text()) if dimensions.is_file() else {}
    diameter, width, _ = read_dimensions(settings)
    width_ratio = None if diameter is None else 2 * width / diameter
    names = sorted(training)
    sample = np.linspace(0, len(names)-1, min(24, len(names)), dtype=int)
    masks = [read_raw(names[i]) for i in sample]
    if any(mask.shape != (h, w) for mask in masks):
        raise ValueError("Native masks differ from the saved pinhole grid")
    fit = fit_wheel(masks, k, width_ratio, [*poses[names[0]][4:], *tilt_roll])
    return fit


def audit(project, run, rays_path, annotations_path, edge_labels=None):
    rgb = run / "rgb"
    temp = project / "temp"
    labels = json.loads(annotations_path.read_text())
    split = json.loads((rgb / "split.json").read_text())
    validate_holdout(split, labels["frames"])
    if edge_labels is not None and (edge_labels["size"] != labels["size"]
            or edge_labels["frames"].keys() != labels["frames"].keys()):
        raise ValueError("Edge labels and opening polygons must share the held-out frames and grid")
    entries, evidence, bria_training, prepared_training = load_rgb_fusion_inputs(project, rgb)
    size = tuple(labels["size"])
    if any(view[2].shape != size[::-1] for view in evidence):
        raise ValueError("Masks and labels must share the same size")

    def raw_mask(name):
        return _read_image(temp / "image_masks" / f"{name}.png", cv2.IMREAD_GRAYSCALE)

    fit = fit_from_training(project, split["training"], raw_mask)

    def fitted_background(mask):
        return conservative_background(clip_mask(mask, fit.envelope, fit.padding), size)

    evaluation = {}
    for name, regions in labels["frames"].items():
        if edge_labels is not None:
            regions = {**regions, "metal_edge": edge_labels["frames"][name]}
        raw = raw_mask(name)
        prepared = _read_image(temp / "openmvs_masks" / f"{Path(name).stem}.mask.png", cv2.IMREAD_GRAYSCALE)
        masks = {"bria": conservative_background(raw, size),
                 "openmvs": cv2.resize(prepared, size, interpolation=cv2.INTER_NEAREST) == 0,
                 "rim": fitted_background(raw)}
        evaluation[name] = {key: count_background(mask, regions) for key, mask in masks.items()}
    totals = {key: {label: {field: sum(row[key][label][field] for row in evaluation.values())
                            for field in ("pixels", "background")}
                    for label in next(iter(evaluation.values()))[key]}
              for key in ("bria", "openmvs", "rim")}

    by_view = {"rgb": evidence, "bria": [], "openmvs": [], "rim": []}
    for name, (angle, projection, _), bria, prepared in zip(
            entries, evidence, bria_training, prepared_training, strict=True):
        by_view["bria"].append((angle, projection, bria))
        by_view["openmvs"].append((angle, projection, ~prepared))
        by_view["rim"].append((angle, projection, fitted_background(raw_mask(name))))
    _, depths = _confirmed_views(rgb, run / "pcl.ply", run / "pcl.json")
    with np.load(rays_path) as rays:
        groups = comparable_rays(rays, radius=RADIAL_BAND)
    symmetry = {key: audit_groups(groups, views, depths)["groups"] for key, views in by_view.items()}
    return {"evaluation": evaluation, "totals": totals, "symmetry": symmetry,
            "rim_fit_from_training": {"padding_px": fit.padding, "directions": fit.directions,
                                      "residual_p75_px": fit.residual_p75}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "run", "rays", "annotations"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--edge-labels", type=Path, help="use existing metal-edge labels on the same held-out frames")
    args = parser.parse_args()
    cv2.setNumThreads(1)
    edge_labels = json.loads(args.edge_labels.read_text()) if args.edge_labels else None
    report = audit(args.project, args.run, args.rays, args.annotations, edge_labels)
    print(json.dumps(report, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
