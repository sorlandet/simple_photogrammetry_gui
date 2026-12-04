"""Trace a replay of the frozen RGB-filtered OpenMVS fusion control."""

import argparse
import filecmp
from hashlib import file_digest
import os
from pathlib import Path
import shutil
import subprocess


def digest(path):
    with path.open('rb') as file:
        return file_digest(file, 'sha256').hexdigest()


def fuse(source, output, densify, library_path):
    output.mkdir()
    for folder in ('dense', 'openmvs_masks'):
        (output / folder).symlink_to((source / folder).resolve(), target_is_directory=True)
    for name in ('model_colmap.mvs', 'turntable_neighbors.txt', 'split.json'):
        shutil.copyfile(source / name, output / name)
    maps = sorted(source.glob('depth*.dmap'))
    if not maps:
        raise ValueError('No frozen depth maps found')
    frozen = {file.name: digest(file) for file in maps}
    for file in maps:
        shutil.copyfile(file, output / file.name)
    trace = output / 'pixels.txt'
    env = {**os.environ, 'OPENMVS_FUSION_PIXEL_TRACE': str(trace),
           'DYLD_LIBRARY_PATH': str(library_path)}
    with (output / 'fusion.log').open('w') as log:
        subprocess.run([
            str(densify), '--input-file', 'model_colmap.mvs', '--working-folder', str(output),
            '--output-file', 'traced.ply', '--max-resolution', '1024', '--roi-border', '10',
            '--mask-path', 'openmvs_masks', '--ignore-mask-label', '0', '--view-neighbors-file',
            'turntable_neighbors.txt', '--gpu-device', 'cpu', '--geometric-iters', '0',
            '--postprocess-dmaps', '0', '--fusion-prior-weight', '4',
        ], cwd=output, env=env, stdout=log, stderr=subprocess.STDOUT, check=True)
    if not trace.is_file() or trace.stat().st_size == 0:
        raise RuntimeError('The trace library did not record any pixels')
    if any(digest(output / name) != value for name, value in frozen.items()):
        raise RuntimeError('Refusion changed a frozen depth map')
    if not filecmp.cmp(source / 'prior4-rgb.ply', output / 'traced.ply', shallow=False):
        raise RuntimeError('Traced cloud differs from the frozen RGB control')
    print(f'Traced cloud byte-identical to control; all {len(maps)} frozen maps unchanged.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('densify', type=Path)
    parser.add_argument('library_path', type=Path)
    args = parser.parse_args()
    fuse(args.source.resolve(), args.output.resolve(), args.densify.resolve(), args.library_path.resolve())
