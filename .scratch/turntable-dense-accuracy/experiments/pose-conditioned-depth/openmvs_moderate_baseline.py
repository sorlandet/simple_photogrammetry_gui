"""Test 10–20 degree OpenMVS stereo neighbors on complete masked angular folds."""

import argparse
from collections import Counter
import hashlib
import json
import math
from pathlib import Path
import subprocess
import sys
import time


PROFILES = ('local', 'moderate', 'moderate-reverse')
WIDTH = 448
sys.path.insert(0, str(Path(__file__).resolve().parents[4] / 'python'))
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'mesh-holdout'))


def neighbor_plans(split):
    """Choose two sources inside the connected training arc of one holdout fold."""
    training, held = split['training'], set(split['held_out'])
    angles = split['angles_degrees']
    start, width = split['sector_start_degrees'], split['sector_width_degrees']
    if (not math.isfinite(start) or not 0. < width < 360. or len(training) < 3 or not held
            or len(set(training)) != len(training) or set(training) & held
            or set(training) | held != angles.keys() or not all(math.isfinite(a) for a in angles.values())):
        raise ValueError('Expected a full capture partition with a nonempty angular holdout')
    geometric_holdout = {name for name, angle in angles.items() if (angle - start) % 360. < width}
    if held != geometric_holdout:
        raise ValueError('The holdout membership does not match the capture angles')
    phase = {name: (angles[name] - (start + width)) % 360. for name in training}
    if len(set(phase.values())) != len(training):
        raise ValueError('Neighbor selection needs distinct capture phases')

    result = {profile: {} for profile in PROFILES}
    for reference, center in phase.items():
        eligible = {name: angle - center for name, angle in phase.items() if name != reference}
        nearest = sorted(eligible, key=lambda name: (abs(eligible[name]), eligible[name], name))
        anchor, other = nearest[:2]
        opposite = [name for name in nearest if eligible[name] * eligible[anchor] < 0.]
        if opposite:
            other = opposite[0]
        candidates = [name for name in nearest if name != anchor and 10. <= abs(eligible[name]) <= 20.]
        alternate = min(candidates, key=lambda name: (eligible[name] * eligible[other] < 0.,
                         abs(abs(eligible[name]) - 15.), abs(eligible[name]), name), default=other)
        result['local'][reference] = [anchor, other]
        result['moderate'][reference] = [anchor, alternate]
        result['moderate-reverse'][reference] = [alternate, anchor]
    return result


def _input_digest(folder):
    files = [folder / 'inputs.npz', folder / 'split.json']
    for sub in ('dense/images', 'dense/sparse', 'openmvs_masks', 'fusion_masks'):
        files.extend(sorted((folder / sub).iterdir()))
    sha = hashlib.sha256()
    for file in files:
        sha.update(file.relative_to(folder).as_posix().encode() + b'\0')
        with file.open('rb') as stream:
            sha.update(hashlib.file_digest(stream, 'sha256').digest())
    return sha.hexdigest()


def prepare_full(project, output, start, width):
    import cv2
    import numpy as np
    from pose_depth import prepare
    from turntable_holdout import _image_rows

    source = project / 'temp/dense/sparse'
    capture = json.loads((project / 'turntable_capture.json').read_text())['angles_degrees']
    names = sorted((number, name) for number, name, _, _ in _image_rows(source / 'images.txt'))
    if [number for number, _ in names] != list(range(1, len(capture) + 1)):
        raise ValueError('Saved capture and undistorted cameras must cover the same frames')
    angles = {name: angle for (_, name), angle in zip(names, capture, strict=True)}
    held_out = [name for name, angle in angles.items() if (angle - start) % 360. < width]
    training = [name for name in angles if name not in held_out]
    split = {'sector_start_degrees': start, 'sector_width_degrees': width, 'training': training,
             'held_out': held_out, 'angles_degrees': angles}
    neighbor_plans(split)
    if output.exists():
        raise FileExistsError(output)
    prepare(project, source, output, [number for number, name in names if name in training], WIDTH)
    with np.load(output / 'inputs.npz') as calibration:
        size = tuple(calibration['size'])
    for sub in ('openmvs_masks', 'fusion_masks'):
        (output / sub).mkdir()
    for name in training:
        for source_dir, target_dir, mask_name, interpolation in (
                ('openmvs_masks', 'openmvs_masks', f'{Path(name).stem}.mask.png', cv2.INTER_NEAREST),
                ('image_masks', 'fusion_masks', f'{name}.png', cv2.INTER_AREA)):
            mask_path = project / 'temp' / source_dir / mask_name
            mask = cv2.imread(str(mask_path), cv2.IMREAD_GRAYSCALE)
            if mask is None:
                raise FileNotFoundError(mask_path)
            mask = cv2.resize(mask, size, interpolation=interpolation)
            if not cv2.imwrite(str(output / target_dir / mask_name), mask):
                raise OSError(f'Could not write {mask_name}')
    (output / 'split.json').write_text(json.dumps(split, indent=2, allow_nan=False) + '\n')


def estimate_full(prepared, tools, output, profile):
    from turntable_holdout import _image_rows

    prepared, tools, output = prepared.resolve(), tools.resolve(), output.resolve()
    split = json.loads((prepared / 'split.json').read_text())
    plan = neighbor_plans(split)[profile]
    names = [name for _, name, _, _ in _image_rows(prepared / 'dense/sparse/images.txt')]
    if len(names) != len(plan) or set(names) != plan.keys():
        raise ValueError('Prepared model must contain exactly the offered training views')
    index = {name: i for i, name in enumerate(names)}
    digest = _input_digest(prepared)
    output.mkdir(parents=True)
    with (output / 'neighbors.txt').open('w') as stream:
        for name in names:
            print(index[name], *(index[other] for other in plan[name]), file=stream)

    started = time.monotonic()
    with (output / 'openmvs.log').open('w') as log:
        def run(tool, *args):
            subprocess.run([str(tools / tool), *map(str, args)], check=True, cwd=output,
                           stdout=log, stderr=subprocess.STDOUT)

        run('InterfaceCOLMAP', '--working-folder', output, '--input-file', prepared / 'dense',
            '--output-file', 'model.mvs')
        run('DensifyPointCloud', '--working-folder', output, '--input-file', 'model.mvs',
            '--view-neighbors-file', 'neighbors.txt', '--mask-path', prepared / 'openmvs_masks', '--ignore-mask-label', 0,
            '--number-views', 2, '--resolution-level', 0, '--min-resolution', 1, '--max-resolution', WIDTH,
            '--gpu-device', 'cpu', '--max-threads', 6, '--iters', 3, '--geometric-iters', 2,
            '--fusion-mode', 1, '--output-file', 'maps.mvs')
    elapsed = time.monotonic() - started
    paths = sorted(output.glob('depth*.dmap'))
    if len(paths) != len(names):
        raise ValueError(f'Expected {len(names)} fresh DMaps, got {len(paths)} in {output.name}')
    if _input_digest(prepared) != digest:
        raise ValueError('Frozen images, calibration or masks changed while estimating depth')
    report = {'profile': profile, 'sources': plan, 'input_sha256': digest, 'estimation_seconds': elapsed,
              'sha256_dmaps': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}}
    (output / 'neighbors-report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')
    print(f'{output.name}: {len(paths)} depth maps ({elapsed:.1f}s)', file=sys.stderr, flush=True)


def load_full_trial(prepared, trial):
    import numpy as np
    from heldout_pose_depth import _sparse_ids, load_openmvs_maps, validate_openmvs_trial

    split, estimation = (json.loads(path.read_text()) for path in (
        prepared / 'split.json', trial / 'neighbors-report.json'))
    plans = neighbor_plans(split)
    if estimation['input_sha256'] != _input_digest(prepared) or estimation['sources'] != plans[estimation['profile']]:
        raise ValueError('Trial must use the frozen training inputs')
    with np.load(prepared / 'inputs.npz') as data:
        names, size, poses, ks = (data[key] for key in ('names', 'size', 'extrinsics', 'intrinsics'))
    if list(names) != split['training']:
        raise ValueError('The frozen calibration must cover exactly the training split')
    training = {name: (p[:3, :3].astype(float), p[:3, 3].astype(float), k)
                for name, p, k in zip(names, poses, ks, strict=True)}
    allowed = _sparse_ids(prepared)
    maps, neighbors = load_openmvs_maps(trial, size, training, allowed, estimation['sha256_dmaps'])
    validate_openmvs_trial(estimation['sources'], neighbors, allowed)
    estimation['verified_dmap_neighbor_ids'] = neighbors
    estimation['dmap_reference_order_matches'] = sum(
        ids == [allowed[source] for source in estimation['sources'][name]] for name, ids in neighbors.items())
    return split, size, training, maps, estimation


def frozen_fusion_views(prepared, split, training, maps):
    import cv2
    import numpy as np
    from heldout_pose_depth import BOUNDS, foreground_points

    views, points, counts = [], [], {}
    for name, (r, t, k) in training.items():
        image = cv2.imread(str(prepared / 'fusion_masks' / f'{name}.png'), cv2.IMREAD_GRAYSCALE)
        if image is None:
            raise FileNotFoundError(f'Frozen fusion mask missing for {name}')
        cleaned, xyz, counts[name] = foreground_points(maps[name], image != 0, (r, t, k), BOUNDS)
        points.append(xyz)
        views.append((split['angles_degrees'][name], k @ np.column_stack((r, t)), cleaned))
    return views, points, counts


def score_trial(project, prepared, anchor, trial, annotations, tracks_path):
    import numpy as np
    from heldout_pose_depth import BAND, VOXEL, projected_depths, score_meshes
    from score_mesh import select_probes
    from turntable_holdout import score_view
    from turntable_spoke_symmetry import load_cameras
    from turntable_tsdf import reconstruct_from_views

    split, size, training, maps, estimation = load_full_trial(prepared, trial)
    labels, tracks = (json.loads(path.read_text()) for path in (annotations, tracks_path))
    held = set(split['held_out'])
    if not labels['frames'].keys() <= held or labels['size'] != tracks['image_size']:
        raise ValueError('Annotations must use the held-out grid')
    views, points, counts = frozen_fusion_views(prepared, split, training, maps)
    cloud = np.concatenate(points)
    anchor_file = anchor / 'lattice-seeds.npy'
    if trial.resolve() == anchor.resolve():
        if estimation['profile'] != 'local':
            raise ValueError('Only the first local control can seed the lattice')
        seeds = cloud[::8].copy()
        np.save(anchor_file, seeds)
    else:
        seeds = np.load(anchor_file)
    seed_hash = hashlib.sha256(seeds.tobytes()).hexdigest()
    rasters = trial / 'rasters'
    rasters.mkdir()
    mesh_path = trial / 'tsdf.ply'
    fusion = reconstruct_from_views(seeds, views, mesh_path, VOXEL, BAND, recover_boundary='observed')
    method = 'surface'
    mesh_score = score_meshes(project, split, labels, tracks, {method: mesh_path}, depth_maps=rasters)
    cameras = load_cameras(project / 'temp/dense/sparse', labels['size'])
    raw_regions = {frame: score_view(cloud, *cameras[frame], labels['size'], polygons, labels['radius_px'])
                   for frame, polygons in labels['frames'].items()}
    ref, front, nearest = projected_depths(cloud, cameras, tracks, held, labels['radius_px'])
    rays = []

    def present(value):
        return float(value) if np.isfinite(value) else None

    for frame, probes in select_probes(tracks['frames'], held).items():
        raster = np.load(rasters / f'{method}-{Path(frame).stem}.npy')
        for probe in probes:
            offset = len(rays)
            x, y = np.rint(probe['start']).astype(int)
            if ref[offset] != probe['reference_depth']:
                raise ValueError('Unfused and mesh scores must use the same ordered track probes')
            rays.append({'frame': frame, 'pixel': probe['start'], 'reference': float(ref[offset]),
                         'raw_frontmost': present(front[offset]), 'raw_nearest': present(nearest[offset]),
                         'mesh': present(raster[y, x])})
    if len(rays) != len(ref):
        raise ValueError('Raw and mesh scores did not cover the same probe list')
    return {'estimation': estimation, 'view_counts': counts, 'training_count': len(training),
            'held_out': split['held_out'], 'depth_grid': size.tolist(), 'lattice_seed_sha256': seed_hash,
            'fusion': fusion, 'cloud_points': len(cloud), 'raw_regions': raw_regions,
            'mesh': mesh_score['variants'][method], 'rays': rays}


def summarize_trials(trials):
    """Compare P90 only on rays shared by every trial, folding missing hits into coverage."""
    import numpy as np
    from score_mesh import paired_errors

    anchor = next(iter(trials.values()))

    def probe_keys(report):
        return [(row['frame'], row['pixel'], row['reference']) for row in report['rays']]

    for report in trials.values():
        if (report['lattice_seed_sha256'] != anchor['lattice_seed_sha256']
                or any(report['fusion'][key] != anchor['fusion'][key] for key in ('grid', 'active'))):
            raise ValueError('All scores must share one frozen integration lattice')
        if (report['estimation']['input_sha256'] != anchor['estimation']['input_sha256']
                or probe_keys(report) != probe_keys(anchor)):
            raise ValueError('All scores must use identical training inputs and held-out probes')
    result = {}
    for metric in ('raw_frontmost', 'raw_nearest', 'mesh'):
        errors = {name: np.array([row[metric] - row['reference'] if row[metric] is not None else np.nan
                                 for row in report['rays']]) for name, report in trials.items()}
        paired = np.isfinite(list(errors.values())).all(axis=0)
        result[metric] = {'paired': int(paired.sum()), 'variants': paired_errors(errors)}
    return result


def summarize_geometry(split):
    plans = neighbor_plans(split)
    end = split['sector_start_degrees'] + split['sector_width_degrees']
    phase = {name: (split['angles_degrees'][name] - end) % 360. for name in split['training']}
    report = {}
    for profile, source_table in plans.items():
        offsets = {name: [phase[source] - phase[name] for source in sources] for name, sources in source_table.items()}
        usage = Counter(source for row in source_table.values() for source in row)
        report[profile] = {'signed_offsets_degrees': offsets, 'same_side_rows': sum(a*b > 0. for a, b in offsets.values()),
                           'uses_as_neighbor': dict(sorted(usage.items())), 'changed_vs_local': sum(
                               set(row) != set(plans['local'][name]) for name, row in source_table.items())}
    return report


def summarize(prepared, scores):
    trials = {path.parent.name: json.loads(path.read_text()) for path in scores}
    if len(trials) != len(scores):
        raise ValueError('Trial reports must have distinct experiment directory names')
    split = json.loads((prepared / 'split.json').read_text())
    return {'split': split, 'geometry': summarize_geometry(split), 'paired_depth': summarize_trials(trials),
            'trials': trials}


def main():
    import cv2

    cv2.setNumThreads(1)
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    setup = commands.add_parser('prepare')
    for name in ('project', 'output'):
        setup.add_argument(name, type=Path)
    for name in ('start', 'width'):
        setup.add_argument(name, type=float)
    trial = commands.add_parser('estimate')
    for name in ('prepared', 'tools', 'output'):
        trial.add_argument(name, type=Path)
    trial.add_argument('profile', choices=PROFILES)
    score = commands.add_parser('score')
    for name in ('project', 'prepared', 'anchor', 'trial', 'annotations', 'tracks_path'):
        score.add_argument(name, type=Path)
    summary = commands.add_parser('summarize')
    summary.add_argument('prepared', type=Path)
    summary.add_argument('scores', type=Path, nargs='+')
    args = vars(parser.parse_args())
    result = {'prepare': prepare_full, 'estimate': estimate_full, 'score': score_trial,
              'summarize': summarize}[args.pop('command')](**args)
    if result is not None:
        print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == '__main__':
    main()
