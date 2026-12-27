"""Assemble a local proof desk from six matched E100 exports. All photos stay local."""
import argparse
import json
from pathlib import Path
import shutil

import numpy as np
from PIL import Image, ImageDraw, ImageFont
import tifffile

METHODS = ("current", "shared", "camera")
MATCH = ("camera", "anchor_ev", "width", "height", "ev", "gate_mm", "view", "seed", "grain", "diffusion")
CAMERAS = {"x2d": "Hasselblad X2D", "q1": "Leica Q1"}


def inputs(folder, camera):
    paths = [folder / f"{camera}-{method}" for method in METHODS]
    meta = [json.loads(p.with_suffix(".json").read_text()) for p in paths]
    for method, row in zip(METHODS, meta, strict=True):
        if row["camera"] != camera or row["method"] != method or any(row[k] != meta[0][k] for k in MATCH):
            raise ValueError(f"Unmatched {method} proof for {camera}")
    if meta[1]["renderer_sha256"] != meta[2]["renderer_sha256"]:
        raise ValueError("Use one experimental revision for both inputs")
    return paths, (meta[0]["height"], meta[0]["width"])


def detail(base, shape, center):
    """Preserve the native sampling and round the sRGB TIFF to 8-bit for the browser."""
    h, w = shape
    x, y = center
    if not (0 <= x <= 1 and 0 <= y <= 1 and w >= 1200 and h >= 900):
        raise ValueError("Expected a normalized crop center and at least 1200 × 900 pixels")
    left = min(w - 1200, max(0, round(w * x) - 600))
    top = min(h - 900, max(0, round(h * y) - 450))
    rgb = tifffile.memmap(base.with_suffix(".tif"), mode="r")
    if rgb.shape != (h, w, 3) or rgb.dtype != np.uint16:
        raise ValueError("Expected matching 16-bit RGB TIFF")
    patch = rgb[top:top+900, left:left+1200].astype(np.uint32)
    Image.fromarray(((patch + 128) // 257).astype(np.uint8)).save(str(base) + "-detail.png")


def lettering(size, face):
    try:
        return ImageFont.truetype("/System/Library/Fonts/Avenir Next.ttc", size, index=face)
    except OSError:
        return ImageFont.load_default(size=size)


def sheet(paths, camera, folder):
    # Lay out the two exported full frames at their original proof dimensions.
    with Image.open(paths[0].with_suffix(".jpg")) as a, Image.open(paths[2].with_suffix(".jpg")) as b:
        if a.size != b.size:
            raise ValueError("Different proof dimensions")
        w, h = a.size
        pad, gap, top = 30, 18, 156
        page = Image.new("RGB", (2*w + 2*pad + gap, h + top + pad), "#17181a")
        draw = ImageDraw.Draw(page)
        for i, (image, label) in enumerate(((a, "Current E100"), (b, "Independent E100"))):
            offset = pad + i * (w + gap)
            page.paste(image, (offset, top))
            draw.text((offset, top // 2), label, "#f1f1ed", font=lettering(82, 2), anchor="lm")
        draw.text((page.width - pad, top // 2), CAMERAS[camera], "#b1b2b4",
                  font=lettering(62, 5), anchor="rm")
        page.save(folder / f"{camera}-side-by-side.jpg", quality=96, subsampling=0,
                  icc_profile=a.info.get("icc_profile"))


def build(folder, centers):
    for camera in CAMERAS:
        paths, shape = inputs(folder, camera)
        for base in paths:
            detail(base, shape, centers[camera])
        sheet(paths, camera, folder)
    shutil.copyfile(Path(__file__).with_suffix(".html"), folder / "index.html")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=Path("output/E100-comparison"))
    for name in CAMERAS:
        parser.add_argument("--" + name, type=float, nargs=2, metavar=("X", "Y"), default=(.5, .5),
                            help="Detail center as fractions from the left and top")
    args = parser.parse_args()
    build(args.folder, {name: getattr(args, name) for name in CAMERAS})
