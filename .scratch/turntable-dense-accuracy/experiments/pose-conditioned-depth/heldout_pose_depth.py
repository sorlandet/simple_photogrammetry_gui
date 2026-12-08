"""Hold out angular blocks when comparing posed DA3 and OpenMVS."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import sys

import cv2
import numpy as np
from scipy.spatial import cKDTree

from pose_depth import compare_samples, prepare
from turntable_free_space import _depth_map, _read_image, depth_view_ids
from turntable_holdout import _image_rows, sample_projected_cloud_depth, score_view
from turntable_spoke_symmetry import load_cameras
from turntable_tsdf import reconstruct_from_views

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'mesh-holdout'))
from score_mesh import score as score_meshes


BOUNDS = np.array([[-1.1, -1.1, -.65], [1.1, 1.1, .45]])
VOXEL, BAND = .0075, .06


def select_training(split, groups=6):
    training = set(split['training'])
    if training & set(split['held_out']):
        raise ValueError('Training and holdout overlap')
    if groups < 1 or len(training) < 3 * groups:
        raise ValueError('Need a distinct triplet per angular group')
    end = split['sector_start_degrees'] + split['sector_width_degrees']
    angles = split['angles_degrees']
    ordered = sorted(training, key=lambda name: ((angles[name] - end) % 360, name))
    centers = [(2*i + 1) * len(ordered) // (2*groups) for i in range(groups)]
    return [ordered[c-1:c+2] for c in centers]


def prepare_fold(project, model, output, split_path, groups=6):
    split = json.loads(split_path.read_text())
    triples = select_training(split, groups)
    names = sorted(name for batch in triples for name in batch)
    prepare(project, model, output, [int(Path(name).stem.rsplit('_', 1)[1]) for name in names], 448)
    manifest = {**split, 'training': names, 'training_triplets': triples}
    (output / 'split.json').write_text(json.dumps(manifest, indent=2) + '\n')


def foreground_points(depth, foreground, camera, bounds=BOUNDS):
    if depth.shape != foreground.shape:
        raise ValueError('Expected depth and foreground in the same image grid')
    r, t, k = camera
    valid = np.isfinite(depth) & (depth > 0.)
    y, x = np.nonzero(valid & foreground)
    rays = np.column_stack((x, y, np.ones(len(x)))) @ np.linalg.inv(k).T
    cloud = ((rays * depth[y, x, None]) - t) @ r
    inside = ((cloud >= bounds[0]) & (cloud <= bounds[1])).all(axis=1)
    result = np.zeros_like(depth, dtype=np.float32)
    result[y[inside], x[inside]] = depth[y[inside], x[inside]]
    return result, cloud[inside].astype(np.float32), {'native_valid': int(valid.sum()), 'foreground_valid': len(x),
                                                      'within_volume': int(inside.sum())}


def paired_support(a, b):
    if a.shape != b.shape:
        raise ValueError('Shared support requires identical grids')
    common = np.isfinite(a) & np.isfinite(b) & (a > 0.) & (b > 0.)
    return np.where(common, a, 0.), np.where(common, b, 0.)


def depth_change(base, candidate, foreground):
    a = foreground & np.isfinite(base) & (base > 0)
    b = foreground & np.isfinite(candidate) & (candidate > 0)
    common = a & b
    left, right = base[common], candidate[common]
    residual = right - left
    return {'common_pixels': len(residual), 'gained_pixels': int((b & ~a).sum()), 'lost_pixels': int((a & ~b).sum()),
            'median_ratio': float(np.median(right / left)) if len(residual) else None,
            'median_signed_delta': float(np.median(residual)) if len(residual) else None,
            'absolute_delta_p90': float(np.quantile(np.abs(residual), .9)) if len(residual) else None}


def frozen_lattice_coverage(seeds, points, voxel=VOXEL, band=BAND):
    """Replicate the integration lattice's integer Chebyshev dilation for point coverage."""
    radius = math.ceil(band / voxel) + 1
    origin = (np.floor(seeds.min(axis=0) / voxel) - radius) * voxel
    cells = np.rint((seeds - origin) / voxel).astype(np.int32)
    upper = cells.max(axis=0) + radius
    queries = np.rint((points - origin) / voxel).astype(np.int32)
    inside = ((queries >= 0) & (queries <= upper)).all(axis=1)
    nearest, _ = cKDTree(np.unique(cells, axis=0)).query(queries[inside], p=np.inf, distance_upper_bound=radius + .5)
    return {'points': len(points), 'within_grid': int(inside.sum()), 'within_active_lattice': int(np.isfinite(nearest).sum())}


def load_depth_archive(path, names, poses, ks):
    with np.load(path) as archive:
        np.testing.assert_array_equal(archive['names'], names)
        np.testing.assert_allclose(archive['extrinsics'], poses[:, :3], atol=1e-6)
        np.testing.assert_allclose(archive['intrinsics'], ks, atol=1e-5)
        learned = dict(zip(names, archive['depth'], strict=True))
        meta = {key: archive[key].item() for key in ('inference_seconds', 'peak_rss_bytes', 'device', 'torch_version')}
        if 'alignment' in archive:
            meta['alignment'] = json.loads(archive['alignment'].item())
        if 'estimator_metadata' in archive:
            meta['estimator_metadata'] = json.loads(archive['estimator_metadata'].item())
    return learned, meta


load_da3 = load_depth_archive


def _sparse_ids(run):
    return {name: int(row.split()[0]) for _, name, row, _ in _image_rows(run / 'dense/sparse/images.txt')}


def load_openmvs_maps(run, size, calibrated, allowed, expected_hashes=None):
    expected = set(allowed.values())
    reference, neighbors = {}, {}
    paths = sorted(run.glob('depth*.dmap'))
    if expected_hashes is not None and expected_hashes.keys() != {path.name for path in paths}:
        raise ValueError('DMap filenames do not match the trial report')
    for path in paths:
        data = path.read_bytes()
        if expected_hashes is not None and hashlib.sha256(data).hexdigest() != expected_hashes[path.name]:
            raise ValueError(f'DMap payload changed after estimation: {path.name}')
        name, depth, scale, k, r, center = _depth_map(data)
        ids = depth_view_ids(data)
        if name in reference or name not in allowed or not ids or ids[0] != allowed[name] or not set(ids) <= expected:
            raise ValueError(f'DMap references a duplicate or withheld image: {path.name}')
        er, et, ek = calibrated[name]
        np.testing.assert_allclose(r, er, atol=1e-6)
        np.testing.assert_allclose(-r @ center, et, atol=1e-6)
        np.testing.assert_allclose(k, ek, atol=1e-6)
        reference[name] = depth.astype(np.float32) * scale
        neighbors[name] = list(ids[1:])
    if reference.keys() != allowed.keys() or any(a.shape != tuple(size[::-1]) for a in reference.values()):
        raise ValueError('The DMaps must cover the training views on the original grid')
    return reference, neighbors


def load_aligned(run, split):
    with np.load(run / 'inputs.npz') as archive:
        names, size, poses, ks = (archive[name] for name in ('names', 'size', 'extrinsics', 'intrinsics'))
    allowed = _sparse_ids(run)
    if set(names) & set(split['held_out']) or set(names) != set(split['training']) or set(names) != allowed.keys():
        raise ValueError('Prepared maps, sparse model and training split disagree')
    calibrated = {name: (e[:3, :3].astype(float), e[:3, 3].astype(float), k)
                  for name, e, k in zip(names, poses, ks, strict=True)}
    learned, meta = load_da3(run / 'da3.npz', names, poses, ks)
    reference, neighbors = load_openmvs_maps(run, size, calibrated, allowed)
    if reference.keys() != learned.keys() or any(a.shape != tuple(size[::-1]) for a in learned.values()):
        raise ValueError('Both sources must provide a map for each view on the prepared grid')
    return size, calibrated, {'openmvs': reference, 'da3': learned}, neighbors, meta


def projected_depths(points, cameras, tracks, withheld, radius):
    reference, front, nearest = [], [], []
    for source, track in sorted(tracks['frames'].items()):
        if source not in withheld or track['target'] not in withheld:
            continue
        r, t, k = cameras[source]
        xyz = points @ r.T + t
        keep = xyz[:, 2] > 0.
        hom = xyz[keep] @ k.T
        starts = [p['start'] for p in track['probes']]
        reference.extend(p['reference_depth'] for p in track['probes'])
        near, first = sample_projected_cloud_depth(np.asarray(starts), hom[:, :2] / hom[:, 2, None], xyz[keep, 2], radius)
        front.extend(first)
        nearest.extend(near)
    return np.asarray(reference), np.asarray(front), np.asarray(nearest)


def mesh_availability(report, fusion):
    missing = {m: {'status': data['status'], 'coverage': None,
                   'depth': {'matched': 0, 'median': None, 'p90': None}}
               for m, data in fusion.items() if 'faces' not in data}
    if not missing:
        return report
    return {**report, 'paired_probes': 0, 'variants': {**report['variants'], **missing},
            'available_meshes': list(report['variants'])}


def validate_mvsanywhere_sources(metadata, neighbors):
    rows = metadata.get('views', [])
    offered = {row['reference']: row['sources'] for row in rows}
    if (metadata.get('estimator') != 'mvsanywhere_hero' or len(rows) != len(neighbors)
            or offered.keys() != neighbors.keys()):
        raise ValueError('MVSAnywhere archive must contain one depth map for each offered reference')
    names = {int(Path(name).stem.rsplit('_', 1)[1]): name for name in neighbors}
    for reference, ids in neighbors.items():
        sources = offered[reference]
        if len(sources) != len(ids) or set(sources) != {names[index] for index in ids}:
            raise ValueError(f'MVSAnywhere archive uses different neighbors for {reference}')


def validate_openmvs_trial(requested, used, allowed):
    if requested.keys() != used.keys() or allowed.keys() != used.keys():
        raise ValueError('Every offered reference must have recorded stereo neighbors')
    for ref, sources in requested.items():
        if (len(sources) != 2 or len(set(sources)) != 2 or not set(sources) <= allowed.keys()
                or ref in sources or len(used[ref]) != 2 or set(used[ref]) != {allowed[name] for name in sources}):
            raise ValueError(f'DMap stereo neighbors do not match the requested pair for {ref}')


def audit(project, run, annotations, track_path, mesh_dir, shared_support=False, da3_maps=None, mvsanywhere_maps=None,
          openmvs_trial=None):
    split = json.loads((run / 'split.json').read_text())
    held = set(split['held_out'])
    labels, tracks = (json.loads(p.read_text()) for p in (annotations, track_path))
    if not set(labels['frames']) <= held or labels['size'] != tracks['image_size']:
        raise ValueError('Evaluation labels must be on the reserved views and share the track grid')
    size, training, maps, neighbors, learned_info = load_aligned(run, split)
    full_maps = maps['da3']
    full_clouds = []
    if sum(path is not None for path in (da3_maps, mvsanywhere_maps, openmvs_trial)) > 1:
        raise ValueError('Supply only one alternative depth archive')
    candidate = 'stereo_neighbor_variant' if openmvs_trial is not None else 'mvsanywhere' if mvsanywhere_maps else 'da3'
    alternative = da3_maps or mvsanywhere_maps or openmvs_trial
    methods = ('openmvs', candidate)
    if openmvs_trial is not None:
        learned_info = json.loads((openmvs_trial / 'neighbors-report.json').read_text())
        allowed = _sparse_ids(run)
        maps[candidate], used = load_openmvs_maps(openmvs_trial, size, training, allowed, learned_info['sha256_dmaps'])
        validate_openmvs_trial(learned_info['sources'], used, allowed)
        learned_info['verified_dmap_neighbor_ids'] = used
    elif alternative is not None:
        with np.load(run / 'inputs.npz') as original:
            maps[candidate], learned_info = load_depth_archive(
                alternative, original['names'], original['extrinsics'], original['intrinsics'])
        if any(a.shape != tuple(size[::-1]) for a in maps[candidate].values()):
            raise ValueError('Alternative depth must keep the original grid')
        if candidate == 'mvsanywhere':
            validate_mvsanywhere_sources(learned_info.get('estimator_metadata', {}), neighbors)
    cameras = load_cameras(project / 'temp/dense/sparse', labels['size'])
    views, points, per_view = {m: [] for m in methods}, {m: [] for m in methods}, {}
    for name, (r, t, k) in training.items():
        native = _read_image(project / 'temp/image_masks' / f'{name}.png', cv2.IMREAD_GRAYSCALE)
        fg = cv2.resize(native, tuple(size), interpolation=cv2.INTER_AREA) != 0
        p = k @ np.column_stack((r, t))
        per_view[name] = {'foreground_pixels': int(fg.sum())}
        if alternative is not None:
            _, full_xyz, _ = foreground_points(full_maps[name], fg, (r, t, k))
            full_clouds.append(full_xyz)
            if candidate == 'da3':
                per_view[name]['da3_context_change'] = depth_change(full_maps[name], maps[candidate][name], fg)
        for method in methods:
            masked, xyz, row = foreground_points(maps[method][name], fg, (r, t, k))
            per_view[name][method] = row
            points[method].append(xyz)
            views[method].append((split['angles_degrees'][name], p, masked))
    clouds = {m: np.concatenate(p) for m, p in points.items()}
    # Freeze lattice seeds before any support ablation. Both methods still supply their own depths.
    baseline_learned = np.concatenate(full_clouds) if alternative is not None else clouds[candidate]
    seeds = np.concatenate([clouds['openmvs'][::8], baseline_learned[::8]])
    lattice_notes = frozen_lattice_coverage(seeds, clouds[candidate]) if alternative is not None else None
    if shared_support:
        kept_views, kept_clouds = {m: [] for m in methods}, {m: [] for m in methods}
        for name, a, b in zip(training, views['openmvs'], views[candidate], strict=True):
            grids = paired_support(a[2], b[2])
            per_view[name]['shared_valid_pixels'] = int(np.count_nonzero(grids[0]))
            for method, grid, view in zip(methods, grids, (a, b), strict=True):
                kept_views[method].append((*view[:2], grid))
                _, xyz, _ = foreground_points(grid, grid > 0, training[name])
                kept_clouds[method].append(xyz)
        views, clouds = kept_views, {m: np.concatenate(p) for m, p in kept_clouds.items()}
    regions, samples = {}, {}
    for method, cloud in clouds.items():
        by_frame = {name: score_view(cloud, *cameras[name], labels['size'], polygons, labels['radius_px'])
                    for name, polygons in labels['frames'].items()}
        regions[method] = {'unfused_points': len(cloud), 'frames': by_frame,
                           'regions': {label: {k: sum(frame[label][k] for frame in by_frame.values()) for k in ('occupied', 'pixels')}
                                       for label in ('opening', 'spoke')}}
        samples[method] = projected_depths(cloud, cameras, tracks, held, labels['radius_px'])
    common_reference = samples['openmvs'][0]
    np.testing.assert_array_equal(common_reference, samples[candidate][0])
    paired = {metric: compare_samples(common_reference, samples['openmvs'][i], samples[candidate][i], candidate)
              for i, metric in enumerate(('frontmost', 'nearest'), 1)}
    mesh_dir.mkdir(parents=True, exist_ok=True)
    mesh_paths = {m: mesh_dir / f'{m}.ply' for m in methods}
    fusion, built = {}, {}
    for m in methods:
        if not len(clouds[m]):
            fusion[m] = {'status': 'no_depth_in_wheel_volume'}
            continue
        fusion[m] = reconstruct_from_views(seeds, views[m], mesh_paths[m], VOXEL, BAND, recover_boundary='observed')
        built[m] = mesh_paths[m]
    if len(built) == 2 and any(fusion['openmvs'][key] != fusion[candidate][key] for key in ('grid', 'active')):
        raise ValueError('The estimators were evaluated on different lattices')
    mesh_score = score_meshes(project, split, labels, tracks, built) if built else {
        'training_views': len(training), 'held_out': split['held_out'], 'available_probes': len(common_reference), 'variants': {}}
    return {'sector': [split['sector_start_degrees'], split['sector_width_degrees']], 'held_out': split['held_out'],
            'support': 'shared_pixels' if shared_support else 'each_estimators_valid_pixels',
            'training_triplets': split['training_triplets'], 'openmvs_neighbor_ids': neighbors, candidate: learned_info,
            'grid': size.tolist(), 'volume': BOUNDS.tolist(), 'per_view_depth_coverage': per_view,
            'unfused': regions, 'unfused_paired_depth': paired, 'common_seed_points': len(seeds),
            'fusion': fusion, 'heldout_mesh': mesh_availability(mesh_score, fusion),
            **({'candidate_on_frozen_lattice': lattice_notes} if lattice_notes is not None else {})}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    preparation = commands.add_parser('prepare')
    for arg in ('project', 'model', 'output', 'split_path'):
        preparation.add_argument(arg, type=Path)
    preparation.add_argument('--groups', type=int, default=6)
    score = commands.add_parser('audit')
    for arg in ('project', 'run', 'annotations', 'track_path', 'mesh_dir'):
        score.add_argument(arg, type=Path)
    score.add_argument('--shared-support', action='store_true')
    alternative = score.add_mutually_exclusive_group()
    alternative.add_argument('--da3-maps', type=Path, help='alternate DA3 context on the original fusion lattice')
    alternative.add_argument('--mvsanywhere-maps', type=Path, help='MVSAnywhere Hero maps on the original fusion lattice')
    alternative.add_argument('--openmvs-trial', type=Path, help='OpenMVS neighbor trial on the original fusion lattice')
    args = vars(parser.parse_args())
    if args.pop('command') == 'prepare':
        prepare_fold(**args)
    else:
        print(json.dumps(audit(**args), indent=2, allow_nan=False))


if __name__ == '__main__':
    cv2.setNumThreads(1)
    main()
