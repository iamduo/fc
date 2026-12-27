"""Native camera proofs for independent E100 development experiments after R10.

The optional compact mode makes the exact same full render and retains
only the preview, full-pixel checksum and requested 16-bit inspection crops.
"""
import argparse
import hashlib
import json
from pathlib import Path
from time import monotonic

import numpy as np

from filmcomputer import photo
from research.e100 import proof, r11, r12, r13, r14, r15, r16, r17

MODELS = {"r11": r11, "r12": r12, "r13": r13, "r14": r14, "r15": r15, "r16": r16, "r17": r17}
FOLDER = Path("output/E100-Next/assets")


def crops(points, key, width, height, size=512):
    """Centered squares in native pixel coordinates shared by all proofs."""
    out = {}
    side = min(size, width, height)
    for name, positions in points.items():
        if name not in ("sky", "detail", "shadow"):
            raise ValueError("Use sky, detail and shadow locations")
        x, y = positions[key]
        if not (0 <= x <= 1 and 0 <= y <= 1):
            raise ValueError("Invalid inspection point")
        left = min(max(0, round(x*width-side/2)), width-side)
        top = min(max(0, round(y*height-side/2)), height-side)
        out[name] = [left, top, side, side]
    return out


def output_digest(pixels):
    """Checksum of native 16-bit sRGB samples without saving the whole TIFF."""
    digest = hashlib.sha256()
    for i in range(0, len(pixels), 128):
        block = pixels[i:i+128]
        if not np.isfinite(block).all():
            raise ValueError("Invalid pixels")
        digest.update(np.rint(photo.encode_srgb(block)*65535).astype("<u2").tobytes())
    return digest.hexdigest()


def render_raw(path, folder, revision, *, smooth=False, compact=False, points=None,
               meter=True, ev=0., anchor=None, shared=False):
    """Use this branch's meter or replay a camera baseline from a specified build."""
    if anchor is not None:
        if not np.isfinite(anchor) or abs(anchor) > 8:
            raise ValueError("Invalid input anchor")
        meter = False
    model = MODELS[revision]
    key, neutral, matrices = proof.metadata(path)
    name = revision + ("-rgb" if shared else "") + ("off" if smooth else "")
    base = proof.destination(folder, key, name)
    light = None if shared else model.daylight(neutral, matrices)
    options = dict(view="lightbox", gate_mm=36., seed=137, grain=float(not smooth),
                   diffusion=1., ev=ev)
    fixed = 0. if anchor is None else anchor
    source = photo.load(path, edge=0 if shared else 1024, anchor=None if meter else fixed, daylight_gate=False)
    w, h = source.info["native_width"], source.info["native_height"]
    boxes = crops(points or {}, key, w, h)
    if any(base.with_suffix(f".{name}.tif").exists() for name in boxes):
        raise FileExistsError("Preserve existing crops in another folder")
    settings = dict(**model.identity(), camera=key, source_sha256=source.digest,
                    anchor_ev=source.anchor, input_version=photo.INPUT_VERSION, method="rgb" if shared else "camera",
                    scene_light=light, meter=model.meter(), chemistry=model.chemistry(),
                    backlight=dict(source="D50"), halation=0., width=w, height=h,
                    metered=meter, crops=boxes, **options)
    raw = source.rgb if shared else proof.camera_input(path, source.anchor)
    if raw.shape != (h, w, 3):
        raise ValueError("Mismatched camera decode")
    rgb = model.render(raw, camera=None if shared else key, light=light, **options)
    del raw
    settings["native_srgb16le"] = output_digest(rgb)
    files = {}
    for name, (x, y, cw, ch) in boxes.items():
        suffix = f".{name}.tif"
        photo.write_image(base.with_suffix(suffix), rgb[y:y+ch, x:x+cw].copy())
        files[suffix] = photo.sha256(base.with_suffix(suffix))
    if compact:
        photo.write_image(base.with_suffix(".jpg"), photo.resize(rgb, 2400))
        files[".jpg"] = photo.sha256(base.with_suffix(".jpg"))
        settings["files"] = files
        base.with_suffix(".json").write_text(json.dumps(settings, indent=2, allow_nan=False)+"\n")
    else:
        settings["crop_hashes"] = files
        proof.save(base, rgb, settings)
    return base


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("revision", choices=MODELS)
    parser.add_argument("raw", type=Path)
    parser.add_argument("--folder", type=Path, default=FOLDER)
    parser.add_argument("--compact", action="store_true")
    parser.add_argument("--smooth", action="store_true")
    parser.add_argument("--shared", action="store_true", help="Use Film Computer scene-linear RGB at the same input gain")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--no-meter", action="store_true")
    group.add_argument("--anchor", type=float, help="Replay a fixed camera gain in EV")
    parser.add_argument("--points", type=Path)
    parser.add_argument("--ev", type=float, default=0.)
    args = parser.parse_args()
    start = monotonic()
    result = render_raw(args.raw, args.folder, args.revision, smooth=args.smooth, compact=args.compact, shared=args.shared,
                        meter=not args.no_meter, ev=args.ev, anchor=args.anchor,
                        points=json.loads(args.points.read_text()) if args.points else None)
    print(result.name, "finished in %.1f s" % (monotonic() - start), flush=True)
