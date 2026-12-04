"""Refine the saved turntable camera model using COLMAP's verified SIFT tracks."""

import argparse
import json
import shutil
import sqlite3
import tempfile
from pathlib import Path

import numpy as np

from turntable_axis import (
    bundle, load_matches, load_pose_model, pixel_error, summarize, training_tracks,
    write_pose_model,
)
from turntable_colmap_features import (
    camera_parameters, check_fixed_model, image_poses, run_colmap,
)


GUIDED_MAX_ERROR = 4


def refine_poses(project, colmap):
    temp = project / 'temp'
    features = temp / 'colmap_features'
    destination = temp / 'colmap_refined'
    if destination.exists():
        raise ValueError('A refined camera model already exists for this reconstruction')
    names, orbit, intrinsic = load_pose_model(project)
    with tempfile.TemporaryDirectory(prefix='refine-poses-', dir=temp) as scratch:
        work = Path(scratch)
        seed = temp / 'sparse/0'
        feature_model = work / 'feature-model'
        feature_model.mkdir()
        run_colmap(colmap, work / 'export.log', 'model_converter', '--input_path', features / 'sparse',
                   '--output_path', feature_model, '--output_type', 'TXT')
        check_fixed_model(image_poses(seed), camera_parameters(seed), feature_model)
        database = work / 'database.db'
        shutil.copyfile(features / 'database.db', database)
        run_colmap(colmap, work / 'guided.log', 'guided_geometric_verifier',
                   '--input_path', features / 'sparse', '--database_path', database,
                   '--TwoViewGeometry.max_error', GUIDED_MAX_ERROR, '--num_threads', 8)
        coordinates, pairs = load_matches(database, names)
        xyz, views, points, pixels, _, counts = training_tracks(orbit, intrinsic, coordinates, pairs, ())
        fixed_delta, fixed_points, fixed = bundle(orbit, xyz, views, points, pixels, intrinsic, shared=False)
        delta, adjusted, result = bundle(orbit, fixed_points, views, points, pixels, intrinsic)
        if not (fixed.success and result.success and np.isfinite(delta).all() and result.cost <= fixed.cost):
            raise ValueError('The shared-axis pose adjustment did not converge')
        ready = work / 'ready'
        write_pose_model(ready / 'sparse', project, names, orbit, delta)
        (ready / 'report.json').write_text(json.dumps({
            'guided_max_error_px': GUIDED_MAX_ERROR,
            'images': len(names),
            'tracks': counts['tracks'],
            'observations': counts['observations'],
            'delta_degrees': np.rad2deg(delta).tolist(),
            'fixed_reprojection': summarize(pixel_error(orbit, fixed_delta, fixed_points, views, points, pixels, intrinsic)),
            'refined_reprojection': summarize(pixel_error(orbit, delta, adjusted, views, points, pixels, intrinsic)),
        }, indent=2, allow_nan=False) + '\n')
        ready.rename(destination)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('--colmap', default='colmap')
    args = parser.parse_args()
    try:
        refine_poses(args.project.resolve(), args.colmap)
    except (OSError, ValueError, KeyError, sqlite3.Error, np.linalg.LinAlgError) as error:
        parser.exit(1, f'{error}\n')


if __name__ == '__main__':
    main()
