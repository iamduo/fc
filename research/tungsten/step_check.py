"""Does grain get finer as exposure increases? A second, neutral 800T scene.

Evaluate only. Summarize five disjoint patches per gray step. Feed the
metered digital means through the films at the scan pitch without importing
the digital camera's noise. No fitted display transfer or scan blur.
"""
import argparse
from dataclasses import replace
import json
from pathlib import Path

import numpy as np
from scipy.stats import spearmanr

from filmcomputer import photo
from . import identity, negative, texture_check as check


DIGITAL = "cd95f0582e80dfff66fada95895f49b6bdb6cc387789a485f5670932a2a3296e"
STEPS = np.arange(14)
SIZE = 128
BAND = 176
GATE = 36. * len(STEPS) * BAND / 5414.


def sample(image, columns, rows):
    radius = SIZE // 2
    samples = [[check.stats(image[y-radius:y+radius, x-radius:x+radius]) for y in rows]
               for x in columns]
    return [check.summarize(row) for row in samples]


def trends(rows):
    data = {key: np.asarray([r[key] for r in rows]) for key in rows[0]}
    if not np.all(np.diff(data["lightness"]) > 0.):
        raise ValueError("Check patch order")
    # Dark and bright quartiles. A Spearman trend does not assume equal EV steps.
    return {key: dict(dark=float(np.median(v[:4])), bright=float(np.median(v[-4:])),
                      rank=float(spearmanr(v, STEPS).statistic)) for key, v in data.items()}


def simulate(frame, arm):
    if arm == "v5":
        from filmcomputer.darkroom import Darkroom, Finish, Settings
        finish = Finish(diffusion=0., halation=0., gate_mm=GATE)
        cfg = Settings(negative_stock="cinestill800t", assist=False, finish=finish)
        return Darkroom(frame).resolve(cfg).render(frame, accelerated=True)
    revision = int(arm[1:])
    settings = negative.Settings(diffusion=0., halation=0., gate_mm=GATE)
    opts = identity.rendering(revision, frame.info.get("scene_wb"))
    return identity.projection(revision).render(frame.rgb, settings, **opts)


def compare(folder, released=False):
    original = check.scan(folder, 17)
    columns = np.rint(764 + STEPS*(214 + .50*STEPS)).astype(int)
    observed = sample(original / 255., columns, (1200, 1500, 1800, 2100, 2400))
    frame = photo.load(folder / "raw23.rw2", edge=1440, daylight_gate=True, expected=DIGITAL)
    if frame.rgb.shape[:2] != (1082, 1440):
        raise ValueError("Check RAW orientation")
    centers = np.rint(318 + STEPS*(50.48 + .136*STEPS)).astype(int)
    colors = np.stack([np.median(frame.rgb[420:660, x-12:x+12], axis=(0, 1)) for x in centers])
    if not np.all(np.diff(colors @ photo.REC2020_Y) > 0.):
        raise ValueError("RAW sample order")
    strips = np.broadcast_to(colors.repeat(BAND, axis=0), (5*SIZE, len(colors)*BAND, 3))
    field = replace(frame, rgb=strips.copy())
    outcome = {"scan": trends(observed)}
    for arm in ("r3", "r4", "r6", "r7") + (("v5",) if released else ()):
        test = check.field(simulate(field, arm))
        estimates = sample(test, BAND//2 + BAND*STEPS, range(SIZE//2, 5*SIZE, SIZE))
        errors = {k: float(np.median([abs(o[k]-e[k]) for o, e in zip(observed, estimates, strict=True)]))
                  for k in observed[0]}
        outcome[arm] = dict(**trends(estimates), median_absolute_error=errors)
    return outcome


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    p.add_argument("--released", action="store_true")
    args = p.parse_args()
    print(json.dumps(compare(args.folder, args.released), indent=2, allow_nan=False))
