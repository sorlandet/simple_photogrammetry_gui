"""Replay the signed near-layer audit on the frozen frame-28 restorations."""

import argparse
import json
from pathlib import Path

import cv2

from layer_support import TOLERANCE, audit_probes, signed_sector_summary


def summarize(report):
    return {'held_out_probe': report['held_out_probe'], 'training_views': report['training_views'],
            'near_raw': signed_sector_summary(report['views']),
            'near_pcl': signed_sector_summary(report['views'], cue='pcl')}


def read_audit(path):
    audit = json.loads(path.read_text())
    if audit['tolerance'] != TOLERANCE:
        raise ValueError(f'{path.name} must use the same depth tolerance')
    return summarize(audit)


def replay(project, trace, rim, first_work, first_protected, repeat_work, repeat_protected, pose_audit=()):
    traces = json.loads(trace.read_text())
    report = {'tolerance': TOLERANCE, 'rim': read_audit(rim),
              'refined_poses': [read_audit(path) for path in pose_audit], 'controls': {}}
    for group, work, protected in (('control-first', first_work, first_protected),
                                   ('control-repeat', repeat_work, repeat_protected)):
        frame = traces[group]['frame']
        probes = [{'frame': frame, 'xy': row['xy'], 'observed_face_id': row['face_id'],
                   'baseline_depth': row['baseline_depth'], 'protected_depth': row['protected_depth']}
                  for row in traces[group]['rays'] if row['same_face_as_original_hit']]
        if not probes:
            raise ValueError(f'No frozen restorations for {group}')
        audits = audit_probes(project, work, probes, {'far': work / 'tsdf.ply', 'near': protected})
        report['controls'][group] = [summarize(audit) for audit in audits]
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('project', 'trace', 'rim', 'first_work', 'first_protected', 'repeat_work', 'repeat_protected'):
        parser.add_argument(arg, type=Path)
    parser.add_argument('--pose-audit', action='append', type=Path, default=[])
    cv2.setNumThreads(1)
    print(json.dumps(replay(**vars(parser.parse_args())), indent=2, allow_nan=False))
