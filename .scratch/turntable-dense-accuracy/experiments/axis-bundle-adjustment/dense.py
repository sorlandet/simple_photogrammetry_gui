"""Replay OpenMVS with a fixed source split and either saved or adjusted poses."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sys
import subprocess

repo = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(repo / 'python'))
from turntable_free_space import depth_view_ids
from turntable_holdout import _image_rows, prepare_holdout


def execute(run, log, tool, *args):
    with (run / log).open('wb') as output:
        subprocess.run(
            [str(tool), *map(str, args)], cwd=run, stdout=output,
            stderr=subprocess.STDOUT, check=True,
        )


def replay(project, work, tools, sector, label):
    run = work / f'{sector}-{label}'
    split_file = run / 'split.json'
    if split_file.exists():
        split = json.loads(split_file.read_text())
    else:
        split = prepare_holdout(project, run, sector, 50)
    if label == 'axis':
        adjusted = _image_rows(work / str(sector) / 'sparse/images.txt')
        fitted = {name: row for _, name, row, _ in adjusted}
        training = split['training']
        assert len(adjusted) == len(training) + len(split['held_out'])
        pose_file = run / 'dense/sparse/images.txt'
        requested = ''.join(f'{fitted[name]}\n\n' for name in training)
        if (run / 'model_colmap.mvs').exists() and pose_file.read_text() != requested:
            raise ValueError(f'Saved camera poses changed for {run.name}; use a new benchmark directory')
        pose_file.write_text(requested)
    print(run.name, len(split['training']), 'input views', flush=True)
    if not (run / 'model_colmap.mvs').exists():
        execute(run, 'import.log', tools / 'InterfaceCOLMAP',
                '--working-folder', run / 'dense', '--input-file', run / 'dense',
                '--output-file', run / 'model_colmap.mvs')

    common = ('--input-file', 'model_colmap.mvs', '--working-folder', run,
              '--max-resolution', 1024, '--roi-border', 10, '--mask-path', 'openmvs_masks',
              '--ignore-mask-label', 0, '--view-neighbors-file', 'turntable_neighbors.txt',
              '--gpu-device', 'cpu', '--max-threads', 8)
    wanted = {int(Path(name).stem.split('_')[1]) for name in split['training']}
    if len(list(run.glob('depth*.dmap'))) != len(wanted):
        execute(run, 'maps.log', tools / 'DensifyPointCloud', *common,
                '--output-file', 'maps.mvs', '--fusion-mode', 1)
    headers = [depth_view_ids(file.read_bytes()) for file in run.glob('depth*.dmap')]
    assert len(headers) == len(wanted)
    assert {ids[0] for ids in headers} == wanted
    assert all(set(ids) <= wanted for ids in headers)
    if not (run / 'prior4.ply').is_file():
        execute(run, 'fusion.log', tools / 'DensifyPointCloud', *common,
                '--output-file', 'prior4.ply', '--geometric-iters', 0,
                '--postprocess-dmaps', 0, '--fusion-prior-weight', 4)
    assert (run / 'prior4.ply').stat().st_size > 0
    print(run.name, len(headers), 'validated depth maps', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('project', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('tools', type=Path)
    parser.add_argument('branches', nargs='*', choices=('fixed', 'axis'), default=['fixed', 'axis'])
    args = parser.parse_args()
    with ThreadPoolExecutor(max_workers=2) as executor:
        futures = [
            executor.submit(replay, args.project.resolve(), args.output.resolve(),
                            args.tools.resolve(), sector, label)
            for label in args.branches for sector in (30, 300)
        ]
        for future in futures:
            future.result()


if __name__ == '__main__':
    main()
