"""Change only the two offered OpenMVS stereo neighbors in a frozen fold."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import shutil
import time


def angular_distance(a, b):
    return abs((a - b + 180.) % 360. - 180.)


def neighbor_profiles(split):
    """Keep the nearest local view in mixed, and choose closest off-triplet views."""
    groups = split['training_triplets']
    flat = [name for batch in groups for name in batch]
    names = set(split['training'])
    angles = split['angles_degrees']
    if (len(groups) < 2 or any(len(batch) != 3 for batch in groups) or set(flat) != names
            or len(flat) != len(names) or names.intersection(split['held_out'])
            or not names <= angles.keys() or not all(math.isfinite(angles[name]) for name in names)):
        raise ValueError('Triplets must partition only the training views with known angles')
    mixed, wide = {}, {}
    for batch in groups:
        others = names.difference(batch)
        for name in batch:
            def by_distance(other):
                return angular_distance(angles[name], angles[other]), other

            local = min((other for other in batch if other != name), key=by_distance)
            wide[name] = sorted(others, key=by_distance)[:2]
            mixed[name] = [local, wide[name][0]]
    return mixed, wide


def _local_rows(file, names, split):
    expected = {name: set(group) - {name} for group in split['training_triplets'] for name in group}
    local = {}
    for line in file.read_text().splitlines():
        ref, *src = [names[int(index)] for index in line.split()]
        if ref in local or len(src) != 2 or set(src) != expected[ref]:
            raise ValueError('The original neighbors do not match the local training triplets')
        local[ref] = src
    if local.keys() != expected.keys():
        raise ValueError('The original neighbors must cover the frozen training set')
    return local


def estimate(run, tools, output, profile):
    from pose_depth import run_openmvs
    from turntable_holdout import _image_rows

    run, tools, output = run.resolve(), tools.resolve(), output.resolve()
    split = json.loads((run / 'split.json').read_text())
    mixed, wide = neighbor_profiles(split)
    names = [name for _, name, _, _ in _image_rows(run / 'dense/sparse/images.txt')]
    if len(names) != len(set(names)) or set(names) != set(split['training']):
        raise ValueError('The sparse model must contain only the frozen training views')
    ids = {name: i for i, name in enumerate(names)}
    original = run / 'neighbors.txt'
    local = _local_rows(original, names, split)
    neighbors = {'local': local, 'mixed': mixed, 'wide': wide}[profile]
    output.mkdir(parents=True)
    shutil.copytree(run / 'dense/images', output / 'dense/images')
    shutil.copytree(run / 'dense/sparse', output / 'dense/sparse')
    shutil.copyfile(run / 'inputs.npz', output / 'inputs.npz')
    if profile == 'local':
        shutil.copyfile(original, output / 'neighbors.txt')
    else:
        with (output / 'neighbors.txt').open('w') as stream:
            for name in names:
                print(ids[name], *(ids[source] for source in neighbors[name]), file=stream)

    started = time.monotonic()
    run_openmvs(output, tools)
    elapsed = time.monotonic() - started
    angles = split['angles_degrees']
    report = {'profile': profile, 'estimation_seconds': elapsed, 'sources': neighbors,
              'separation_degrees': {name: [angular_distance(angles[name], angles[source]) for source in src]
                                     for name, src in neighbors.items()},
              'sha256_dmaps': {path.name: hashlib.sha256(path.read_bytes()).hexdigest()
                              for path in sorted(output.glob('depth*.dmap'))}}
    (output / 'neighbors-report.json').write_text(json.dumps(report, indent=2, allow_nan=False) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('run', 'tools', 'output'):
        parser.add_argument(name, type=Path)
    parser.add_argument('profile', choices=('local', 'mixed', 'wide'))
    estimate(**vars(parser.parse_args()))
