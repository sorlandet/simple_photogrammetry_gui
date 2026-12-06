"""Audit fivefold wheel symmetry as negative evidence without changing a mesh."""

import argparse
from itertools import combinations
import json
from pathlib import Path

import cv2
import numpy as np

from opening_rays import point_votes
from training_motion import comparable_rays
from turntable_free_space import SECTOR_COUNT, _separated_support, load_rgb_fusion_inputs
from turntable_mesh_free_space import rgb_space_limits
from turntable_spoke_symmetry import rotate_xy
from turntable_tsdf import _confirmed_views


COPY_ANGLES = (0, 72, 144, 216, 288)
STATES = ("clear", "metal", "conflict", "unknown")
RADIAL_BAND = (.33, .65)
SECTOR_PAIRS = [
    (1 << a) | (1 << b) for a, b in combinations(range(SECTOR_COUNT), 2)
    if (b - a) not in (1, SECTOR_COUNT - 1)
]


def circular_copies(xyz, angles):
    return np.stack([np.column_stack((rotate_xy(xyz[:, :2], angle), xyz[:, 2]))
                     for angle in angles])


def disjoint_clear_copies(background):
    """Find two different physical copies with disjoint pairs of camera sectors."""
    safe = np.zeros(background.shape[1], dtype=bool)
    # Use a lookup to test whether a bitset contains a separated pair.
    separated = _separated_support(np.arange(1 << SECTOR_COUNT, dtype=np.uint16))
    for pair in SECTOR_PAIRS:
        first = (background & pair) == pair
        if not first.any():
            continue
        other = separated[background & ((1 << SECTOR_COUNT) - 1 - pair)]
        combinations_count = first.sum(axis=0) * other.sum(axis=0) - (first & other).sum(axis=0)
        safe |= combinations_count > 0
    return safe


def classify_votes(background, metal, rule):
    free = _separated_support(background)
    foreground = _separated_support(metal)
    if rule == "direct":
        clear, supported = free[0], foreground[0]
    else:
        supported = foreground.any(axis=0)
        if rule == "any":
            clear = free.any(axis=0)
        elif rule == "two":
            clear = free.sum(axis=0) >= 2
        elif rule == "disjoint":
            clear = disjoint_clear_copies(background)
        else:
            raise ValueError(f"Unknown symmetry rule: {rule}")
    return np.select([clear & supported, clear, supported], ["conflict", "clear", "metal"], default="unknown")


def counts(labels):
    return {state: int((labels == state).sum()) for state in STATES}


def audit_groups(groups, rgb_views, depths):
    rgb_limits = list(rgb_space_limits(rgb_views))
    outcomes = {}
    for name, world in groups.items():
        row = {"evaluated_rays": len(world)}
        for control, angles in (("fivefold", COPY_ANGLES), ("half_pitch", tuple(a+36 for a in COPY_ANGLES))):
            copies = circular_copies(world, angles)
            free = np.array([point_votes(xyz, rgb_limits) for xyz in copies])
            metal = np.array([point_votes(xyz, depths, matching_tolerance=.02) for xyz in copies])
            rules = ("direct", "any", "two", "disjoint") if control == "fivefold" else ("any", "two", "disjoint")
            row[control] = {rule: counts(classify_votes(free, metal, rule)) for rule in rules}
            if control == "fivefold":
                native = classify_votes(free, metal, "direct")
                strict = classify_votes(free, metal, "disjoint")
                row["new_strict_clear"] = int(((strict == "clear") & (native != "clear")).sum())
                row["rgb_qualified_per_copy"] = _separated_support(free).sum(axis=1).tolist()
        outcomes[name] = row
    return {"training_views": len(rgb_views), "radius": list(RADIAL_BAND), "groups": outcomes}


def audit(project, run, rays_path):
    rgb = run / "rgb"
    _, rgb_views, _, _ = load_rgb_fusion_inputs(project, rgb)
    _, depths = _confirmed_views(rgb, run / "pcl.ply", run / "pcl.json")
    with np.load(rays_path) as rays:
        groups = comparable_rays(rays, radius=RADIAL_BAND)
    return audit_groups(groups, rgb_views, depths)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("project", "run", "rays"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    cv2.setNumThreads(1)
    print(json.dumps(audit(args.project, args.run, args.rays), indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
