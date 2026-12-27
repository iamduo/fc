"""Repeat the R10 scan-texture comparison without fitting the grain.

Estimate the input of a uniform test field at each *output* scan color
independently for every renderer. Never apply this matching to photographs.
"""
import argparse
import json
from pathlib import Path

import colour
import numpy as np

from research.e100 import benchmark, r10a, r14, r16, r17, scan_check as sc


WIDTH = 5362
LABELS = ("lightness_adjacent", "lightness_rms", "chroma_rms", "chroma_over_lightness",
          "pixel_over_aperture_sd", "apparent_rms48")


def reference(paths):
    # Skip frame 3. Its cross-channel correlation informed R5's grain.
    batches = {i: sc.scan(p, h) for i, (p, h) in enumerate(zip(paths, sc.HASHES, strict=True), start=1)
               if i != 3}
    counts = {i: len(v) for i, v in batches.items()}
    if counts != {1: 0, 2: 0, 4: 8, 5: 0, 6: 13}:
        raise ValueError("Scan patch selection changed")
    return np.vstack(list(batches.values()))


def patches(model, inputs, size, *, grain=False):
    n = len(inputs)
    step = WIDTH // n
    height = 3 * size // 2 if size >= 48 else 72
    centers = np.arange(n) * step + step // 2
    bands = np.repeat(inputs, step, axis=0)
    bands = np.pad(bands, ((0, WIDTH-len(bands)), (0, 0)), mode="edge")
    rgb = np.ascontiguousarray(np.broadcast_to(bands, (height, WIDTH, 3)), dtype=np.float32)
    data = model.render(rgb, grain=float(grain), gate_mm=36., view="lightbox")
    start = height//2 - size//2
    return np.stack([data[start:start+size, i-size//2:i+size//2] for i in centers]).astype(float)


def match(model, target):
    # Same finite difference and iteration count as the prior comparison.
    t = np.log2(target)
    y = target @ [.2126, .7152, .0722]
    x = (np.log2(.18) + np.log2(y/.12)/1.3)[:, None] + .35 * (t - np.log2(y)[:, None])

    def evaluate(points):
        pixels = patches(model, np.exp2(points), 16)
        return np.log2(np.clip(pixels.mean((1, 2)), .0001, 1.))

    for _ in range(6):
        current = evaluate(x)
        err = t - current
        if np.max(abs(err)) < .0002:
            break
        j = np.stack([(evaluate(x+step)-current)/.018 for step in np.eye(3)*.018], axis=-1)
        dx = np.einsum("ijk,ik->ij", np.linalg.pinv(j, rcond=.002), err)
        x = x + np.clip(dx, -.35, .35)
    return np.exp2(x)


def statistics(values):
    x = values.reshape(21, -1, 15)
    scores = np.stack([x[..., 3], x[..., 7], np.hypot(x[..., 8], x[..., 9]),
                       x[..., 6], x[..., 10]/x[..., 11], 1000*x[..., 11]], axis=-1)
    return np.median(scores, axis=1)


def report(values):
    def median(x):
        return dict(zip(LABELS, np.median(x, axis=0).tolist(), strict=True))

    return dict(all=median(values), frame4=median(values[:8]), frame6=median(values[8:]))


def compare(paths):
    scanned = reference(paths)
    target = scanned[:, -3:]
    observed = statistics(scanned)
    result = dict(patches=len(scanned), scan=report(observed))
    for name, model in (("r10a", r10a), ("r14", r14), ("r16", r16), ("r17", r17)):
        inputs = match(model, target)
        clean = patches(model, inputs, 192)
        diff = colour.delta_E(benchmark.lab(clean.mean((1, 2))), benchmark.lab(target))
        pixels = patches(model, inputs, 192, grain=True)
        if not (np.isfinite(pixels).all() and pixels.min() > 0 and pixels.max() < 1):
            raise ValueError("Clipped or invalid synthetic samples")
        tiles = pixels.reshape(21, 4, 48, 4, 48, 3).transpose(0, 1, 3, 2, 4, 5)
        values = statistics(sc.features(tiles.reshape(-1, 48, 48, 3), screen=False))
        result[name] = dict(**report(values), patch_errors=report(abs(values-observed)),
                            largest_match_delta_e00=float(np.max(diff)))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scans", type=Path, nargs=6, help="PhotonFolly scans in example order")
    print(json.dumps(compare(parser.parse_args().scans), allow_nan=False, indent=2))
