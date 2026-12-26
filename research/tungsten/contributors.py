"""Trace modeled red return to source regions without extrapolating clipped light.

Classify each 2×2 Bayer block before demosaicing. These are contributions from
the corresponding *decoded positions*, not recovered scene irradiance. Neighbors
can influence their values through demosaicing and white balance.
"""
import argparse
import json
from pathlib import Path

import numpy as np
from scipy.ndimage import distance_transform_edt

from filmcomputer import photo
from . import halation, highlights, identity, negative, transport

GROUPS = ("clear", "partial", "all_four")
BANDS = ((0, 100), (100, 300), (300, 500))


def measure(rgb, count, box, revision=8, gate_mm=36.):
    """Sum indirect red-record exposure in bands just outside near-ceiling sources."""
    if revision not in (7, 8):
        raise ValueError("Compare R7 or R8")
    h, w = rgb.shape[:2]
    if count.shape != (h//2, w//2) or h % 2 or w % 2:
        raise ValueError("Bayer blocks and decoded image do not align")
    x, y, width, height = box
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid native crop")

    pitch = 1000.*gate_mm/max(h, w)
    cfg = negative.Settings(gate_mm=gate_mm, grain=0., diffusion=0.)
    grid = halation.grid_step(pitch)
    pad = (int(np.ceil(transport.EXTENT/(pitch*grid))) + 2)*grid
    top, left = max(0, y-pad)//grid*grid, max(0, x-pad)//grid*grid
    light = rgb[top:y+height+pad, left:x+width+pad]
    cut = np.s_[y-top:y-top+height, x-left:x-left+width]
    mask = highlights.region(count, (left, top, light.shape[1], light.shape[0]))
    result = dict(box=list(box), pitch_um=pitch, near_ceiling=highlights.summary(mask[cut]), bands=[])
    if not np.any(mask):
        return result

    # Retain nearby emitters outside the crop and use the actual grid origin.
    distance = distance_transform_edt(mask == 0)[cut]*pitch
    # Zero only the direct path in a private copy of the standard response.
    # Integrate the same transfer, with the same light and no development.
    table = transport.lookup(1., None).copy()
    table[..., :3] = 0.
    engine = identity.capture(revision)

    def returned(positions=None):
        source = light if positions is None else light * positions[..., None]
        return engine.expose(source, pitch, cfg, table)[cut][..., 0].copy()

    total = returned()
    parts = np.stack([returned(m) for m in (mask == 0, (mask > 0) & (mask < 4), mask == 4)])
    peak = float(total.max())
    error = float(np.max(np.abs(total - parts.sum(0))))
    if error > 1.e-5*peak:
        raise ValueError("Separated paths failed to reproduce total red return")
    result["relative_to_peak_error"] = error/peak if peak else 0.
    for lo, hi in BANDS:
        band = (distance > lo) & (distance <= hi)
        sums = parts[:, band].sum(1, dtype=float)
        if not sums.sum():
            continue
        shares = dict(zip(GROUPS, (sums/sums.sum()).tolist()))
        result["bands"].append(dict(from_um=lo, to_um=hi, pixels=int(band.sum()), shares=shares))
    return result


def audit(raw, boxes, revision):
    model = identity.registered(revision)
    count, _ = highlights.near_ceiling(raw)
    frame = photo.load(raw, edge=0, daylight_gate=True)
    return dict(revision=model["revision"], renderer_sha256=model["reference_sha256"],
                input_version=photo.INPUT_VERSION, source_sha256=frame.digest,
                gate_mm=36., anchor_ev=frame.anchor,
                windows=[measure(frame.rgb, count, box, revision) for box in boxes])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("raw", type=Path)
    parser.add_argument("--revision", type=int, choices=(7, 8), default=8)
    parser.add_argument("--box", nargs=4, type=int, action="append", required=True,
                        metavar=("X", "Y", "WIDTH", "HEIGHT"))
    args = parser.parse_args()
    print(json.dumps(audit(args.raw, args.box, args.revision), indent=2, allow_nan=False))
