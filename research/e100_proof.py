"""Develop a local X2D or Q1 RAW into a full-resolution E100 comparison proof."""
import argparse
import json
from pathlib import Path
from time import monotonic

import numpy as np
import rawpy
import tifffile

from filmcomputer import photo
from research.camera_raw import _metadata


def camera_id(path):
    with tifffile.TiffFile(path) as f:
        tags = f.pages[0].tags
        codes = (271, 272, 50721, 50722, 50728, 50778, 50779)
        return _metadata({k: tags[k].value for k in codes if k in tags})[0]


def camera_input(path, anchor):
    # Match the shipping demosaic, camera WB, highlight handling, orientation and
    # meter. Keep the three camera channels instead of converting to Rec.2020.
    with rawpy.imread(str(path)) as raw:
        a = raw.postprocess(use_camera_wb=True, use_auto_wb=False, no_auto_bright=True,
                            adjust_maximum_thr=0, gamma=(1, 1), output_bps=16,
                            output_color=rawpy.ColorSpace.raw, bright=1.,
                            highlight_mode=rawpy.HighlightMode.Blend)
    return a.astype("f") * np.float32(2.**anchor / 65535.)


def develop(path, method, folder):
    start = monotonic()
    camera = camera_id(path)
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    base = folder / f"{camera}-{method}"
    if any(base.with_suffix(ext).exists() for ext in (".tif", ".jpg", ".json")):
        raise FileExistsError("Preserve earlier proofs. Choose an empty output folder.")
    source = photo.load(path, edge=1024 if method == "camera" else 0, daylight_gate=False)
    settings = dict(anchor_ev=source.anchor, camera=camera, method=method, ev=0,
                    view="lightbox", gate_mm=36, seed=137, grain=1., diffusion=1.)
    if method == "current":
        from filmcomputer.darkroom import Darkroom, Settings
        cfg = Settings(material="reversal", slide_stock="ektachrome100", assist=False,
                       slide_view="lightbox")
        recipe = Darkroom(source).resolve(cfg)
        result = recipe.render(source)
        settings.update(renderer_sha256=recipe.model, revision=cfg.revision(recipe.model), halation=1.)
    else:
        from research.e100_independent import identity, render
        direct = method == "camera"
        rgb = camera_input(path, source.anchor) if direct else source.rgb
        if rgb.shape[:2] != (source.info["native_height"], source.info["native_width"]):
            raise ValueError("Mismatched native RAW dimensions")
        result = render(rgb, camera=camera if direct else None)
        settings.update(identity())
    photo.write_image(base.with_suffix(".tif"), result)
    photo.write_image(base.with_suffix(".jpg"), photo.resize(result, 2400))
    settings["height"], settings["width"] = result.shape[:2]
    base.with_suffix(".json").write_text(json.dumps(settings, indent=2) + "\n")
    print(camera, method, result.shape, round(source.anchor, 4), "EV", round(monotonic()-start, 2), "s")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("method", choices=["current", "shared", "camera"])
    parser.add_argument("raw", type=Path)
    parser.add_argument("--folder", type=Path, default=Path("output/E100-comparison"))
    args = parser.parse_args()
    develop(args.raw, args.method, args.folder)
