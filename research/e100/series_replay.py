"""Produce the separate controls for series_gallery. Never called by a candidate.

Run 'live' and 'curve-input' as files with the newer release checkout on PYTHONPATH. Run the
other commands as a module here. Only 'live', 'adapter' and 'extra-fc' load the installed
v3 stock. Historical R8/R10 proofs in the main row use r10_gallery as before.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re

import numpy as np
import tifffile

from filmcomputer import photo


def release(source, **options):
    from filmcomputer.darkroom import Darkroom, Settings

    controls = dict(material="reversal", slide_stock="ektachrome100", assist=False, slide_view="lightbox")
    recipe = Darkroom(source).resolve(Settings(**controls, **options))
    if recipe.settings.revision(recipe.model) != "ektachrome100-v3-lightbox":
        raise ValueError("Expected released v3")
    return controls, recipe.model, recipe.render(source)


def live(path, camera, folder, previous, commit, metered):
    from filmcomputer import camera_exposure

    if not re.fullmatch("[0-9a-f]{40}", commit or ""):
        raise ValueError("Supply the exact release commit")
    name = camera+"-fc"
    base = folder / ("main-check" if metered else "camera") / name
    old = previous / "assets" / name
    expected = json.loads(old.with_suffix(".json").read_text())
    base.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if any(base.with_suffix(e).exists() for e in (".tif", ".jpg", ".json")):
        raise FileExistsError("Preserve the prior release controls")
    source = photo.load(path, expected=expected["source_sha256"], edge=0,
                        daylight_gate=False, auto_exposure=metered, bayer_chroma_clean_enabled=False)
    anchor = expected["anchor_ev"] if metered else camera_exposure.baseline(path)
    if source.anchor != anchor:
        raise ValueError("Input gain differs from the expected control")
    controls, model, result = release(source, auto_exposure=metered)
    h, w, channels = result.shape
    if ((h, w, channels) != (expected["height"], expected["width"], 3)
            or model != expected["renderer_sha256"]):
        raise ValueError("Different release or dimensions")
    photo.write_image(base.with_suffix(".tif"), result)
    photo.write_image(base.with_suffix(".jpg"), photo.resize(result, 2400))
    data = dict(camera=camera, metered=metered, anchor_ev=anchor, controls=controls, commit=commit,
                height=h, width=w, source_sha256=source.digest, renderer_sha256=model,
                files={e: photo.sha256(base.with_suffix(e)) for e in (".tif", ".jpg")})
    if "raw_profile_version" in source.info:
        data.update(raw_profile_version=source.info["raw_profile_version"],
                    camera_curve=source.info.get("camera_curve", False))
    if metered:
        a, b = [tifffile.memmap(p.with_suffix(".tif"), mode="r") for p in (base, old)]
        if a.shape != b.shape or not all(np.array_equal(a[i:i+128], b[i:i+128]) for i in range(0, h, 128)):
            raise ValueError("Changed pixels on newer app")
        data["metermatch_tiff_pixels"] = True
    base.with_suffix(".json").write_text(json.dumps(data, allow_nan=False, indent=2)+"\n")


def curve_input(raw, folder, commit):
    """Record a clean v2 X2D decode, without loading a stock."""
    from filmcomputer import camera_profile

    if not re.fullmatch("[0-9a-f]{40}", commit or ""):
        raise ValueError("Supply the exact release commit")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    dest = folder/"input.json"
    if dest.exists():
        raise FileExistsError("Preserve the prior input check")
    frame = photo.load(raw, edge=0, daylight_gate=False, auto_exposure=False, raw_profile_version=2,
                       bayer_chroma_clean_enabled=False)
    if (not frame.info.get("camera_curve") or frame.anchor != 0. or frame.rgb.dtype != np.float32
            or frame.info["raw_profile_version"] != 2):
        raise ValueError("Expected the version 2 X2D curve")
    data = dict(commit=commit, coefficients=camera_profile.CURVE, source_sha256=frame.digest,
                shape=frame.rgb.shape, rgb_sha256=hashlib.sha256(frame.rgb).hexdigest())
    dest.write_text(json.dumps(data, allow_nan=False, indent=2)+"\n")


def check_adapter(raw, folder, previous):
    """Install the v3 profile in the R10B adapter and compare the full control.

    This is an isolated positive control. The normal R10B path never reads v3.
    """
    from filmcomputer import material, slide_view
    from filmcomputer.darkroom import Finish
    from research.e100 import proof, r10b, r10_gallery, series, series_gallery

    camera = proof.metadata(raw)[0]
    expected = r10_gallery.models()["fc"]
    process = material._process("reversal")
    adapted = r10b.positive(process.film)
    table = material._table("reversal", 0)
    if (slide_view.fingerprint("reversal") != expected["renderer_sha256"] or
            not np.array_equal(adapted.offsets, process.offsets) or adapted.strength != process.strength):
        raise ValueError("Unexpected released stock or gray solve")
    counts = {}
    for mode in ("assets", "plain", "camera"):
        stem = series_gallery.locate(folder, previous, mode, camera, "fc")
        source, anchor, width, height = series_gallery.verify(stem, camera, mode, "fc", expected)
        input_frame = photo.load(raw, edge=0, expected=source, anchor=anchor, daylight_gate=False,
                                 bayer_chroma_clean_enabled=False)
        finish = Finish(grain=float(mode != "plain"))
        pixels = r10b._render(input_frame.rgb, adapted, table, finish, "lightbox", 0., (0, 0), (height, width))
        master = tifffile.memmap(stem.with_suffix(".tif"), mode="r")
        if (master.shape != pixels.shape or master.dtype != np.dtype("<u2") or
                series.output_digest(pixels) != hashlib.sha256(master).hexdigest()):
            raise ValueError("Different native output in "+camera+" "+mode)
        counts[mode] = int(master.size)
        del pixels, master, input_frame
    return {"camera": camera, "channel_samples": counts, "renderer": expected["renderer_sha256"]}


def verify_release(newer, original, commit):
    """Recheck both native grids and keep only anonymous comparison counts."""
    if not re.fullmatch("[0-9a-f]{40}", commit or ""):
        raise ValueError("Supply the exact release commit")
    counts = {}
    for camera in ("x2d", "q1"):
        for group in ("main-check", "camera"):
            roots = [base/group/(camera+"-fc") for base in (original, newer)]
            a, b = [json.loads(p.with_suffix(".json").read_text()) for p in roots]
            fields = ("anchor_ev", "source_sha256", "renderer_sha256", "metered", "width", "height", "controls")
            if (a["metered"] != (group == "main-check") or b["commit"] != commit or
                    a["camera"] != camera or b["camera"] != camera or any(a[k] != b[k] for k in fields)):
                raise ValueError("Mismatched controls or source")
            files = [p.with_suffix(".tif") for p in roots]
            for file, record in zip(files, (a, b), strict=True):
                if photo.sha256(file) != record["files"][".tif"]:
                    raise ValueError("Changed release file")
            first, second = [tifffile.memmap(f, mode="r") for f in files]
            if (first.shape != (a["height"], a["width"], 3) or first.shape != second.shape or
                    first.dtype != np.uint16 or second.dtype != np.uint16 or
                    not all(np.array_equal(first[i:i+128], second[i:i+128]) for i in range(0, len(first), 128))):
                raise ValueError("Changed release pixels")
            counts[camera+"-"+group] = int(first.size)
    return {"commit": commit, "channel_samples": counts}


def historical(path, folder, previous, mode, key):
    from research.e100 import camera, proof, r5, r8, r10a, r10b, series

    cam, neutral, matrices = proof.metadata(path)
    fixed = mode == "camera"
    control = json.loads((folder/"camera"/f"{cam}-fc.json").read_text()) if fixed else None
    anchor = control["anchor_ev"] if fixed else None
    if key in series.MODELS:
        series.render_raw(path, folder/mode, key, smooth=mode == "plain", compact=mode == "extra",
                          anchor=anchor)
        return
    if key != "r5" and mode != "extra" and not (fixed and key != "fc"):
        raise ValueError("Prepare historical metered rows using r10 and r10_gallery")
    direct = key in ("r5", "r8", "r10a")
    dest = folder/mode if fixed or key == "r5" else previous/"extra"
    base = proof.destination(dest, cam, key+("off" if mode == "plain" else ""))
    source = photo.load(path, anchor=anchor, edge=1024 if direct else 0, daylight_gate=False,
                        bayer_chroma_clean_enabled=False)
    if fixed and source.digest != control["source_sha256"]:
        raise ValueError("Different release control RAW")
    if key == "fc":
        _, renderer, pixels = release(source)
    else:
        m = {"r5": r5, "r8": r8, "r10a": r10a, "r10b": r10b}[key]
        renderer = m.identity()["renderer_sha256"]
        if direct:
            if key == "r10a":
                options = dict(light=r10a.daylight(neutral, matrices))
            else:
                options = dict(kelvin=camera.daylight(neutral, matrices)[0])
            pixels = m.render(proof.camera_input(path, source.anchor), camera=cam,
                              grain=float(mode != "plain"), **options)
        else:
            pixels = m.render(source.rgb)
    if mode != "extra":
        proof.save(base, pixels, dict(**m.identity(), camera=cam, source_sha256=source.digest,
                   anchor_ev=source.anchor, metered=not fixed, view="lightbox", gate_mm=36.,
                   grain=float(mode != "plain"), seed=137, halation=float(key == "r10b"), diffusion=1.,
                   backlight=dict(source="D50"), ev=0., input_version=photo.INPUT_VERSION))
    else:
        photo.write_image(base.with_suffix(".jpg"), photo.resize(pixels, 2400))
        data = dict(sha256=source.digest, anchor=source.anchor, dimensions=pixels.shape, key=key,
                    renderer=renderer, preview_sha256=photo.sha256(base.with_suffix(".jpg")))
        base.with_suffix(".json").write_text(json.dumps(data, allow_nan=False, indent=2)+"\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("assets", "plain", "camera", "extra", "extra-fc", "live", "check", "adapter", "curve-input"))
    parser.add_argument("raw", type=Path, help="RAW photograph, or the second release folder for check")
    parser.add_argument("--folder", type=Path, default=Path("output/E100-Next"))
    parser.add_argument("--previous", type=Path, default=Path("output/E100-R10"))
    parser.add_argument("--r5-only", action="store_true", help="Build only the optional R5 control")
    parser.add_argument("--commit")
    parser.add_argument("--camera", choices=("x2d", "q1"))
    args = parser.parse_args()
    if args.mode == "curve-input":
        curve_input(args.raw, args.folder, args.commit)
    elif args.mode == "adapter":
        print(json.dumps(check_adapter(args.raw, args.folder, args.previous), indent=2))
    elif args.mode == "check":
        print(json.dumps(verify_release(args.raw, args.folder, args.commit), indent=2))
    elif args.mode == "live":
        if not args.camera or not args.commit:
            parser.error("Supply --camera and --commit for release controls")
        for active in (False, True):
            live(args.raw, args.camera, args.folder, args.previous, args.commit, active)
    else:
        from research.e100 import series

        if args.r5_only and args.mode != "extra-fc":
            historical(args.raw, args.folder, args.previous, args.mode, "r5")
        elif args.mode == "extra-fc":
            historical(args.raw, args.folder, args.previous, "extra", "fc")
        else:
            old = ("r8", "r10a", "r10b") if args.mode in ("camera", "extra") else ()
            for name in (*old, *series.MODELS):
                historical(args.raw, args.folder, args.previous, args.mode, name)
                print("Rendered", args.mode, name, flush=True)
