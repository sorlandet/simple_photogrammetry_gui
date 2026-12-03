"""Place cameras for a turntable from the pictures and their times.

The disk's outline is an ellipse. Optical flow of points on the disk, read
around that ellipse, is the rotation of each frame. The cameras then sit on
one circle around the disk's axis.
"""

import argparse
import math
import sys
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


def align_axis(axis, reference):
    if float(np.dot(axis, reference)) < 0:
        return -axis
    return axis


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
    if major < 8.0 or minor / major < 0.25:
        raise SystemExit("the turn could not be read from the optical flow")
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


def look_at(eye):
    """World-to-camera rotation and translation. The camera looks at the origin."""
    eye = np.asarray(eye, dtype=np.float64)
    forward = -eye / np.linalg.norm(eye)
    up = np.array([0.0, 1.0, 0.0])
    right = np.cross(forward, up)
    if np.linalg.norm(right) < 1e-8:
        right = np.cross(forward, np.array([1.0, 0.0, 0.0]))
    right = right / np.linalg.norm(right)
    down = np.cross(forward, right)
    rotation = np.stack([right, down, forward], axis=0)
    translation = -rotation @ eye
    return rotation, translation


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


def orbit(angle, tilt, distance):
    """Camera position after the disk has turned by angle radians."""
    eye = np.array(
        [distance * math.sin(tilt), 0.0, distance * math.cos(tilt)],
        dtype=np.float64,
    )
    c = math.cos(-angle)
    s = math.sin(-angle)
    turn = np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]], dtype=np.float64)
    return turn @ eye


def write_model(folder, names, angles, width, height, cx, cy, focal, tilt, distance):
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
    for index, (name, angle) in enumerate(zip(names, angles), start=1):
        rotation, translation = look_at(orbit(angle, tilt, distance))
        w, x, y, z = quaternion(rotation)
        lines.append(
            f"{index} {w:.8f} {x:.8f} {y:.8f} {z:.8f} "
            f"{translation[0]:.8f} {translation[1]:.8f} {translation[2]:.8f} 1 {name}"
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


def _load_gray(path, longest=360):
    image = Image.open(path).convert("L")
    width, height = image.size
    scale = longest / max(width, height)
    if scale < 1:
        image = image.resize(
            (max(1, int(width * scale)), max(1, int(height * scale))),
            Image.Resampling.BILINEAR,
        )
    return np.array(image)


def analyze_turn(images):
    """Angles, in degrees, from frames of a fixed camera. No prepared masks."""
    names = photos(images)
    if len(names) < 2:
        raise SystemExit("need at least two frames")
    grays = [_load_gray(Path(images) / name, longest=640) for name in names]
    cx, cy, major, minor, axis = _moving_disk(grays)
    ratio = min(minor / major, 1.0)
    tilt = math.acos(ratio)
    mask = _annulus_mask(grays[0].shape, cx, cy, axis, major, minor)
    steps = rotation_steps(grays, cx, cy, axis, major, minor, mask)
    degrees = [angle * 180.0 / math.pi for angle in rotation_angles_from_steps(steps)]
    return degrees, tilt * 180.0 / math.pi


def measure(images, masks):
    names = photos(images)
    if len(names) < 2:
        raise SystemExit("need at least two frames")
    ellipses = []
    grays = []
    width = height = None
    reference = None
    feature_mask = None
    for name in names:
        mask = np.array(Image.open(Path(masks) / f"{name}.png").convert("L"))
        image = Image.open(Path(images) / name).convert("L")
        if width is None:
            width, height = image.size
            feature_mask = _eroded_mask(mask)
        gray = np.array(image)
        cx, cy, major, minor, axis = ellipse_of_mask(mask)
        if reference is None:
            reference = axis
        axis = align_axis(axis, reference)
        ellipses.append((cx, cy, major, minor, axis))
        grays.append(gray)
    centers = np.median(np.array([item[:4] for item in ellipses]), axis=0)
    cx, cy, major, minor = [float(value) for value in centers]
    axis = ellipses[0][4]
    ratio = min(minor / major, 1.0)
    tilt = math.acos(ratio)
    focal = 1.2 * max(width, height)
    distance = focal / major
    steps = rotation_steps(grays, cx, cy, axis, major, minor, feature_mask)
    angles = rotation_angles_from_steps(steps)
    return {
        "names": names,
        "angles": angles,
        "width": width,
        "height": height,
        "cx": cx,
        "cy": cy,
        "focal": focal,
        "tilt": tilt,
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


def check():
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
    eye = orbit(0.0, 0.0, 4.0)
    rotation, translation = look_at(eye)
    center = rotation @ np.zeros(3) + translation
    assert abs(center[0]) < 1e-6 and abs(center[1]) < 1e-6
    print("ok")


def main(argv):
    if argv == ["--check"]:
        check()
        return 0
    parser = argparse.ArgumentParser()
    parser.add_argument("--images", required=True)
    parser.add_argument("--masks")
    parser.add_argument("--output")
    parser.add_argument("--analyze", action="store_true")
    args = parser.parse_args(argv)
    if args.analyze:
        try:
            degrees, tilt = analyze_turn(args.images)
        except SystemExit:
            raise
        except Exception as error:
            print(error, file=sys.stderr)
            return 1
        span = degrees[-1] - degrees[0]
        text = " ".join(f"{value:.3f}" for value in degrees)
        print(f"turn {span:.1f} tilt {tilt:.1f}", flush=True)
        print(f"degrees {text}", flush=True)
        return 0
    if not args.masks or not args.output:
        parser.error("--masks and --output are required")
    try:
        measured = measure(args.images, args.masks)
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
