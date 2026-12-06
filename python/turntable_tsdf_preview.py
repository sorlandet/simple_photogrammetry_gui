"""Build and publish a side-by-side TSDF review for a saved turntable project."""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
from uuid import uuid4

import cv2

from turntable_free_space import load_depth_inputs, load_rgb_fusion_inputs, prepare_rgb_fusion
from turntable_mesh_components import filter_components
from turntable_mesh_free_space import _load_depth_space_views, trim_ply
from turntable_pcl_mesh import reconstruct as pcl_support
from turntable_tsdf import reconstruct as fuse_surface


PREVIEW_MESHES = ('baseline.ply', 'protected.ply')
MANIFEST = 'tsdf-comparison.json'
PROFILE = {'voxel': .005, 'truncation': .06, 'min_component_area': .0004,
           'baseline_depth_gap': .02, 'protected_depth_gap': .04, 'bria_margin_grid_px': 4}


def publish_pair(source, experiments, report):
    """Publish both previews as a generation before switching the UI manifest."""
    if not all((source / name).is_file() and (source / name).stat().st_size for name in PREVIEW_MESHES):
        raise ValueError('Both TSDF comparison meshes must be nonempty')
    token = uuid4().hex
    generation = f'tsdf-review-{token}'
    target = experiments / generation
    pending = experiments / f'.tsdf-review-{token}.json'
    manifest = json.dumps({**report, 'generation': generation}, indent=2, allow_nan=False) + '\n'
    target.mkdir(parents=True)
    try:
        for name in PREVIEW_MESHES:
            shutil.copyfile(source / name, target / name)
        pending.write_text(manifest)
        os.replace(pending, experiments / MANIFEST)
    except BaseException:
        pending.unlink(missing_ok=True)
        shutil.rmtree(target, ignore_errors=True)
        raise
    return target


def prepare_raw(project, raw):
    """Match the saved capture angles to the prepared Dense image names."""
    source = project / 'temp'
    angles = json.loads((project / 'turntable_capture.json').read_text())['angles_degrees']
    images = sorted((source / 'dense/images').iterdir())
    indexed = {}
    for image in images:
        match = re.fullmatch(r'frame_(\d+)\.(?:png|jpe?g)', image.name, flags=re.IGNORECASE)
        if match and image.is_file():
            index = int(match[1])
            if index in indexed:
                raise ValueError(f'Two prepared images use turntable frame {index}')
            indexed[index] = image.name
    if (len(angles) < 2 or not all(math.isfinite(a) for a in angles)
            or set(indexed) != set(range(1, len(angles) + 1))):
        raise ValueError('Dense images must cover all the saved turntable angles')
    training = [indexed[i] for i in range(1, len(angles) + 1)]
    raw.mkdir()
    for directory in ('dense', 'openmvs_masks'):
        folder = source / directory
        if not folder.is_dir():
            raise FileNotFoundError(folder)
        (raw / directory).symlink_to(folder.resolve(), target_is_directory=True)
    for name in ('model_colmap.mvs', 'turntable_neighbors.txt'):
        shutil.copyfile(source / name, raw / name)
    report = {'training': training, 'held_out': [], 'angles_degrees': dict(zip(training, angles, strict=True))}
    (raw / 'split.json').write_text(json.dumps(report) + '\n')
    return report


def tool(directory, name):
    path = (directory / (name + ('.exe' if os.name == 'nt' else ''))).resolve()
    if not path.is_file() or not os.access(path, os.X_OK):
        raise FileNotFoundError(f'TSDF comparison requires {path}')
    return path


def estimate_depth(densify, work, *, calibrated):
    command = [densify, '--input-file', 'model_colmap.mvs', '--working-folder', str(work),
               '--view-neighbors-file', 'turntable_neighbors.txt', '--mask-path', 'openmvs_masks',
               '--ignore-mask-label', '0', '--max-resolution', '1024', '--roi-border', '10',
               '--gpu-device', 'cpu', '--max-threads', '4', '--fusion-mode', '1',
               '--output-file', 'maps.mvs', '--geometric-iters', '0' if calibrated else '2']
    if calibrated:
        command.extend(('--postprocess-dmaps', '8'))
    result = subprocess.run(command, cwd=work, check=False, text=True, errors='replace',
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if result.returncode:
        mode = 'confidence calibration' if calibrated else 'raw depth estimation'
        raise RuntimeError(f'OpenMVS {mode} failed:\n{result.stdout[-2000:]}')


def build_pair(project, rgb, calibrated, observed, edge_helper, output):
    entries, rgb_views, masks, _ = load_rgb_fusion_inputs(project, rgb)
    bria = [(angle, p, mask) for (angle, p, _), mask in zip(rgb_views, masks, strict=True)]
    sizes = sorted({tuple(entry[2].shape[::-1]) for entry in entries.values()})
    output.mkdir()
    report = {'training_views': len(entries), 'depth_map_sizes': sizes, 'profile': PROFILE, 'previews': {}}
    for name in ('baseline', 'protected'):
        candidate = name == 'protected'
        print(f'Building TSDF {name}', flush=True)
        trimmed = output / f'{name}-trimmed.ply'
        depth = _load_depth_space_views(calibrated, rgb, pcl_depth_edges=edge_helper)
        trim = trim_ply(observed, trimmed, rgb_views, depth_views=depth, combine_free_space=True,
                        bria_views=bria if candidate else None, bria_margin=PROFILE['bria_margin_grid_px'],
                        depth_gap=PROFILE['protected_depth_gap'] if candidate else PROFILE['baseline_depth_gap'])
        cleaned = filter_components(trimmed, output / f'{name}.ply', min_area=PROFILE['min_component_area'])
        report['previews'][name] = {'trim': trim, 'cleanup': cleaned}
    return report


def reconstruct_pair(project, raw, densify, edge_helper, triangles):
    """Build a comparison from an isolated raw workspace (full or held-out)."""
    import skimage  # Report a missing runtime dependency before launching OpenMVS.

    work = raw.parent
    rgb, calibrated = (work / name for name in ('rgb', 'calibrated'))
    print('Estimating raw depth maps in the comparison workspace', flush=True)
    estimate_depth(densify, raw, calibrated=False)
    raw_inputs, _ = load_depth_inputs(raw)
    if any(blob[2] & 16 for _, blob, _, _ in raw_inputs.values()):
        raise ValueError('Expected OpenMVS raw confidence before recalibration')
    digest = hashlib.sha256()
    for item in ('split.json', 'model_colmap.mvs', 'turntable_neighbors.txt'):
        digest.update((raw / item).read_bytes())
    for name, (_, blob, _, _) in raw_inputs.items():
        digest.update(blob)
        digest.update((raw / 'openmvs_masks' / f'{Path(name).stem}.mask.png').read_bytes())
        digest.update((project / 'temp/image_masks' / f'{name}.png').read_bytes())
    del raw_inputs
    prepare_rgb_fusion(project, raw, rgb)
    calibrated.mkdir()
    for item in ('dense', 'model_colmap.mvs', 'openmvs_masks', 'turntable_neighbors.txt', 'split.json'):
        (calibrated / item).symlink_to((rgb / item).resolve(), target_is_directory=(rgb / item).is_dir())
    for path in rgb.glob('depth*.dmap'):
        shutil.copyfile(path, calibrated / path.name)
    print('Calibrating confidence on copied depth maps', flush=True)
    estimate_depth(densify, calibrated, calibrated=True)

    print('Building the common PCL and TSDF surface', flush=True)
    pcl, observed = work / 'pcl.ply', work / 'observed.ply'
    support_report = work / 'pcl.json'
    support_report.write_text(json.dumps(pcl_support(rgb, pcl, triangles)))
    fuse_surface(rgb, pcl, support_report, observed, PROFILE['voxel'], PROFILE['truncation'],
                 recover_boundary='observed')
    previews = work / 'previews'
    report = build_pair(project, rgb, calibrated, observed, edge_helper, previews)
    report.update(depth_source='re-estimated', openmvs_device='cpu', openmvs_max_resolution=1024,
                  raw_geometry_iterations=2, confidence_postprocess=8,
                  inputs_sha256=digest.hexdigest(), python_opencv=cv2.__version__, scikit_image=skimage.__version__)
    return previews, report


def build_project(project, tools, pcl_helpers):
    project = project.resolve()
    densify = tool(tools / 'OpenMVS', 'DensifyPointCloud')
    edge_helper = tool(pcl_helpers, 'pcl_depth_edges')
    triangles = tool(pcl_helpers, 'pcl_depth_triangles')
    with TemporaryDirectory(prefix='spg-tsdf-') as directory:
        raw = Path(directory).resolve() / 'raw'
        prepare_raw(project, raw)
        previews, report = reconstruct_pair(project, raw, densify, edge_helper, triangles)
        return publish_pair(previews, project / 'experiments', report)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('--tools', type=Path, required=True)
    parser.add_argument('--pcl-helpers', type=Path)
    args = parser.parse_args()
    cv2.setNumThreads(1)
    print(build_project(args.project, args.tools, args.pcl_helpers or args.tools))
