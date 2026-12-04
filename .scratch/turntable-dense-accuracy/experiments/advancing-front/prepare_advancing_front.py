"""Prepare the COLMAP advancing-front workspace from a benchmark holdout."""

import argparse
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / 'python'))
from turntable_advancing_front import openmvs_image_order, prepare_workspace


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cloud', type=Path)
    parser.add_argument('holdout', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--colmap', default='colmap')
    args = parser.parse_args()
    sparse = args.holdout / 'dense/sparse'
    training = json.loads((args.holdout / 'split.json').read_text())['training']
    if openmvs_image_order(sparse) != training:
        parser.error('The OpenMVS image file order does not match the holdout split')
    count, observations = prepare_workspace(args.cloud, sparse, args.output, args.colmap)
    print(f'Exported {count} points with {observations} observations across {len(training)} views')


if __name__ == '__main__':
    main()
