"""Hold R16 development fixed while varying the input. No image-based fitting."""
import argparse
import json
from pathlib import Path

import colour
import numpy as np

from filmcomputer import photo, spectra
from research.e100 import proof, r10a, r14, r16, series_camera, spectral as spec


def summary(lab, reference):
    differences = colour.delta_E(lab, reference)
    return dict(median_lab=np.median(lab, axis=0).tolist(), median_delta_e00=float(np.median(differences)),
                p95_delta_e00=float(np.percentile(differences, 95)))


def sample(direct, shared, anchor):
    """Fixed grid sampler. Exclude near-black and strong highlights from both."""
    if direct.shape != shared.shape:
        raise ValueError("Different decoded images")
    a, b = [img[12::24, 12::24].reshape(-1, 3) for img in (direct, shared)]
    keep = (a.max(1) < min(.75, .8*2.**anchor)) & (a.min(1) > .01)
    valid = np.flatnonzero(keep)
    if not len(valid):
        raise ValueError("No usable grid samples")
    if len(valid) > 18000:
        valid = valid[np.rint(np.linspace(0, len(valid)-1, 18000)).astype(int)]
    return a[valid], b[valid]


def audit(path, folder=None):
    """Measure changes relative to R16. Small values indicate similarity only."""
    key, neutral, matrices = proof.metadata(path)
    light = r16.daylight(neutral, matrices)
    src = photo.load(path, edge=0, daylight_gate=False)
    raw = proof.camera_input(path, src.anchor)
    a, b = sample(raw, src.rgb, src.anchor)
    actual = r16.predictor(key, light)
    standard = dict(spectrum=spec.lamp("D55"), kelvin=5500)
    d55 = r16.predictor(key, standard)
    white = matrices[0][1] @ (standard["spectrum"] @ spec.observer_xyz())
    factor = neutral/(white/white[1])
    lab = series_camera.screenless(actual.predict(a), r16.develop)
    base = r14.predictor(key, light)
    layers = {
        "r14": (base.predict(a), r14.develop),
        "without_sky": (actual.material.predict(a), r16.develop),
        "full_white": (r16.predictor(key, r10a.daylight(neutral, matrices)).predict(a), r16.develop),
        "fixed": (d55.predict(a*factor), r16.develop),
        "balanced": (d55.predict(a), r16.develop),
        "shared": (spectra.expose(np.maximum(b, 0.).astype(float), r16.coating().shared()), r16.develop),
    }
    rows = {name: summary(series_camera.screenless(values, model), lab)
            for name, (values, model) in layers.items()}
    rows["r16"] = summary(lab, lab)
    out = dict(camera=key, kelvin=light["kelvin"], points=len(a), anchor=src.anchor,
               white_layers=actual.predict(np.ones((1, 3)))[0].tolist(), changes=rows)
    if folder:
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        # Render full-size, then reduce for viewing. Identical meter, finish and
        # grain sample. These are input ablations of one frozen stock.
        for name in ("shared", "balanced", "fixed"):
            dest = folder / f"{key}-{name}.jpg"
            if dest.exists():
                raise FileExistsError("Retain earlier light controls")
            if name == "shared":
                image = r16.render(src.rgb)
            else:
                if name == "fixed":
                    raw *= factor.astype(raw.dtype)
                image = r16.render(raw, camera=key, light=standard)
            photo.write_image(dest, photo.resize(image, 2400))
            del image
    return out


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("raw", type=Path)
    parser.add_argument("--folder", type=Path)
    args = parser.parse_args()
    print(json.dumps(audit(args.raw, args.folder), indent=2, allow_nan=False))
