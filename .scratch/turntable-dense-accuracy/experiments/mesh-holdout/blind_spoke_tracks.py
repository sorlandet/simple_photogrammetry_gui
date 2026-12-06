"""Freeze RGB tracks in spoke regions where the two mesh depths disagree."""

import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path

import cv2
import numpy as np

from layer_support import GRID, TOLERANCE
from training_motion import track_path
from turntable_free_space import _read_image
from turntable_spoke_symmetry import load_cameras


CORNER_QUALITY = .01
PATH_AGREEMENT_PX = 1.
MIN_ANCHOR_MOTION_PX = 4.
SAME_ANCHOR_PX = 2.
VIDEO_HINT_RADIUS = 2
VIDEO_MATCH_MAX_ERROR = 3.
VIDEO_MATCH_MIN_MARGIN = 1.
MAX_TRIPLET_REPROJECTION_PX = 2.


def select_regions(image, mask, *, all_positive_corners=False):
    if image.ndim != 2 or image.shape != mask.shape:
        raise ValueError('Expected a grayscale image and the unsigned mask in the same grid')
    _, regions, stats, _ = cv2.connectedComponentsWithStats(mask.astype(np.uint8), connectivity=8)
    score = cv2.cornerMinEigenVal(image, blockSize=5)
    threshold = 0. if all_positive_corners else CORNER_QUALITY * score[mask].max(initial=0.)
    rows = []
    for label, (left, top, width, height, size) in enumerate(stats[1:], 1):
        local = np.s_[top:top + height, left:left + width]
        region = regions[local] == label
        eligible = np.where(region, score[local], -np.inf)
        y, x = np.unravel_index(eligible.argmax(), eligible.shape)
        strongest = eligible[y, x]
        start = [int(x + left), int(y + top)] if strongest >= threshold and strongest > 0 else None
        rows.append({'region': label, 'region_pixels': int(size), 'start': start})
    return rows


def anchor_endpoints(images, xy):
    adjacent, adjacent_ok = track_path(images, xy)
    alternate = images[::2] + ([images[-1]] if len(images) % 2 == 0 else [])
    skipped, skipped_ok = track_path(alternate, xy) if len(alternate) != len(images) else (adjacent, adjacent_ok)
    h, w = images[-1].shape
    distance = np.linalg.norm(skipped - adjacent, axis=1)
    result = []
    for pos, ok, skip_ok, gap in zip(adjacent, adjacent_ok, skipped_ok, distance, strict=True):
        if not ok:
            status = 'adjacent_lk_failed'
        elif not skip_ok:
            status = 'skip_lk_failed'
        elif not ((0 <= pos[0] < w) and (0 <= pos[1] < h)):
            status = 'endpoint_outside'
        elif gap > PATH_AGREEMENT_PX:
            status = 'path_disagreement'
        else:
            status = 'ok'
        result.append({'status': status, 'endpoint': pos.tolist() if status == 'ok' else None,
                       'path_disagreement_px': float(gap) if ok and skip_ok else None})
    return result


def track_regions(images, source, regions):
    if not 0 < source < len(images) - 1:
        raise ValueError('The source must be between two held-out anchors')
    rows = [dict(region, status='no_corner') for region in regions]
    to_track = [row for row in rows if row['start'] is not None]
    if not to_track:
        return rows
    xy = np.asarray([row['start'] for row in to_track], np.float32)
    left = anchor_endpoints(images[source::-1], xy)
    right = anchor_endpoints(images[source:], xy)
    for row, start, end in zip(to_track, left, right, strict=True):
        row.update(anchor_start=start, anchor_end=end)
        if start['status'] != 'ok' or end['status'] != 'ok':
            row['status'] = 'anchor_failed'
            continue
        motion = float(np.linalg.norm(np.subtract(end['endpoint'], start['endpoint'])))
        row['anchor_motion_px'] = motion
        row['status'] = 'rgb_accepted' if motion >= MIN_ANCHOR_MOTION_PX else 'low_anchor_motion'
    return rows


def anchor_clusters(rows):
    """Keep near-duplicates together without joining locations through a chain of close matches."""
    clusters = []
    for row in rows:
        if row['status'] != 'rgb_accepted':
            continue
        points = np.asarray([row[key]['endpoint'] for key in ('anchor_start', 'anchor_end')])
        for group in clusters:
            if all(np.all(np.linalg.norm(points - other, axis=1) <= SAME_ANCHOR_PX) for _, other in group):
                group.append((row['id'], points))
                break
        else:
            clusters.append([(row['id'], points)])
    return [[key for key, _ in group] for group in clusters]


def export_masks(labels_path, raster, output):
    annotations = json.loads(labels_path.read_text())
    if annotations['size'] != list(GRID):
        raise ValueError('Expected spoke labels in the Dense grid')
    masks = {}
    for name, labels in sorted(annotations['frames'].items()):
        baseline, protected = (np.load(raster / f'{tag}-{Path(name).stem}.npy', allow_pickle=False)
                               for tag in ('baseline', 'gap_0.04_bria_4'))
        metal = np.zeros(GRID[::-1], np.uint8)
        cv2.fillPoly(metal, [np.asarray(poly, np.int32) for poly in labels['spoke']], 1)
        paired = (metal != 0) & np.isfinite(baseline) & np.isfinite(protected) & (baseline > 0) & (protected > 0)
        delta = np.zeros(GRID[::-1], np.float64)
        np.subtract(baseline, protected, where=paired, out=delta)
        masks[name] = np.abs(delta) > TOLERANCE
    np.savez_compressed(output, **masks)
    return {name: int(mask.sum()) for name, mask in masks.items()}


def verified_frame_matches(saved, video, hints):
    """Treat import indices as nearby hints and confirm a unique RGB match."""
    def signature(image):
        return cv2.resize(image, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32)

    signatures = {index: signature(image) for index, image in video.items()}
    matches = []
    for image, hint in zip(saved, hints, strict=True):
        expected = signature(image)
        candidates = sorted((float(np.abs(expected - sample).mean()), index)
                            for index, sample in signatures.items() if abs(index - hint) <= VIDEO_HINT_RADIUS)
        if (len(candidates) < 2 or candidates[0][0] > VIDEO_MATCH_MAX_ERROR
                or candidates[1][0] - candidates[0][0] < VIDEO_MATCH_MIN_MARGIN):
            raise ValueError(f'No unambiguous RGB video frame near import hint {hint}')
        error, index = candidates[0]
        matches.append({'video_index': index, 'import_hint': hint, 'mean_abs_gray': error,
                        'margin_to_next_candidate': candidates[1][0] - error})
    if any(b['video_index'] <= a['video_index'] for a, b in zip(matches, matches[1:])):
        raise ValueError('The saved frames must match distinct video frames in temporal order')
    return matches


def decode_video_window(video_path, first, last):
    capture = cv2.VideoCapture(str(video_path))
    if not capture.isOpened():
        raise ValueError('Could not open the original video')
    images = {}
    try:
        for index in range(last + 1):
            ok, image = capture.read()
            if not ok:
                break
            if index >= first:
                gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)
                images[index] = cv2.resize(gray, GRID, interpolation=cv2.INTER_AREA)
    finally:
        capture.release()
    return images


def insert_video_frames(names, saved, video_path, import_path):
    exported = json.loads(import_path.read_text())
    step = str(exported['step_degrees'])
    selection = exported['analysis']['selections'][step]
    hints = [int(selection[int(Path(name).stem.rsplit('_', 1)[1]) - 1]) for name in names]
    decoded = decode_video_window(video_path, max(0, min(hints) - VIDEO_HINT_RADIUS), max(hints) + VIDEO_HINT_RADIUS)
    matches = verified_frame_matches(saved, decoded, hints)
    first, last = matches[0]['video_index'], matches[-1]['video_index']
    # Preserve the pixel values of every registered frame, adding only the in-between originals.
    decoded.update({match['video_index']: image for match, image in zip(matches, saved, strict=True)})
    return ([decoded[index] for index in range(first, last + 1)],
            {name: match['video_index'] - first for name, match in zip(names, matches, strict=True)},
            dict(zip(names, matches, strict=True)))


def freeze(images_dir, split_path, masks_path, first=62, last=70, all_positive_corners=False,
           video=None, video_import=None):
    split = json.loads(split_path.read_text())
    training, withheld = set(split['training']), set(split['held_out'])
    names = [f'frame_{index:04d}.png' for index in range(first, last + 1)]
    if len(names) < 3 or not set(names) <= withheld or withheld & training:
        raise ValueError('The entire RGB tracking window must be held out')
    with np.load(masks_path, allow_pickle=False) as data:
        masks = dict(data)
    if not masks or not masks.keys() <= set(names[1:-1]):
        raise ValueError('Every source must be strictly between the anchors')
    images = [cv2.resize(_read_image(images_dir / name, cv2.IMREAD_GRAYSCALE), GRID,
                         interpolation=cv2.INTER_AREA) for name in names]
    if bool(video) != bool(video_import):
        raise ValueError('Specify the source video and the saved import report together')
    indices = {name: index for index, name in enumerate(names)}
    matches = None
    if video:
        images, indices, matches = insert_video_frames(names, images, video, video_import)
    by_frame, all_rows, mask_hashes = {}, [], {}
    for name, mask in sorted(masks.items()):
        if mask.dtype != np.bool_ or mask.shape != GRID[::-1]:
            raise ValueError('Only an unsigned boolean mask may enter RGB track selection')
        mask_hashes[name] = sha256(mask.tobytes()).hexdigest()
        index = indices[name]
        regions = select_regions(images[index], mask, all_positive_corners=all_positive_corners)
        tracks = track_regions(images, index, regions)
        for row in tracks:
            row['id'] = f'{name}:{row["region"]}'
        by_frame[name] = {'mask_pixels': int(mask.sum()), 'regions': len(tracks), 'tracks': tracks}
        all_rows.extend(tracks)
    groups = anchor_clusters(all_rows)
    result = {'image_size': list(GRID), 'tracking_frames': names, 'unsigned_mask_sha256': mask_hashes,
              'corner_quality': 0. if all_positive_corners else CORNER_QUALITY,
              'path_agreement_px': PATH_AGREEMENT_PX,
              'min_anchor_motion_px': MIN_ANCHOR_MOTION_PX, 'same_anchor_px': SAME_ANCHOR_PX,
              'status_counts': Counter(row['status'] for row in all_rows),
              'anchor_clusters': groups, 'frames': by_frame}
    if matches is not None:
        result.update(matched_video_frames=matches, tracking_path_length=len(images))
    return result


def check_triplet(cameras, points):
    """Triangulate the two anchors without the source observation, then check all three."""
    left, _, right = projections = [k @ np.column_stack((r, t)) for r, t, k in cameras]
    a, _, b = xy = np.asarray(points, dtype=np.float64)
    hom = cv2.triangulatePoints(left, right, a[:, None], b[:, None])[:, 0]
    if not np.isfinite(hom).all() or abs(hom[3]) < 1e-12:
        return {'status': 'not_triangulable', 'error_px': None}
    projected = np.asarray([p @ (hom / hom[3]) for p in projections])
    if np.any(projected[:, 2] <= 0):
        return {'status': 'behind_camera', 'error_px': None}
    errors = np.linalg.norm(projected[:, :2] / projected[:, 2, None] - xy, axis=1)
    status = 'pose_agreement' if errors.max() <= MAX_TRIPLET_REPROJECTION_PX else 'reprojection_mismatch'
    return {'status': status, 'error_px': errors.tolist()}


def verify(frozen_path, model, split_path):
    frozen = json.loads(frozen_path.read_text())
    split = json.loads(split_path.read_text())
    names = frozen['tracking_frames']
    if (frozen['image_size'] != list(GRID) or not set(names) <= set(split['held_out'])
            or set(names) & set(split['training']) or not frozen['frames'].keys() <= set(names[1:-1])):
        raise ValueError('Every verification image must be held out at the measurement grid')
    cameras = load_cameras(model, GRID)
    checks = {}
    for source, entries in sorted(frozen['frames'].items()):
        triplet = [cameras[name] for name in (names[0], source, names[-1])]
        for row in entries['tracks']:
            if row['status'] == 'rgb_accepted':
                points = [row['anchor_start']['endpoint'], row['start'], row['anchor_end']['endpoint']]
                checks[row['id']] = check_triplet(triplet, points)
    passed = [[key for key in group if checks[key]['status'] == 'pose_agreement']
              for group in frozen['anchor_clusters']]
    return {'max_reprojection_px': MAX_TRIPLET_REPROJECTION_PX, 'track_checks': checks,
            'status_counts': Counter(result['status'] for result in checks.values()),
            'verified_clusters': [group for group in passed if group]}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    mask = commands.add_parser('mask')
    for arg in ('labels_path', 'raster', 'output'):
        mask.add_argument(arg, type=Path)
    track = commands.add_parser('track')
    for arg in ('images_dir', 'split_path', 'masks_path'):
        track.add_argument(arg, type=Path)
    track.add_argument('--first', type=int, default=62)
    track.add_argument('--last', type=int, default=70)
    track.add_argument('--all-positive-corners', action='store_true')
    track.add_argument('--video', type=Path)
    track.add_argument('--video-import', type=Path)
    verification = commands.add_parser('verify')
    for arg in ('frozen_path', 'model', 'split_path'):
        verification.add_argument(arg, type=Path)
    args = vars(parser.parse_args())
    command = args.pop('command')
    cv2.setNumThreads(1)
    action = {'mask': export_masks, 'track': freeze, 'verify': verify}[command]
    print(json.dumps(action(**args), indent=2, allow_nan=False))
