"""Measure visible change, never fidelity, on registered native sRGB TIFFs."""
import argparse
import json
from pathlib import Path

import colour
import numpy as np
import tifffile

from filmcomputer import photo
from research.e100 import benchmark, r10_gallery, series, series_gallery as viewer

STRIDE = 19
PAIRS = (("fc", "r16"), ("r8", "r16"), ("r10a", "r16"), ("r10b", "r16"),
         ("r10a", "r11"), ("r11", "r12"), ("r12", "r13"), ("r13", "r14"),
         ("r14", "r15"), ("r15", "r16"), ("r14", "r16"),
         ("r16", "r17"), ("fc", "r17"), ("r10a", "r17"), ("r8", "r17"))


def change(base, trial):
    if base.shape != trial.shape or base.shape[-1] != 3:
        raise ValueError("Different photo grids")
    diff = colour.delta_E(base, trial, method="CIE 2000")
    return dict(count=len(diff), median=float(np.median(diff)), p95=float(np.percentile(diff, 95)),
                p99=float(np.percentile(diff, 99)), above_one=float((diff > 1.).mean()),
                shift_lab=np.median(trial-base, axis=0).tolist())


def sample(path, points, camera, width, height):
    raw = tifffile.memmap(path, mode="r")
    if raw.dtype != np.dtype("<u2") or raw.shape != (height, width, 3):
        raise ValueError("Expected native 16-bit sRGB")
    lut = photo.decode_srgb(np.arange(65536, dtype=float)/65535.)
    views = {"frame": raw[STRIDE//2::STRIDE, STRIDE//2::STRIDE]}
    for name, (x, y, w, h) in series.crops(points, camera, width, height).items():
        views[name] = raw[y+1:y+h:3, x+1:x+w:3]
    return {k: benchmark.lab(lut[s.reshape(-1, 3)]) for k, s in views.items()}


def compare(folder, previous, points, camera, *, routes=False):
    def compare_views(a, b):
        return {k: change(a[k], b[k]) for k in a}

    models = {**r10_gallery.models(), **{k: m.identity() for k, m in series.MODELS.items()}}
    pairs = PAIRS
    if routes:
        models["r17-rgb"] = models["r17"]
        pairs = (("fc", "r10b"), ("r10b", "r17-rgb"), ("r17-rgb", "r17"),
                 ("fc", "r17-rgb"), ("fc", "r17"))
        models = {k: models[k] for k in ("fc", "r10b", "r17-rgb", "r17")}
    result = {}
    original = None
    for mode in ("assets", "plain", "camera"):
        samples = {}
        sources = set()
        for k, model in models.items():
            stem = viewer.locate(folder, previous, mode, camera, k)
            row = viewer.verify(stem, camera, mode, k, model)
            sources.add(row)
            samples[k] = sample(stem.with_suffix(".tif"), points, camera, *row[2:])
        row, = sources
        if mode == "assets":
            original = row
            keep = models if routes else ("r17", "r16", "fc", "r10a")
            metered = {k: samples[k] for k in keep}
        else:
            if row[0] != original[0] or row[2:] != original[2:] or (mode == "plain" and row != original):
                raise ValueError("Changed input or size")
            result["metered_to_"+mode] = {k: compare_views(metered[k], samples[k]) for k in metered}
        result[mode] = {a+"_to_"+b: compare_views(samples[a], samples[b]) for a, b in pairs}
    return result


def bracket(folder, previous, points, camera):
    samples = {}
    rows = set()
    for k in ("r16", "r17"):
        identity = series.MODELS[k].identity()
        for mode in ("assets", "bracket"):
            stem = viewer.locate(folder, previous, mode, camera, k)
            row = viewer.verify(stem, camera, mode, k, identity)
            rows.add(row)
            samples[k, mode] = sample(stem.with_suffix(".tif"), points, camera, *row[2:])
    if len(rows) != 1:
        raise ValueError("Changed input or size")
    return {mode: {region: change(values, samples["r17", mode][region])
                   for region, values in samples["r16", mode].items()}
            for mode in ("assets", "bracket")}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=series.FOLDER.parent)
    parser.add_argument("--previous", type=Path, default=Path("output/E100-R10"))
    parser.add_argument("--points", type=Path, required=True)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--routes", action="store_true", help="Compare profile and RAW paths in isolation")
    group.add_argument("--bracket", action="store_true", help="R16 and R17 at 0 and +2 EV")
    args = parser.parse_args()
    measure = bracket if args.bracket else compare
    extra = {"routes": True} if args.routes else {}
    data = {k: measure(args.folder, args.previous, viewer.read(args.points), k, **extra) for k in viewer.CAMERAS}
    print(json.dumps(dict(frame_stride=STRIDE, cameras=data), indent=2, allow_nan=False))
