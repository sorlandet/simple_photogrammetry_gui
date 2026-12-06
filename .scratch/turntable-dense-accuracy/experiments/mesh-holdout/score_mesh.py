"""Compare frontmost mesh geometry on excluded turntable views."""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np

from turntable_spoke_symmetry import load_cameras


def raster_depth(camera_points, faces, intrinsics, size, *, return_faces=False):
    """Render camera-Z and optionally its source triangle at calibrated pixel centers."""
    width, height = size
    depth = np.full((height, width), np.inf)
    face_ids = np.full((height, width), len(faces), dtype=np.intp) if return_faces else None
    z = camera_points[:, 2]
    if np.any(~np.isfinite(camera_points)) or np.any(z <= 0):
        raise ValueError("Expected a finite mesh entirely in front of the camera")
    xy = ((camera_points @ intrinsics.T)[:, :2] / z[:, None])[faces]
    inv_z = (1 / z)[faces]
    lo = np.maximum(np.ceil(xy.min(axis=1)), 0).astype(np.intp)
    hi = np.minimum(np.floor(xy.max(axis=1)), [width - 1, height - 1]).astype(np.intp)
    extent = hi - lo + 1
    ab, ac = xy[:, 1] - xy[:, 0], xy[:, 2] - xy[:, 0]
    det = ab[:, 0] * ac[:, 1] - ab[:, 1] * ac[:, 0]
    use = np.flatnonzero((extent > 0).all(axis=1) & (np.abs(det) > 1e-8))
    counts = extent[use].prod(axis=1)
    end = np.r_[0, counts.cumsum()]
    start = 0
    while start < len(use):
        # Keep temporary arrays bounded even when triangles have very different sizes.
        stop = max(start + 1, np.searchsorted(end, end[start] + 250_000, side="right") - 1)
        face = np.repeat(use[start:stop], counts[start:stop])
        offset = np.arange(end[start], end[stop]) - np.repeat(end[start:stop], counts[start:stop])
        x = lo[face, 0] + offset % extent[face, 0]
        y = lo[face, 1] + offset // extent[face, 0]
        dx, dy = x - xy[face, 0, 0], y - xy[face, 0, 1]
        u = (dx * ac[face, 1] - dy * ac[face, 0]) / det[face]
        v = (ab[face, 0] * dy - ab[face, 1] * dx) / det[face]
        inside = (u >= 0) & (v >= 0) & (u + v <= 1)
        weights = np.column_stack((1 - u[inside] - v[inside], u[inside], v[inside]))
        sample = 1 / np.sum(inv_z[face[inside]] * weights, axis=1)
        pixels = y[inside], x[inside]
        if return_faces:
            closer = sample < depth[pixels]
            face_ids[pixels[0][closer], pixels[1][closer]] = len(faces)
        np.minimum.at(depth, pixels, sample)
        if return_faces:
            nearest = sample == depth[pixels]
            np.minimum.at(face_ids, (pixels[0][nearest], pixels[1][nearest]), face[inside][nearest])
        start = stop
    if return_faces:
        face_ids[~np.isfinite(depth)] = -1
        return depth, face_ids
    return depth


def select_probes(tracks, held_out):
    return {name: row["probes"] for name, row in sorted(tracks.items())
            if name in held_out and row["target"] in held_out and row["probes"]}


def paired_errors(errors):
    absolute = {name: np.abs(values) for name, values in errors.items()}
    paired = np.isfinite(list(absolute.values())).all(axis=0)
    return {
        name: {
            "matched": int(np.isfinite(values).sum()),
            "median": float(np.median(values[paired])) if paired.any() else None,
            "p90": float(np.percentile(values[paired], 90)) if paired.any() else None,
        }
        for name, values in absolute.items()
    }


def read_mesh(path):
    dtype = {"float": "<f4", "double": "<f8", "int": "<i4", "uchar": "u1"}
    with path.open("rb") as stream:
        if stream.readline().strip() != b"ply" or stream.readline().strip() != b"format binary_little_endian 1.0":
            raise ValueError(f"Expected a binary little-endian PLY: {path}")
        fields, counts = [], {}
        for line in stream:
            words = line.decode("ascii").split()
            if words == ["end_header"]:
                break
            if words[:1] == ["element"]:
                _, element, number = words
                counts[element] = int(number)
            elif words[:1] == ["property"]:
                if element == "vertex":
                    _, kind, name = words
                    fields.append((name, dtype[kind]))
                elif element == "face":
                    _, kind, count_kind, index_kind, _ = words
                    if kind != "list" or count_kind not in ("int", "uchar") or index_kind != "int":
                        raise ValueError(f"Unsupported face property: {path}")
                    face_dtype = [("size", dtype[count_kind]), ("indices", "<i4", (3,))]
        data = np.fromfile(stream, dtype=fields, count=counts["vertex"])
        faces = np.fromfile(stream, dtype=face_dtype, count=counts["face"])
        indices = faces["indices"]
        if (len(data) != counts["vertex"] or len(faces) != counts["face"]
                or np.any(faces["size"] != 3) or np.any(indices < 0)
                or np.any(indices >= len(data)) or stream.read(1)):
            raise ValueError(f"Expected complete triangle records: {path}")
    return np.column_stack([data[axis] for axis in "xyz"]), indices


def score(project, split, marks, tracks, meshes, depth_maps=None):
    held_out = set(split["held_out"])
    annotations, size = marks["frames"], tuple(marks["size"])
    if not annotations.keys() <= held_out or held_out & set(split["training"]):
        raise ValueError("Evaluation annotations must be excluded from the training views")
    if list(size) != tracks["image_size"]:
        raise ValueError("Annotations and depth probes must use the same image size")
    probes = select_probes(tracks["frames"], held_out)
    cameras = load_cameras(project / "temp/dense/sparse", size)
    report, errors = {}, {}
    for name, path in meshes.items():
        vertices, faces = read_mesh(path)
        counts, residuals = {}, []
        for frame in sorted(annotations.keys() | probes.keys()):
            rotation, translation, k = cameras[frame]
            depth = raster_depth(vertices @ rotation.T + translation, faces, k, size)
            if depth_maps is not None:
                np.save(depth_maps / f"{name}-{Path(frame).stem}.npy", depth)
            if frame in annotations:
                occupied = np.isfinite(depth)
                counts[frame] = {}
                for label, polygons in annotations[frame].items():
                    mask = np.zeros(depth.shape, np.uint8)
                    cv2.fillPoly(mask, [np.array(poly, np.int32) for poly in polygons], 1)
                    counts[frame][label] = {
                        "pixels": int(mask.sum()), "occupied": int(occupied[mask != 0].sum()),
                    }
            if frame in probes:
                x, y = np.rint([probe["start"] for probe in probes[frame]]).astype(int).T
                reference = [probe["reference_depth"] for probe in probes[frame]]
                residuals.extend(depth[y, x] - reference)
        coverage = {label: {
            field: sum(row[label][field] for row in counts.values())
            for field in ("occupied", "pixels")
        } for label in ("opening", "spoke")}
        report[name] = {"triangles": len(faces), "coverage": coverage, "frames": counts}
        errors[name] = residuals
    common = int(np.isfinite(list(errors.values())).all(axis=0).sum())
    for name, summary in paired_errors(errors).items():
        report[name]["depth"] = summary
    return {
        "sector_start_degrees": split["sector_start_degrees"],
        "sector_width_degrees": split["sector_width_degrees"],
        "training_views": len(split["training"]),
        "held_out": split["held_out"],
        "annotated_frames": sorted(annotations),
        "paired_probes": common,
        "available_probes": sum(map(len, probes.values())),
        "variants": report,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ("project", "split", "annotations", "tracks", "poisson", "tsdf"):
        parser.add_argument(argument, type=Path)
    parser.add_argument("--rgb-poisson", type=Path, help="include a Poisson control from RGB-filtered maps")
    parser.add_argument("--include-tsdf-stages", action="store_true",
                        help="also score observed.ply and trimmed.ply beside the final TSDF")
    parser.add_argument("--depth-maps", type=Path)
    args = parser.parse_args()
    if args.depth_maps is not None:
        args.depth_maps.mkdir(parents=True, exist_ok=True)
    split, marks, tracks = (json.loads(p.read_text()) for p in (args.split, args.annotations, args.tracks))
    variants = {"poisson": args.poisson, "tsdf": args.tsdf}
    if args.rgb_poisson is not None:
        variants["rgb_poisson"] = args.rgb_poisson
    if args.include_tsdf_stages:
        variants.update({stage: args.tsdf.with_name(f"{stage}.ply") for stage in ("observed", "trimmed")})
    result = score(args.project, split, marks, tracks, variants, args.depth_maps)
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
