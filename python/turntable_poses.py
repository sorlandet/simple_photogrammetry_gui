"""Place cameras for a turntable from the pictures and their times.

The disk's outline is an ellipse. Optical flow of points on the disk, read
around that ellipse, is the rotation of each frame. The cameras then sit on
one circle around the disk's axis.
"""

import argparse
import contextlib
import io
import json
import math
import sys
import tempfile
from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image


def ellipse_of_mask(mask):
    """Center, major radius, minor radius, and the major-axis direction."""
    ys, xs = np.nonzero(mask >= 128)
    if len(xs) < 50:
        raise SystemExit("a mask has no disk")
    cx = float(xs.mean())
    cy = float(ys.mean())
    x = xs.astype(np.float64) - cx
    y = ys.astype(np.float64) - cy
    cov = np.array(
        [[np.mean(x * x), np.mean(x * y)], [np.mean(x * y), np.mean(y * y)]],
        dtype=np.float64,
    )
    values, vectors = np.linalg.eigh(cov)
    minor = 2.0 * math.sqrt(max(float(values[0]), 1e-9))
    major = 2.0 * math.sqrt(max(float(values[1]), 1e-9))
    axis = vectors[:, 1]
    return cx, cy, major, minor, axis


def ellipse_phi(x, y, cx, cy, axis, major, minor):
    """Angle of a pixel around the disk, in the ellipse's own circle."""
    ax, ay = float(axis[0]), float(axis[1])
    bx, by = -ay, ax
    dx = x - cx
    dy = y - cy
    u = (dx * ax + dy * ay) / major
    v = (dx * bx + dy * by) / minor
    return math.atan2(v, u)


def wrap_angle(delta):
    while delta > math.pi:
        delta -= 2.0 * math.pi
    while delta < -math.pi:
        delta += 2.0 * math.pi
    return delta


def _directed_quartile(deltas):
    """Radians of this step.

    Highlights on the gloss stay put, so the median step is too small.
    The upper quartile along the median direction follows the points that moved.
    """
    values = np.asarray(deltas, dtype=np.float64)
    center = float(np.median(values))
    if abs(center) < 1e-6:
        center = float(np.sum(values))
    sign = 1.0 if center >= 0.0 else -1.0
    return sign * float(np.percentile(values * sign, 75))


def _track_points(gray, mask):
    import cv2

    for quality in (0.02, 0.01, 0.005):
        found = cv2.goodFeaturesToTrack(
            gray,
            maxCorners=120,
            qualityLevel=quality,
            minDistance=7,
            mask=mask,
            blockSize=5,
        )
        if found is not None and len(found) >= 12:
            return found
    return None


def _pair_motion(previous, nxt, points, cx, cy, axis, major, minor):
    import cv2

    found, status, _ = cv2.calcOpticalFlowPyrLK(
        previous,
        nxt,
        points,
        None,
        winSize=(21, 21),
        maxLevel=3,
    )
    deltas = []
    kept = []
    for start, end, ok in zip(
        points.reshape(-1, 2), found.reshape(-1, 2), status.reshape(-1)
    ):
        if not ok:
            continue
        delta = wrap_angle(
            ellipse_phi(float(end[0]), float(end[1]), cx, cy, axis, major, minor)
            - ellipse_phi(float(start[0]), float(start[1]), cx, cy, axis, major, minor)
        )
        if abs(delta) < 1.0:
            deltas.append(delta)
            kept.append(end)
    return deltas, kept


def rotation_steps(frames, cx, cy, axis, major, minor, mask):
    """Radians the disk turned between each pair of frames."""
    current = _track_points(frames[0], mask)
    if current is None:
        raise SystemExit("the turn could not be read from the optical flow")
    steps = []
    for previous, nxt in zip(frames, frames[1:]):
        deltas, kept = _pair_motion(previous, nxt, current, cx, cy, axis, major, minor)
        if len(deltas) < 8:
            current = _track_points(previous, mask)
            if current is None:
                raise SystemExit("the turn could not be read from the optical flow")
            deltas, kept = _pair_motion(previous, nxt, current, cx, cy, axis, major, minor)
        if len(deltas) < 8:
            raise SystemExit("the turn could not be read from the optical flow")
        steps.append(_directed_quartile(deltas))
        if len(kept) >= 12:
            current = np.asarray(kept, dtype=np.float32).reshape(-1, 1, 2)
        else:
            current = _track_points(nxt, mask)
            if current is None:
                raise SystemExit("the turn could not be read from the optical flow")
    return steps


def _moving_disk(frames):
    """Ellipse of the region that moves, before any prepared mask exists."""
    import cv2

    height, width = frames[0].shape
    accumulator = np.zeros((height, width), dtype=np.float64)
    count = len(frames)
    gap = 1 if count < 6 else 4
    seeds = [0]
    if count > 8:
        seeds = [0, count // 3, (2 * count) // 3]
    used = 0
    for start in seeds:
        end = min(start + gap, count - 1)
        if end <= start:
            continue
        flow = cv2.calcOpticalFlowFarneback(
            frames[start],
            frames[end],
            None,
            0.5,
            3,
            15,
            3,
            5,
            1.2,
            0,
        )
        accumulator += np.sqrt(flow[..., 0] ** 2 + flow[..., 1] ** 2)
        used += 1
    if used == 0:
        raise SystemExit("the turn could not be read from the optical flow")
    accumulator /= used
    cut = max(float(np.percentile(accumulator, 78)), 0.5)
    mask = np.where(accumulator >= cut, 255, 0).astype(np.uint8)
    mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((11, 11), np.uint8))
    mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
    components, labels, stats, _ = cv2.connectedComponentsWithStats(mask)
    if components <= 1:
        raise SystemExit("the turn could not be read from the optical flow")
    chosen = 1 + int(np.argmax(stats[1:, cv2.CC_STAT_AREA]))
    blob = np.where(labels == chosen, 255, 0).astype(np.uint8)
    contours, _ = cv2.findContours(blob, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    if not contours:
        raise SystemExit("the turn could not be read from the optical flow")
    contour = max(contours, key=cv2.contourArea)
    if len(contour) < 5:
        raise SystemExit("the turn could not be read from the optical flow")
    cx, cy, major, minor, axis = _fit_ellipse(contour)
    if major < 8.0 or minor / major < 0.25:
        raise SystemExit("the turn could not be read from the optical flow")
    return cx, cy, major, minor, axis


def _fit_ellipse(contour):
    import cv2

    (cx, cy), (side_w, side_h), angle = cv2.fitEllipse(contour)
    theta = math.radians(float(angle))
    # RotatedRect.angle is the width side, clockwise from +x in image coordinates.
    width_axis = np.array([math.cos(theta), math.sin(theta)], dtype=np.float64)
    height_axis = np.array([-math.sin(theta), math.cos(theta)], dtype=np.float64)
    if side_h > side_w:
        major = float(side_h) / 2.0
        minor = float(side_w) / 2.0
        axis = height_axis
    else:
        major = float(side_w) / 2.0
        minor = float(side_h) / 2.0
        axis = width_axis
    return float(cx), float(cy), major, minor, axis


def _annulus_mask(shape, cx, cy, axis, major, minor):
    height, width = shape
    yy, xx = np.mgrid[0:height, 0:width]
    ax, ay = float(axis[0]), float(axis[1])
    bx, by = -ay, ax
    dx = xx - cx
    dy = yy - cy
    u = (dx * ax + dy * ay) / major
    v = (dx * bx + dy * by) / minor
    radius = u * u + v * v
    mask = np.zeros(shape, dtype=np.uint8)
    mask[(radius >= 0.28 ** 2) & (radius <= 0.90 ** 2)] = 255
    return mask


def _eroded_mask(mask):
    import cv2

    eroded = cv2.erode((mask >= 128).astype(np.uint8) * 255, np.ones((21, 21), np.uint8))
    if int(eroded.sum()) < 100 * 255:
        return np.where(mask >= 128, 255, 0).astype(np.uint8)
    return eroded


def rotation_angles_from_steps(steps):
    angles = [0.0]
    for step in steps:
        angles.append(angles[-1] + step)
    return angles


def camera_rotation(angle, tilt, roll):
    """World-to-camera rotation with the table in XY and its normal along +Z."""
    cos_tilt = math.cos(tilt)
    sin_tilt = math.sin(tilt)
    # COLMAP looks along +Z in camera coordinates, with image Y pointing down.
    initial = np.array(
        [[0, 1, 0], [cos_tilt, 0, -sin_tilt], [-sin_tilt, 0, -cos_tilt]]
    )
    # Positive optical flow angles are clockwise on the image, so the disk
    # turns by -angle in the right-handed world coordinates.
    c = math.cos(-angle)
    s = math.sin(-angle)
    turn = np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])
    c, s = math.cos(roll), math.sin(roll)
    image_roll = np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])
    return image_roll @ initial @ turn


def quaternion(rotation):
    """COLMAP's w, x, y, z from a rotation matrix."""
    trace = float(np.trace(rotation))
    if trace > 0:
        s = math.sqrt(trace + 1.0) * 2
        w = 0.25 * s
        x = (rotation[2, 1] - rotation[1, 2]) / s
        y = (rotation[0, 2] - rotation[2, 0]) / s
        z = (rotation[1, 0] - rotation[0, 1]) / s
    elif rotation[0, 0] > rotation[1, 1] and rotation[0, 0] > rotation[2, 2]:
        s = math.sqrt(1.0 + rotation[0, 0] - rotation[1, 1] - rotation[2, 2]) * 2
        w = (rotation[2, 1] - rotation[1, 2]) / s
        x = 0.25 * s
        y = (rotation[0, 1] + rotation[1, 0]) / s
        z = (rotation[0, 2] + rotation[2, 0]) / s
    elif rotation[1, 1] > rotation[2, 2]:
        s = math.sqrt(1.0 + rotation[1, 1] - rotation[0, 0] - rotation[2, 2]) * 2
        w = (rotation[0, 2] - rotation[2, 0]) / s
        x = (rotation[0, 1] + rotation[1, 0]) / s
        y = 0.25 * s
        z = (rotation[1, 2] + rotation[2, 1]) / s
    else:
        s = math.sqrt(1.0 + rotation[2, 2] - rotation[0, 0] - rotation[1, 1]) * 2
        w = (rotation[1, 0] - rotation[0, 1]) / s
        x = (rotation[0, 2] + rotation[2, 0]) / s
        y = (rotation[1, 2] + rotation[2, 1]) / s
        z = 0.25 * s
    return w, x, y, z


def write_model(folder, names, angles, width, height, cx, cy, focal, tilt, distance, roll=0.0, *, translation=None):
    destination = Path(folder)
    destination.mkdir(parents=True, exist_ok=True)
    (destination / "cameras.txt").write_text(
        "# Camera list with one line of data per camera:\n"
        "#   CAMERA_ID, MODEL, WIDTH, HEIGHT, PARAMS[]\n"
        f"1 SIMPLE_PINHOLE {width} {height} {focal:.6f} {cx:.6f} {cy:.6f}\n"
    )
    lines = [
        "# Image list with two lines of data per image:",
        "#   IMAGE_ID, QW, QX, QY, QZ, TX, TY, TZ, CAMERA_ID, NAME",
        "#   POINTS2D[] as (X, Y, POINT3D_ID)",
    ]
    offset = f"0 0 {distance:.8f}" if translation is None else " ".join(f"{value:.8f}" for value in translation)
    for index, (name, angle) in enumerate(zip(names, angles), start=1):
        w, x, y, z = quaternion(camera_rotation(angle, tilt, roll))
        lines.append(
            f"{index} {w:.8f} {x:.8f} {y:.8f} {z:.8f} "
            f"{offset} 1 {name}"
        )
        lines.append("")
    (destination / "images.txt").write_text("\n".join(lines) + "\n")
    (destination / "points3D.txt").write_text(
        "# 3D point list with one line of data per point:\n"
        "#   POINT3D_ID, X, Y, Z, R, G, B, ERROR, TRACK[] as (IMAGE_ID, POINT2D_IDX)\n"
    )


def photos(directory):
    names = []
    for path in sorted(Path(directory).iterdir()):
        if path.suffix.lower() in {".jpg", ".jpeg", ".png"} and path.is_file():
            names.append(path.name)
    return names


def _video_frames(path):
    import cv2

    capture = cv2.VideoCapture(path)
    try:
        if not capture.isOpened():
            raise ValueError("OpenCV could not open the video")
        fps = capture.get(cv2.CAP_PROP_FPS)
        index = 0
        last_time = -1.0
        while True:
            ok, frame = capture.read()
            if not ok:
                return
            time = capture.get(cv2.CAP_PROP_POS_MSEC) / 1000.0
            if not math.isfinite(time) or time <= last_time:
                if not math.isfinite(fps) or fps <= 0:
                    raise ValueError("OpenCV could not read the video timestamps")
                time = last_time + 1 / fps
            yield index, time, frame
            index += 1
            last_time = time
    finally:
        capture.release()


def _rim_ellipse(frames, motion):
    import cv2

    cx, cy, major, minor, axis = motion
    samples = np.linspace(0, len(frames) - 1, min(25, len(frames)), dtype=int)
    median = np.median([frames[index] for index in samples], axis=0).astype(np.uint8)
    edges = cv2.Canny(cv2.GaussianBlur(median, (3, 3), 0), 35, 105)
    contours, _ = cv2.findContours(edges, cv2.RETR_LIST, cv2.CHAIN_APPROX_NONE)
    # Prefer a continuous stationary edge around the moving part of the disk.
    for contour in sorted(contours, key=len, reverse=True):
        if len(contour) < max(5, 4 * major):
            break
        x, y, a, b, direction = _fit_ellipse(contour)
        if (
            math.hypot(x - cx, y - cy) < 0.15 * major
            and 0.8 * major <= a <= 1.35 * major
            and 0.8 * minor <= b <= 1.35 * minor
        ):
            return x, y, a, b, direction
    return motion


def _find_revolution(frames, progress, mask):
    import cv2
    from scipy.signal import find_peaks

    # The first frame can precede the start of motion. Skip the leading stills.
    changes = np.diff(progress)
    positive = changes[changes > 0]
    if not positive.size:
        return None
    moving = np.flatnonzero(changes > 0.25 * np.median(positive))
    start = int(moving[0])
    lower_angle, upper_angle = 342, 405
    if progress[-1] - progress[start] < 355:
        return None

    # Match textures near the first expected 360° return. Limiting the search
    # to this window rejects the earlier repeats from symmetrical objects.
    anchors_end = min(progress[start] + 90, progress[-1] - lower_angle)
    last_anchor = max(start, int(np.searchsorted(progress, anchors_end, side="right")) - 1)
    anchors = np.linspace(start, last_anchor, min(12, last_anchor - start + 1), dtype=int)
    inside = mask[::2, ::2] > 0
    descriptors = {}

    def descriptor(index):
        if index not in descriptors:
            image = cv2.pyrDown(frames[index])
            low = cv2.GaussianBlur(image, (9, 9), 0)
            values = image[inside].astype(np.float32) - low[inside]
            values -= values.mean()
            descriptors[index] = cv2.normalize(values, None).reshape(-1)
        return descriptors[index]

    best = None
    best_score = -math.inf
    for anchor in anchors:
        lower, upper = np.searchsorted(
            progress, progress[anchor] + np.array([lower_angle, upper_angle])
        )
        if upper - lower < 3:
            continue
        reference = descriptor(anchor)
        scores = [np.dot(reference, descriptor(index)) for index in range(lower, upper)]
        peaks, _ = find_peaks(scores, height=0.4, prominence=0.08)
        for peak in peaks:
            index = lower + peak
            phase_error = abs(progress[index] - progress[anchor] - 360)
            score = scores[peak] - phase_error / 200
            if score > best_score:
                best = int(anchor), int(index)
                best_score = score
    if best is not None:
        return best
    end = int(np.searchsorted(progress, progress[start] + 360))
    return (start, end) if end < len(frames) else None


def _select_video_frames(progress, start, end, step):
    # The end frame repeats angle zero and is reserved for timing the turn.
    angles = (progress[start:end] - progress[start]) * 360 / (progress[end] - progress[start])
    targets = np.arange(0, 360, step)
    right = np.minimum(np.searchsorted(angles, targets), len(angles) - 1)
    left = np.maximum(right - 1, 0)
    offsets = np.where(targets - angles[left] <= angles[right] - targets, left, right)
    indexes = [int(start + offset) for offset in offsets]
    return indexes if len(set(indexes)) == len(targets) else []


def analyze_video(video):
    import cv2

    # Disk-backed grayscale frames keep random access for the fit and the
    # repeat search without keeping the entire clip in Python's heap.
    times = []
    shape = None
    with tempfile.TemporaryFile() as pixels:
        with contextlib.closing(_video_frames(video)) as video_frames:
            for _, time, frame in video_frames:
                gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
                height, width = gray.shape
                scale = min(1, 640 / max(width, height))
                if scale < 1:
                    gray = cv2.resize(
                        gray, (max(1, round(width * scale)), max(1, round(height * scale))),
                        interpolation=cv2.INTER_AREA,
                    )
                if shape is None:
                    shape = gray.shape
                if gray.shape != shape:
                    raise ValueError("The video changes resolution between frames")
                pixels.write(gray.tobytes())
                times.append(time)
        if len(times) < 2:
            raise ValueError("The video needs at least two frames")
        pixels.flush()
        frames = np.memmap(pixels, dtype=np.uint8, mode="r", shape=(len(times), *shape))
        return _analyze_video_frames(frames, times)


def _analyze_video_frames(frames, times):
    cx, cy, major, minor, axis = _rim_ellipse(frames, _moving_disk(frames))
    tilt = math.degrees(math.acos(min(minor / major, 1.0)))
    roll = math.degrees(0.5 * math.atan2(2 * axis[0] * axis[1], axis[0] ** 2 - axis[1] ** 2))
    mask = _annulus_mask(frames[0].shape, cx, cy, axis, major, minor)
    steps = rotation_steps(frames, cx, cy, axis, major, minor, mask)
    angles = np.rad2deg(rotation_angles_from_steps(steps))
    direction = float(np.sign(angles[-1]))
    progress = np.maximum.accumulate(angles * direction)
    revolution = _find_revolution(frames, progress, mask)
    period, selections, frame_angles = None, {}, []
    if revolution is not None:
        start, end = revolution
        period = times[end] - times[start]
        selections = {
            step: _select_video_frames(progress, start, end, step)
            for step in (3, 4, 5, 10)
        }
        scale = direction * 360 / (progress[end] - progress[start])
        frame_angles = ((progress - progress[start]) * scale).tolist()
    return {
        "period_seconds": period,
        "tilt_degrees": tilt,
        "roll_degrees": roll,
        "turn_degrees": float(progress[-1]),
        "selections": selections,
        "frame_angles_degrees": frame_angles,
    }


def export_video_frames(video, indexes, output):
    import cv2

    if not indexes or sorted(set(indexes)) != indexes or indexes[0] < 0:
        raise ValueError("Choose distinct video frame indexes in ascending order")
    target = Path(output)
    target.mkdir(parents=True, exist_ok=True)
    saved = 0
    with contextlib.closing(_video_frames(video)) as frames:
        for index, _, frame in frames:
            if index == indexes[saved]:
                file = target / f"frame_{saved + 1:04d}.jpg"
                if not cv2.imwrite(str(file), frame):
                    raise ValueError(f"OpenCV could not write {file}")
                saved += 1
                if saved == len(indexes):
                    return
    raise ValueError(f"The video ended after exporting {saved} of {len(indexes)} frames")


def measure(images, masks, capture=None):
    names = photos(images)
    if len(names) < 2:
        raise SystemExit("need at least two frames")
    ellipses = []
    grays = []
    width = height = None
    feature_mask = None
    for name in names:
        mask = np.array(Image.open(Path(masks) / f"{name}.png").convert("L"))
        with Image.open(Path(images) / name) as image:
            if width is None:
                width, height = image.size
            if capture is None:
                grays.append(np.array(image.convert("L")))
        if feature_mask is None and capture is None:
            feature_mask = _eroded_mask(mask)
        ellipses.append(ellipse_of_mask(mask))
    centers = np.median(np.array([item[:4] for item in ellipses]), axis=0)
    cx, cy, major, minor = [float(value) for value in centers]
    if capture is None:
        # Near-circular masks contribute less to the average of the undirected axes.
        roll_x, roll_y = 0.0, 0.0
        for _, _, a, b, (x, y) in ellipses:
            weight = (a - b) / a
            roll_x += weight * (x * x - y * y)
            roll_y += weight * 2 * x * y
        roll = 0.5 * math.atan2(roll_y, roll_x)
        axis = np.array([math.cos(roll), math.sin(roll)])
        tilt = math.acos(min(minor / major, 1.0))
        steps = rotation_steps(grays, cx, cy, axis, major, minor, feature_mask)
        angles = rotation_angles_from_steps(steps)
    else:
        measured = capture["angles_degrees"]
        expected = [f"frame_{index:04d}" for index in range(1, len(measured) + 1)]
        if [Path(name).stem for name in names] != expected:
            raise ValueError("The source photos do not match the saved video angles")
        angles = [math.radians(angle) for angle in measured]
        tilt = math.radians(capture["tilt_degrees"])
        roll = math.radians(capture["roll_degrees"])
        if not all(math.isfinite(value) for value in [tilt, roll, *angles]):
            raise ValueError("The saved video angles must be finite")
    focal = 1.2 * max(width, height)
    distance = focal / major
    return {
        "names": names,
        "angles": angles,
        "width": width,
        "height": height,
        "cx": cx,
        "cy": cy,
        "focal": focal,
        "tilt": tilt,
        "roll": roll,
        "distance": distance,
        "major": major,
    }


def _spoked_disk(size, cx, cy, major, minor, count, step):
    """A disk turning on a still background. One step is `step` radians."""
    yy, xx = np.mgrid[0:size, 0:size]
    background = (30 + xx * 0.2).astype(np.uint8)
    u = (xx - cx) / major
    v = (yy - cy) / minor
    radius = np.sqrt(u * u + v * v)
    disk = radius <= 1
    phi = np.arctan2(v, u)
    # Uneven marks, so a three-spoke pattern cannot alias the step.
    marks = (0.2, 1.1, 1.7, 2.6, 3.4, 4.3, 5.4)
    frames = []
    for index in range(count):
        angle = index * step
        gray = background.copy()
        gray[disk] = 20
        for mark in marks:
            delta = (phi - angle - mark + math.pi) % (2 * math.pi) - math.pi
            blob = disk & (np.abs(delta) < 0.10) & (radius > 0.5) & (radius < 0.82)
            gray[blob] = 240
        frames.append(gray)
    return frames


def _model_projections(folder, point):
    projections = []
    for line in (Path(folder) / "images.txt").read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        _, w, x, y, z, tx, ty, tz, _, _ = line.split()
        vector = np.array([float(x), float(y), float(z)])
        # Rotate by the exported COLMAP quaternion, then apply translation.
        twice_cross = 2 * np.cross(vector, point)
        camera = point + float(w) * twice_cross + np.cross(vector, twice_cross)
        camera += np.array([float(tx), float(ty), float(tz)])
        projections.append(camera[:2] / camera[2])
    return projections


def _check_camera_model():
    names = ["zero.jpg", "forward.jpg", "backward.jpg"]
    angles = [0, math.pi / 2, -math.pi / 2]
    with tempfile.TemporaryDirectory() as folder:
        write_model(folder, names, angles, 128, 96, 64, 48, 100, math.pi / 3, 4)
        axis = _model_projections(folder, np.array([0.0, 0.0, 1.0]))
        np.testing.assert_allclose(axis, [[0, -math.sqrt(3) / 7]] * 3, atol=1e-7)
        marker = _model_projections(folder, np.array([0.0, 1.0, 0.0]))
        np.testing.assert_allclose(
            marker,
            [[0.25, 0], [0, 1 / (8 - math.sqrt(3))], [0, -1 / (8 + math.sqrt(3))]],
            atol=1e-7,
        )


def _check_measured_roll(frames, mask):
    with tempfile.TemporaryDirectory() as folder:
        images, masks, model = (Path(folder) / name for name in ("images", "masks", "model"))
        images.mkdir()
        masks.mkdir()
        size = (mask.shape[1] * 2, mask.shape[0] * 2)
        rolled_mask = Image.fromarray(mask).resize(size, resample=Image.Resampling.NEAREST)
        rolled_mask = rolled_mask.rotate(-30, resample=Image.Resampling.NEAREST)
        for index, frame in enumerate(frames):
            name = f"frame_{index:03d}.png"
            image = Image.fromarray(frame).resize(size, resample=Image.Resampling.BILINEAR)
            image.rotate(-30, resample=Image.Resampling.BILINEAR).save(images / name)
            rolled_mask.save(masks / f"{name}.png")
        assert main(["--images", str(images), "--masks", str(masks), "--output", str(model)]) == 0
        axis = np.array(_model_projections(model, np.array([0.0, 0.0, 1.0])))
        direction = axis / np.linalg.norm(axis, axis=1, keepdims=True)
        # The projected table normal points 30 degrees clockwise from image up.
        np.testing.assert_allclose(direction, [[0.5, -math.sqrt(3) / 2]] * len(frames), atol=0.025)


def _write_test_video(video, frames):
    import cv2

    height, width = frames[0].shape
    writer = cv2.VideoWriter(video, cv2.VideoWriter_fourcc(*"MJPG"), 30, (width, height))
    assert writer.isOpened(), "OpenCV could not create the test video"
    try:
        for frame in frames:
            writer.write(cv2.cvtColor(frame, cv2.COLOR_GRAY2BGR))
    finally:
        writer.release()


def _check_video_sampling():
    with tempfile.TemporaryDirectory() as folder:
        video = str(Path(folder) / "disk.avi")
        size = 220
        frames = _spoked_disk(size, 110, 108, 52, 36, 210, math.tau / 180)
        _write_test_video(video, frames)

        with contextlib.redirect_stdout(io.StringIO()) as report:
            assert main(["--video", video, "--analyze"]) == 0
        analysis = json.loads(report.getvalue())
        assert abs(analysis["period_seconds"] - 6) < 0.2, analysis["period_seconds"]
        assert abs(analysis["tilt_degrees"] - 46.2) < 5, analysis["tilt_degrees"]
        for step, count in [(3, 120), (4, 90), (5, 72), (10, 36)]:
            chosen = analysis["selections"][str(step)]
            assert len(chosen) == count and sorted(set(chosen)) == chosen
            actual = np.abs([analysis["frame_angles_degrees"][index] for index in chosen])
            np.testing.assert_allclose(actual, np.arange(0, 360, step), atol=1.8)
        sparse_video = str(Path(folder) / "sparse.avi")
        _write_test_video(sparse_video, frames[::3])
        sparse = analyze_video(sparse_video)
        assert abs(sparse["period_seconds"] - 2) < 0.15
        assert all(not sparse["selections"][step] for step in (3, 4, 5))
        assert len(sparse["selections"][10]) == 36
        output = Path(folder) / "photos"
        indexes = ",".join(map(str, analysis["selections"]["10"]))
        assert main(["--video", video, "--frames", indexes, "--output", str(output)]) == 0
        assert len(list(output.glob("frame_*.jpg"))) == 36
        masks = Path(folder) / "masks"
        masks.mkdir()
        # A round mask has no tilt estimate and no texture to track. Use the
        # measured video angles and camera orientation to place the views.
        yy, xx = np.mgrid[0:size, 0:size]
        mask = Image.fromarray((255 * (((xx - 110) ** 2 + (yy - 108) ** 2) <= 52 ** 2)).astype(np.uint8))
        for image in output.iterdir():
            mask.save(masks / f"{image.name}.png")
        capture = Path(folder) / "turntable_capture.json"
        capture.write_text(json.dumps({
            "angles_degrees": list(range(0, 360, 10)),
            "tilt_degrees": 60,
            "roll_degrees": 0,
        }))
        model = Path(folder) / "model"
        with contextlib.redirect_stdout(io.StringIO()):
            assert main(["--images", str(output), "--masks", str(masks), "--output", str(model),
                         "--capture", str(capture)]) == 0
        marker = _model_projections(model, np.array([0.0, 1.0, 0.0]))
        assert len(marker) == 36
        assert marker[0][0] > 0 and abs(marker[0][1]) < 1e-7
        assert abs(marker[9][0]) < 1e-7 and marker[9][1] > 0
        assert marker[18][0] < 0 and abs(marker[18][1]) < 1e-7


def _check_partial_revolution():
    size = 120
    yy, xx = np.mgrid[0:size, 0:size] - size // 2
    radius = np.hypot(xx, yy)
    angle = np.arctan2(yy, xx)
    ring = (radius >= 20) & (radius <= 50)
    # Twelve identical marks make 330 degrees look like a full revolution.
    frames = [
        np.where(ring & (np.cos(12 * (angle - math.radians(degree))) > 0.6), 220, 30).astype(np.uint8)
        for degree in range(336)
    ]
    assert _find_revolution(frames, np.arange(336), (ring * 255).astype(np.uint8)) is None


def check():
    _check_camera_model()
    _check_video_sampling()
    _check_partial_revolution()
    size = 220
    cx, cy = 110, 108
    major, minor = 52.0, 36.0
    count = 24
    step = 2 * math.pi / count
    mask = np.zeros((size, size), dtype=np.uint8)
    yy, xx = np.mgrid[0:size, 0:size]
    disk = ((xx - cx) / major) ** 2 + ((yy - cy) / minor) ** 2 <= 1
    mask[disk] = 255
    found = ellipse_of_mask(mask)
    assert abs(found[0] - cx) < 2
    assert abs(found[1] - cy) < 2
    assert abs(found[2] - major) < 4
    frames = _spoked_disk(size, cx, cy, major, minor, count, step)
    _check_measured_roll(frames, mask)
    fit_cx, fit_cy, fit_major, fit_minor, fit_axis = _moving_disk(frames)
    assert abs(fit_cx - cx) < 8, fit_cx
    assert abs(fit_cy - cy) < 8, fit_cy
    feature_mask = _annulus_mask(frames[0].shape, fit_cx, fit_cy, fit_axis, fit_major, fit_minor)
    steps = rotation_steps(frames, fit_cx, fit_cy, fit_axis, fit_major, fit_minor, feature_mask)
    total = sum(steps) + step
    assert abs(abs(total) - 2 * math.pi) < 0.15 * 2 * math.pi, total
    backward = _spoked_disk(size, cx, cy, major, minor, count, -step)
    back_cx, back_cy, back_major, back_minor, back_axis = _moving_disk(backward)
    back_steps = rotation_steps(
        backward,
        back_cx,
        back_cy,
        back_axis,
        back_major,
        back_minor,
        _annulus_mask(backward[0].shape, back_cx, back_cy, back_axis, back_major, back_minor),
    )
    assert sum(back_steps) < 0
    assert abs(abs(sum(back_steps) - step) - 2 * math.pi) < 0.15 * 2 * math.pi, sum(back_steps)
    print("ok")


def _inverse_intrinsics(camera):
    fx, fy, cx, cy = camera["calibration"]
    return np.array([[1 / fx, 0, -cx / fx], [0, 1 / fy, -cy / fy], [0, 0, 1]])


def pose_pair_metrics(first, second, points_a, points_b):
    """Symmetric point-to-epipolar-line distances at the saved image resolution."""
    points_a = np.asarray(points_a).reshape(-1, 2)
    points_b = np.asarray(points_b).reshape(-1, 2)
    result = {"tracks": len(points_a), "p50": None, "p90": None, "matches": []}
    if len(points_a) < 12:
        return result
    ra, rb = np.asarray(first["rotation"]), np.asarray(second["rotation"])
    tx, ty, tz = rb @ (np.asarray(first["center"]) - np.asarray(second["center"]))
    cross = np.array([[0, -tz, ty], [tz, 0, -tx], [-ty, tx, 0]])
    fundamental = _inverse_intrinsics(second).T @ cross @ (rb @ ra.T) @ _inverse_intrinsics(first)
    a = np.column_stack((points_a, np.ones(len(points_a))))
    b = np.column_stack((points_b, np.ones(len(points_b))))
    lines_in_b = a @ fundamental.T
    lines_in_a = b @ fundamental
    norms_b = np.linalg.norm(lines_in_b[:, :2], axis=1)
    norms_a = np.linalg.norm(lines_in_a[:, :2], axis=1)
    usable = (norms_a > 1e-12) & (norms_b > 1e-12)
    if np.count_nonzero(usable) < 12:
        return result
    numerator = np.abs(np.sum(b[usable] * lines_in_b[usable], axis=1))
    distance = numerator * (1 / norms_a[usable] + 1 / norms_b[usable]) / 2
    p50, p90 = np.percentile(distance, [50, 90])
    result["p50"], result["p90"] = float(p50), float(p90)
    # A small, consistently ordered set of matches for the paired preview.
    sample = np.linspace(0, len(distance) - 1, min(16, len(distance)), dtype=int)
    result["matches"] = np.column_stack(
        (points_a[usable][sample] / first["size"], points_b[usable][sample] / second["size"])
    ).tolist()
    return result


def _quality_frame(camera):
    import cv2

    if not camera.get("image") or not camera.get("mask"):
        return None
    gray = cv2.imread(camera["image"], cv2.IMREAD_GRAYSCALE)
    mask = cv2.imread(camera["mask"], cv2.IMREAD_GRAYSCALE)
    width, height = camera["size"]
    if gray is None or mask is None or gray.shape != (height, width) or mask.shape != gray.shape:
        return None
    scale = min(1.0, 960 / max(width, height))
    size = (round(width * scale), round(height * scale))
    if size != (width, height):
        gray = cv2.resize(gray, size, interpolation=cv2.INTER_AREA)
        mask = cv2.resize(mask, size, interpolation=cv2.INTER_NEAREST)
    return gray, _eroded_mask(mask), np.array([width, height]) / size


def _quality_tracks(frames):
    import cv2

    first_image, first_mask, first_scale = frames[0]
    points = _track_points(first_image, first_mask)
    if points is None:
        return np.empty((0, 2)), np.empty((0, 2))
    start = points
    previous = first_image
    for image, mask, last_scale in frames[1:]:
        if len(points) == 0 or previous.shape != image.shape:
            return np.empty((0, 2)), np.empty((0, 2))
        options = {"winSize": (21, 21), "maxLevel": 3}
        forward, ok, _ = cv2.calcOpticalFlowPyrLK(previous, image, points, None, **options)
        if forward is None:
            return np.empty((0, 2)), np.empty((0, 2))
        good = ok.ravel().astype(bool) & np.isfinite(forward.reshape(-1, 2)).all(axis=1)
        start, points, forward = start[good], points[good], forward[good]
        if len(forward) == 0:
            return np.empty((0, 2)), np.empty((0, 2))
        back, ok, _ = cv2.calcOpticalFlowPyrLK(image, previous, forward, None, **options)
        if back is None:
            return np.empty((0, 2)), np.empty((0, 2))
        x, y = np.rint(forward.reshape(-1, 2)).astype(int).T
        h, w = mask.shape
        inside = (x >= 0) & (x < w) & (y >= 0) & (y < h)
        on_object = np.zeros(len(x), dtype=bool)
        on_object[inside] = mask[y[inside], x[inside]] != 0
        consistent = np.linalg.norm((back - points).reshape(-1, 2), axis=1) <= 1.0
        kept = ok.ravel().astype(bool) & on_object & consistent
        start, points = start[kept], forward[kept]
        previous = image
    # COLMAP measures the first pixel center at (0.5, 0.5).
    return (start.reshape(-1, 2) + 0.5) * first_scale, (points.reshape(-1, 2) + 0.5) * last_scale


def check_turntable_camera_pairs(request):
    """Track each posed frame toward a view about 15° farther around the disk."""
    import cv2

    cv2.setNumThreads(2)
    cameras = request["cameras"]
    angles = request.get("angles")
    count = len(cameras)

    @lru_cache(maxsize=12)
    def frame(index):
        return _quality_frame(cameras[index])

    pairs = []
    for a in range(count if angles else count - 1):
        if count < 2:
            break
        end = a + 1
        if angles:
            end = min(
                range(a + 1, a + count),
                key=lambda i: abs(angles[i % count] + 360 * (i // count) - angles[a] - 15),
            )
        b = end % count
        frames = [frame(i % count) for i in range(a, end + 1)]
        pair = {"first": a, "second": b, "tracks": 0, "p50": None, "p90": None, "matches": []}
        if any(item is None for item in frames):
            pair["missing_frame"] = True
        else:
            points_a, points_b = _quality_tracks(frames)
            pair.update(pose_pair_metrics(cameras[a], cameras[b], points_a, points_b))
        pairs.append(pair)
    return {"pairs": pairs}


def main(argv):
    if argv == ["--check"]:
        check()
        return 0
    if argv == ["--check-camera-pairs"]:
        try:
            print(json.dumps(check_turntable_camera_pairs(json.load(sys.stdin))), flush=True)
            return 0
        except (OSError, ValueError, KeyError) as error:
            print(error, file=sys.stderr)
            return 1
    parser = argparse.ArgumentParser()
    sources = parser.add_mutually_exclusive_group(required=True)
    sources.add_argument("--images")
    sources.add_argument("--video")
    parser.add_argument("--masks")
    parser.add_argument("--output")
    parser.add_argument("--analyze", action="store_true")
    parser.add_argument("--frames")
    parser.add_argument("--capture")
    args = parser.parse_args(argv)
    if args.video:
        try:
            if args.analyze:
                print(json.dumps(analyze_video(args.video)), flush=True)
            elif args.frames and args.output:
                export_video_frames(args.video, [int(index) for index in args.frames.split(",")], args.output)
            else:
                parser.error("--video requires --analyze or both --frames and --output")
        except Exception as error:
            print(error, file=sys.stderr)
            return 1
        return 0
    if not args.masks or not args.output:
        parser.error("--masks and --output are required")
    try:
        capture = json.loads(Path(args.capture).read_text()) if args.capture else None
        measured = measure(args.images, args.masks, capture)
        write_model(
            args.output,
            measured["names"],
            measured["angles"],
            measured["width"],
            measured["height"],
            measured["cx"],
            measured["cy"],
            measured["focal"],
            measured["tilt"],
            measured["distance"],
            roll=measured["roll"],
        )
    except SystemExit:
        raise
    except Exception as error:
        print(error, file=sys.stderr)
        return 1
    total = measured["angles"][-1] * 180.0 / math.pi
    tilt = measured["tilt"] * 180.0 / math.pi
    print(
        f"poses {len(measured['names'])} turn {total:.1f} tilt {tilt:.1f}",
        flush=True,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
