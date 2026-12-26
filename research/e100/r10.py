"""Render either independent R10 experiment from a native X2D or original Q RAW."""
import argparse
import hashlib
import json
from pathlib import Path
from time import monotonic

import numpy as np

from filmcomputer import photo, spectra
from research.e100 import proof, r10a, r10b, spectral as spec

FOLDER = Path("output/E100-R10/assets")
MODELS = {"a": r10a, "b": r10b}


def identify(variant):
    """Record inputs actually needed, without loading any installed stock or K3."""
    root = Path(__file__).resolve().parents[2]
    code = ["research/e100/" + s for s in ("film", "optics", "r6", "r7", "r10")]
    model = MODELS[variant]
    digest = hashlib.sha256(model.REVISION.encode())
    if variant == "a":
        from research.e100 import balance, emulsion, render
        parent = render.identity()
        digest.update(bytes.fromhex(parent["renderer_sha256"]))
        profiles = parent["profiles"].copy()
        profiles[emulsion.TREND.name] = hashlib.sha256(emulsion.verified()).hexdigest()
        profiles["illuminant-a-y"] = hashlib.sha256(balance.visual().astype("<f8").tobytes()).hexdigest()
        code += ["research/e100/" + s for s in ("skylight", "r3", "balance", "emulsion",
                                                "reversal", "r8", "r10_grain", "r10a")]
    else:
        inputs = (spec.charts.PATH.name, "e100_status_a.csv", "status_a.json")
        profiles = {k: hashlib.sha256(spec.checked(k)).hexdigest() for k in inputs}
        code += ["research/camera_raw", "research/e100/proof", "research/e100/spectral",
                 "research/e100/r10b"]
        code += ["filmcomputer/" + s for s in ("photo", "spectra", "material", "optics", "detail",
                                               "grain_v2", "grain_sampling", "slide_view", "types",
                                               "darkroom")]
        for data in (*spectra._cie(), spec.observer_xyz(), spec.lamp("D55"), spec.lamp("D50")):
            digest.update(np.asarray(data, "<f8").tobytes())
    digest.update(json.dumps(profiles, sort_keys=True).encode())
    for name in code:
        digest.update(hashlib.sha256((root / (name + ".py")).read_bytes()).digest())
    return dict(revision=model.REVISION, renderer_sha256=digest.hexdigest(), profiles=profiles)


def develop_raw(path, folder, variant, *, smooth=False):
    model = MODELS[variant]
    key, neutral, matrices = proof.metadata(path)
    base = proof.destination(folder, key, "r10" + variant + ("off" if smooth else ""))
    settings = model.identity()
    direct = variant == "a"
    source = photo.load(path, edge=1024 if direct else 0, daylight_gate=False)
    options = dict(view="lightbox", gate_mm=36., seed=137, grain=float(not smooth),
                   diffusion=1., ev=0.)
    if direct:
        light = r10a.daylight(neutral, matrices)
        settings.update(method="camera", scene_light=dict(source="daylight_xy", **light),
                        meter=r10a.meter(), chemistry=r10a.r8.chemistry(), halation=0.)
        rgb = proof.camera_input(path, source.anchor)
        args = dict(camera=key, light=light)
    else:
        settings.update(method="shared", scene_light=dict(source="D55"),
                        offsets_log_h=r10b.process().offsets.tolist(), halation=1.)
        rgb = source.rgb
        args = {}
    if rgb.shape[:2] != (source.info["native_height"], source.info["native_width"]):
        raise ValueError("Mismatched RAW dimensions")
    settings.update(source_sha256=source.digest, input_version=photo.INPUT_VERSION,
                    anchor_ev=source.anchor, camera=key, backlight=dict(source="D50"), **options)
    result = model.render(rgb, **options, **args)
    proof.save(base, result, settings)
    return base


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=MODELS)
    parser.add_argument("raw", type=Path)
    parser.add_argument("--folder", type=Path, default=FOLDER)
    parser.add_argument("--smooth", action="store_true", help="Turn off grain only")
    args = parser.parse_args()
    start = monotonic()
    output = develop_raw(args.raw, args.folder, args.variant, smooth=args.smooth)
    print(output.name, "finished in %.1f s" % (monotonic() - start), flush=True)
