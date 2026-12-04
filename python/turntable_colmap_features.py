"""Build COLMAP features and sparse tracks using a project's saved turntable poses."""

import argparse
import json
import math
from pathlib import Path
import sqlite3
import statistics
import subprocess
import tempfile


def adjacent_pairs(names, *, cyclic):
    pairs = set()
    for index, first in enumerate(names):
        for offset in (1, 2, 3, 6):
            next_index = index + offset
            if cyclic:
                next_index %= len(names)
            if next_index < len(names) and next_index != index:
                pairs.add(tuple(sorted((first, names[next_index]))))
    return sorted(pairs)


def image_poses(model):
    poses = {}
    with (model / "images.txt").open() as lines:
        for line in lines:
            if not line.strip() or line.startswith("#"):
                continue
            fields = line.split(maxsplit=9)
            poses[fields[9].strip()] = tuple(map(float, fields[1:8]))
            next(lines)
    return poses


def camera_parameters(model):
    cameras = [
        line.split()[1:]
        for line in (model / "cameras.txt").read_text().splitlines()
        if line.strip() and not line.startswith("#")
    ]
    if len(cameras) != 1:
        raise ValueError("Expected the turntable reconstruction to share one camera.")
    return cameras[0]


def run_colmap(executable, log, command, *arguments):
    with log.open("w", encoding="utf-8") as output:
        result = subprocess.run(
            [executable, command, *map(str, arguments)],
            stdout=output,
            stderr=subprocess.STDOUT,
            check=False,
        )
    if result.returncode:
        tail = "\n".join(log.read_text(errors="replace").splitlines()[-8:])
        raise ValueError(f"COLMAP {command} exited with code {result.returncode}\n{tail}")


def read_database(database):
    # The producing COLMAP process closed and checkpointed its database.
    with sqlite3.connect(database.as_uri() + "?immutable=1", uri=True) as connection:
        if connection.execute("PRAGMA integrity_check").fetchone() != ("ok",):
            raise ValueError("The COLMAP database failed its integrity check.")
        images = {
            name: (image_id, camera_id)
            for image_id, name, camera_id in connection.execute(
                "SELECT image_id, name, camera_id FROM images"
            )
        }
        _, keypoints = connection.execute("SELECT count(*), sum(rows) FROM keypoints").fetchone()
        matched_pairs = connection.execute("SELECT count(*) FROM matches WHERE rows > 0").fetchone()[0]
        verified_pairs, verified_matches = connection.execute(
            "SELECT count(*), sum(rows) FROM two_view_geometries WHERE rows > 0"
        ).fetchone()
    return images, keypoints or 0, matched_pairs, verified_pairs, verified_matches or 0


def check_fixed_model(seed_poses, seed_camera, output):
    exported = image_poses(output)
    if exported.keys() != seed_poses.keys():
        raise ValueError("COLMAP output contains a different set of frames.")
    camera = camera_parameters(output)
    if len(camera) != len(seed_camera) or camera[:3] != seed_camera[:3] or not all(
        math.isclose(float(a), float(b), rel_tol=1e-9, abs_tol=1e-9)
        for a, b in zip(camera[3:], seed_camera[3:])
    ):
        raise ValueError("COLMAP changed the shared camera calibration.")
    for name, first in seed_poses.items():
        second = exported[name]
        rotation_similarity = abs(sum(a * b for a, b in zip(first[:4], second[:4])))
        rotation_scale = math.hypot(*first[:4]) * math.hypot(*second[:4])
        if not math.isclose(rotation_similarity, rotation_scale, rel_tol=0.0, abs_tol=1e-12) or any(
            abs(a - b) > 1e-7 for a, b in zip(first[4:], second[4:])
        ):
            raise ValueError(f"COLMAP changed the saved pose of {name}.")


def build_feature_database(project, colmap):
    temp = project / "temp"
    destination = temp / "colmap_features"
    existing_database = destination / "database.db"
    if (destination / "report.json").is_file() and existing_database.is_file() and existing_database.stat().st_size > 0:
        return

    seed = temp / "sparse" / "0"
    prepared = temp / "images_scaled"
    masks = temp / "image_masks"
    seed_poses = image_poses(seed)
    camera = camera_parameters(seed)
    names = sorted(seed_poses)
    if len(names) < 2 or any(any(c.isspace() for c in name) for name in names):
        raise ValueError("Expected at least two turntable frames with space-free filenames.")
    if not all(
        (prepared / name).is_file() and (masks / f"{name}.png").is_file() for name in names
    ):
        raise ValueError("Every camera pose needs a prepared image and its COLMAP mask.")

    capture = project / "turntable_capture.json"
    cyclic = capture.is_file() and len(json.loads(capture.read_text()).get("angles_degrees", [])) == len(names)
    pairs = adjacent_pairs(names, cyclic=cyclic)
    with tempfile.TemporaryDirectory(prefix="colmap-features-", dir=temp) as scratch:
        work = Path(scratch)
        ready = work / "ready"
        ready.mkdir()
        database = ready / "database.db"
        name_list = work / "images.list"
        name_list.write_text("\n".join(names) + "\n")
        run_colmap(
            colmap, work / "extraction.log", "feature_extractor",
            "--database_path", database, "--image_path", prepared,
            "--image_list_path", name_list, "--ImageReader.mask_path", masks,
            "--ImageReader.single_camera", 1, "--ImageReader.camera_model", camera[0],
            "--ImageReader.camera_params", ",".join(camera[3:]),
            "--FeatureExtraction.type", "SIFT", "--FeatureExtraction.use_gpu", 0,
            "--FeatureExtraction.num_threads", 8,
        )
        pair_list = work / "pairs.txt"
        pair_list.write_text("".join(f"{a} {b}\n" for a, b in pairs))
        run_colmap(
            colmap, work / "matching.log", "matches_importer",
            "--database_path", database, "--match_list_path", pair_list, "--match_type", "pairs",
            "--FeatureMatching.type", "SIFT_BRUTEFORCE", "--FeatureMatching.use_gpu", 0,
            "--FeatureMatching.num_threads", 8,
        )
        images, keypoints, matched_pairs, verified_pairs, verified_matches = read_database(database)
        camera_ids = {camera_id for _, camera_id in images.values()}
        if images.keys() != seed_poses.keys() or len(camera_ids) != 1 or keypoints == 0:
            raise ValueError("COLMAP did not create features for the saved turntable model.")

        input_model = work / "input"
        input_model.mkdir()
        (input_model / "cameras.txt").write_text(" ".join([str(camera_ids.pop()), *camera]) + "\n")
        with (input_model / "images.txt").open("w") as stream:
            for name, pose in seed_poses.items():
                image_id, camera_id = images[name]
                print(image_id, *pose, camera_id, name, file=stream)
                print(file=stream)
        (input_model / "points3D.txt").touch()

        sparse = ready / "sparse"
        sparse.mkdir()
        run_colmap(
            colmap, work / "triangulation.log", "point_triangulator",
            "--database_path", database, "--image_path", prepared, "--input_path", input_model,
            "--output_path", sparse, "--refine_intrinsics", 0,
            "--Mapper.fix_existing_frames", 1, "--Mapper.num_threads", 8,
        )
        exported = work / "text"
        exported.mkdir()
        run_colmap(
            colmap, work / "export.log", "model_converter",
            "--input_path", sparse, "--output_path", exported, "--output_type", "TXT",
        )
        check_fixed_model(seed_poses, camera, exported)
        with (exported / "points3D.txt").open() as stream:
            points = [line.split() for line in stream if line.strip() and not line.startswith("#")]
        report = {
            "images": len(images),
            "keypoints": keypoints,
            "requested_pairs": len(pairs),
            "matched_pairs": matched_pairs,
            "verified_pairs": verified_pairs,
            "verified_matches": verified_matches,
            "points": len(points),
            "observations": sum((len(point) - 8) // 2 for point in points),
            "mean_reprojection_error": statistics.mean(float(point[7]) for point in points) if points else None,
        }
        (ready / "report.json").write_text(json.dumps(report, indent=2) + "\n")
        try:
            ready.rename(destination)
        except OSError:
            if not (destination / "report.json").is_file():
                raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    parser.add_argument("--colmap", default="colmap")
    args = parser.parse_args()
    try:
        build_feature_database(args.project.resolve(), args.colmap)
    except (OSError, ValueError, sqlite3.Error) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
