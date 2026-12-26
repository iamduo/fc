"""Replay the newer X2D Camera Exposure curve without changing a frozen stock.

Obtain the receipt with series_replay curve-input on a v2 app checkout.
The independent process receives a source hash, a native RGB checksum and
the two camera constants. It never loads an installed film profile.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

import numpy as np
import tifffile

from filmcomputer import photo
from research.e100 import proof, r10b, r17, series, series_gallery, series_photos


def apply(rgb, coefficients):
    """Apply the gain from v2 Rec.2020 luminance, preserving channel ratios."""
    amount, pivot = map(np.float32, coefficients)
    if (np.ndim(amount) or np.ndim(pivot) or not 0. < amount < 32. or not 0. < pivot < 1.
            or rgb.ndim != 3 or rgb.shape[-1] != 3 or rgb.dtype != np.float32):
        raise ValueError("Unexpected camera transform")
    out = np.empty_like(rgb)
    gains = np.empty(rgb.shape[:2], np.float32)
    for i in range(0, len(rgb), 64):
        x = rgb[i:i+64]
        if not np.all(np.isfinite(x) & (x >= 0.)):
            raise ValueError("Invalid linear native samples")
        y = x[..., 0]*np.float32(.2627)
        y += x[..., 1]*np.float32(.678)
        y += x[..., 2]*np.float32(.0593)
        g = 1 + amount*y/(pivot+y)
        out[i:i+64] = x*g[..., None]
        gains[i:i+64] = g
    return out, gains


def render(raw, folder, method):
    camera, neutral, matrices = proof.metadata(raw)
    if camera != "x2d" or method not in ("r17-rgb", "r17", "r10b"):
        raise ValueError("Use the X2D and a supported path")
    record = series_gallery.read(folder/"input.json")
    source = photo.load(raw, expected=record["source_sha256"], anchor=0., edge=0, daylight_gate=False)
    rgb, gains = apply(source.rgb, record["coefficients"])
    del source
    if list(rgb.shape) != record["shape"] or hashlib.sha256(rgb).hexdigest() != record["rgb_sha256"]:
        raise ValueError("Native curve replay does not match Film Computer")
    base = proof.destination(folder/"camera", camera, method)
    model = r10b if method == "r10b" else r17
    if method == "r17":
        del rgb
        # Same gain field as Film Computer, applied before film projection
        # to the corresponding unconverted camera channels at each pixel.
        rgb = proof.camera_input(raw, 0.)
        if list(rgb.shape) != record["shape"]:
            raise ValueError("Unaligned camera planes")
        rgb *= gains[..., None]
        light = r17.daylight(neutral, matrices)
        frames = model.render(rgb, camera=camera, light=light)
    else:
        frames = model.render(rgb)
    settings = dict(**model.identity(), camera=camera, source_sha256=record["source_sha256"],
                    rgb_sha256=record["rgb_sha256"], anchor_ev=0., raw_profile_version=2,
                    camera_curve=True, commit=record["commit"], method=method,
                    metered=False, view="lightbox", grain=1., gate_mm=36., diffusion=1.,
                    ev=0., seed=137, halation=float(method == "r10b"),
                    native_srgb16le=series.output_digest(frames))
    proof.save(base, frames, settings)


METHODS = ("fc", "r10b", "r17-rgb", "r17")


def validated(stem, camera, key, commit, model, original, *, auto=False):
    """Validate signed-off dimensions, appearance controls and RAW identity."""
    record = series_gallery.read(stem.with_suffix(".json"))
    if (record["commit"] != commit or record["renderer_sha256"] != model
            or record["source_sha256"] != original["source_sha256"]
            or record["camera"] != camera or record["raw_profile_version"] != 2
            or record["metered"] != auto or record["camera_curve"] != (camera == "x2d" and not auto)
            or record["anchor_ev"] != (original["anchor_ev"] if auto else 0.)
            or record["height"] != original["height"] or record["width"] != original["width"]):
        raise ValueError("Unexpected profile, renderer, or source")
    if key == "fc":
        if record["controls"] != series_gallery.RELEASE:
            raise ValueError("Unexpected Film Computer settings")
    elif (record["method"] != key or record["seed"] != 137 or record["view"] != "lightbox"
          or record["gate_mm"] != 36 or record["grain"] != 1 or record["ev"] != 0.
          or record["halation"] != float(key == "r10b") or record["diffusion"] != 1):
        raise ValueError("Unexpected independent settings")
    for ext in (".tif", ".jpg"):
        if photo.sha256(stem.with_suffix(ext)) != record["files"][ext]:
            raise ValueError("Invalid v2 render")
    pixels = tifffile.memmap(stem.with_suffix(".tif"), mode="r")
    if pixels.shape != (record["height"], record["width"], 3) or pixels.dtype != np.dtype("<u2"):
        raise ValueError("Expected 16-bit RGB")
    if key != "fc" and hashlib.sha256(pixels).hexdigest() != record["native_srgb16le"]:
        raise ValueError("Pixels differ from v2 receipt")
    return record


def audit(folder, points):
    receipt = series_gallery.read(folder/"input.json")
    commit = receipt["commit"]
    if not re.fullmatch("[0-9a-f]{40}", commit):
        raise ValueError("Unknown v2 commit")
    hashes = {key: m.identity()["renderer_sha256"] for key, m in (("r17", r17), ("r17-rgb", r17), ("r10b", r10b))}
    hashes["fc"] = series_gallery.r10_gallery.models()["fc"]["renderer_sha256"]
    unchanged = {}
    for camera in series_gallery.CAMERAS:
        for phase in ("camera", "main-check"):
            name = camera+"-fc"
            stem = folder/phase/name
            control = folder.parent/phase/name
            a = series_gallery.read(control.with_suffix(".json"))
            b = validated(stem, camera, "fc", commit, hashes["fc"], a, auto=phase == "main-check")
            if b["camera_curve"]:
                if receipt["source_sha256"] != b["source_sha256"] or receipt["shape"] != [a["height"], a["width"], 3]:
                    raise ValueError("Different input for v2")
                continue
            old, new = [tifffile.memmap(p.with_suffix(".tif"), mode="r") for p in (control, stem)]
            if old.shape != new.shape or not all(np.array_equal(old[i:i+128], new[i:i+128])
                                                 for i in range(0, len(old), 128)):
                raise ValueError("Unexplained change outside the X2D curve")
            unchanged[camera+"-"+phase] = int(new.size)
    old, current = {}, {}
    for key in METHODS:
        name = "x2d-"+key
        first, second = [p/"camera"/name for p in (folder.parent, folder)]
        a = series_gallery.read(first.with_suffix(".json"))
        b = validated(second, "x2d", key, commit, hashes[key], a)
        if (a["renderer_sha256"] != hashes[key] or a["anchor_ev"] != 2. or a["metered"]
                or b["source_sha256"] != receipt["source_sha256"]
                or (key != "fc" and b["rgb_sha256"] != receipt["rgb_sha256"])):
            raise ValueError("Camera versions are incompatible")
        if photo.sha256(first.with_suffix(".tif")) != a["files"][".tif"]:
            raise ValueError("Changed camera control")
        for dest, stem in ((old, first), (current, second)):
            dest[key] = series_photos.sample(stem.with_suffix(".tif"), points, "x2d", a["width"], a["height"])

    def difference(x, y):
        return {p: series_photos.change(x[p], y[p]) for p in x}

    return dict(commit=commit, unchanged_samples=unchanged, frame_stride=series_photos.STRIDE,
                change={k: difference(old[k], current[k]) for k in METHODS},
                previous={k: difference(old["fc"], old[k]) for k in METHODS[1:]},
                updated={k: difference(current["fc"], current[k]) for k in METHODS[1:]})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("method", choices=("r17", "r17-rgb", "r10b", "audit"))
    parser.add_argument("--folder", type=Path, default=series.FOLDER.parent/"profile-v2")
    parser.add_argument("--raw", type=Path)
    parser.add_argument("--points", type=Path)
    args = parser.parse_args()
    if args.method == "audit" and args.points:
        print(json.dumps(audit(args.folder, series_gallery.read(args.points)), allow_nan=False, indent=2))
    elif args.method != "audit" and args.raw:
        render(args.raw, args.folder, args.method)
    else:
        parser.error("Use --points to audit or --raw to render")
