"""Build an offline, three-revision E100 comparison from private proofs."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
import tifffile

from filmcomputer import photo
from research import e100_compare as desk
from research.e100 import balance, film, gallery, optics, r5, r5_gallery, r6, r6_gallery, r7, render

CAMERAS = r5_gallery.CAMERAS
PRIMARY = ("r5", "r6", "r7")
LABELS = {key: f"Independent {key.upper()}" for key in PRIMARY}
STEMS = {key: f"controls/{{cam}}-{key}" for key in ("r5", "r5off", "r6", "r6off")}
STEMS.update(r7="{cam}-camera", r7off="smooth/{cam}-project")


def prepare(folder, earlier, camera, models):
    """Require the same input, exposure and viewing conditions in all six views."""
    stems = {k: folder / v.format(cam=camera) for k, v in STEMS.items()}
    for key in ("r5", "r5off", "r6", "r6off"):
        source = earlier / r6_gallery.STEMS[key].format(cam=camera)
        gallery.copy_proof(source, stems[key])

    reference = r5_gallery.metadata(stems["r7"])
    if (reference["camera"] != camera or reference["view"] != "lightbox"
            or reference["scene_light"]["source"] != "daylight_estimate"
            or reference["ev"] != 0 or reference["grain"] != 1
            or reference.get("grain_revision") != r5.REVISION or reference["seed"] != 137
            or reference["gate_mm"] != 36 or reference["diffusion"] != 1):
        raise ValueError("Expected the original full-grain R7 daylight slide at 0 EV")
    for key in PRIMARY:
        parent = reference if key == "r7" else r5_gallery.metadata(stems[key])
        gallery.check("camera", parent, reference, models[key])
        for field in ("latent_sha256", "scene_light"):
            if parent[field] != reference[field]:
                raise ValueError(f"Different {field} for {key}")
        smooth = r5_gallery.metadata(stems[key+"off"])
        expected = dict(parent, method="project", grain=0.,
                        original_sha256=photo.sha256(stems[key].with_suffix(".json")))
        for field in (*desk.MATCH, "method", "original_sha256", "source_sha256", "input_version",
                      "gray_h", "scene_light", "halation", "master_sha256", "latent_sha256", *models[key]):
            if smooth.get(field) != expected[field]:
                raise ValueError(f"Different {field} for grain-free {key}")
        if smooth["backlight"]["source"] != "D50":
            raise ValueError(f"Different lightbox for grain-free {key}")
    return stems, reference


def sheet(folder, camera, stems, *, smooth):
    """Present the unmodified, tagged proof overviews at their original dimensions."""
    filename = camera + ("-color" if smooth else "")
    caption = CAMERAS[camera] + ("   /   Grain off" if smooth else "   /   0 EV")
    photos = []
    for key in PRIMARY:
        path = stems[key+"off" if smooth else key]
        with Image.open(path.with_suffix(".jpg")) as image:
            if photos and image.size != photos[0].size:
                raise ValueError("Different proof dimensions")
            photos.append(image.copy())
    w, h = photos[0].size
    pad, gap, top = 42, 20, 188
    board = Image.new("RGB", (3*w+2*(pad+gap), h+top+pad), "#151618")
    draw = ImageDraw.Draw(board)
    for i, (key, image) in enumerate(zip(PRIMARY, photos, strict=True)):
        x = pad+i*(w+gap)
        draw.text((x, top//2), LABELS[key], "#f5f4ee", font=desk.lettering(103, 2), anchor="lm")
        board.paste(image, (x, top))
    draw.text((board.width-pad, top//2), caption, "#bbbcbf",
              font=desk.lettering(67, 5), anchor="rm")
    icc = photos[0].info.get("icc_profile")
    board.save(folder/f"{filename}-side-by-side.jpg", quality=97, subsampling=0, icc_profile=icc)
    board.thumbnail((2040, 1100), Image.Resampling.LANCZOS)
    board.save(folder/f"{filename}-preview.jpg", quality=95, subsampling=0, icc_profile=icc)


def crops(folder, points, *, name, label):
    """Unscaled 1:1 TIFF samples, rounded like the full-size tile viewer."""
    w, h = 452, 292
    pad, gap, header, caption = 18, 10, 46, 42
    board = Image.new("RGB", (3*w+2*(pad+gap), header+2*(caption+h)+pad), "#151618")
    draw = ImageDraw.Draw(board)
    for col, key in enumerate(PRIMARY):
        draw.text((pad+col*(w+gap), 29), LABELS[key], "#f8f6ef", font=desk.lettering(24, 2), anchor="lm")
    for row, (cam, title) in enumerate(CAMERAS.items()):
        top = header + row*(caption+h)
        draw.text((pad, top+caption//2), f"{title}    /    {label} at native resolution",
                  "#bbbcbf", font=desk.lettering(19, 5), anchor="lm")
        for col, key in enumerate(PRIMARY):
            path = folder/STEMS[key].format(cam=cam)
            data = tifffile.memmap(path.with_suffix(".tif"), mode="r")
            sample = data[r5_gallery.rect((data.shape[1], data.shape[0]), points[cam], w, h)].astype(np.uint32)
            tile = Image.fromarray(((sample+128)//257).astype(np.uint8))
            board.paste(tile, (pad+col*(w+gap), top+caption))
    with Image.open(path.with_suffix(".jpg")) as proof_image:
        board.save(folder/f"{name}.png", icc_profile=proof_image.info.get("icc_profile"))


def instrument():
    """Compare dye quantities only where they share the same Kodak basis.

    Simulate a D55 gray card in the absence of camera estimation and grain.
    R5 uses another basis, so only its projected appearance is comparable.
    """
    ev = np.arange(-60, 61) / 20.
    exposures = film.GRAY_H * np.exp2(ev[:, None]) * np.ones(3)
    slide = r6.slide()
    old = slide.develop(exposures)
    new = r7.develop(exposures)
    for values in (old, new):
        if values.shape != exposures.shape or not np.isfinite(values).all() or np.any(values < 0.):
            raise ValueError("Expected valid amounts for the three Kodak dyes")

    def colors(model, amounts):
        light = model.transmittance(amounts) @ model.observer("lightbox")
        rgb = np.rint(255 * photo.encode_srgb(render.screen(light))).astype(np.uint8)
        return ["#" + bytes(row).hex() for row in rgb]

    palette = list(zip(colors(optics.slide(), balance.develop(exposures)), colors(slide, old),
                       colors(slide, new), strict=True))
    return dict(mid=int(np.searchsorted(ev, 0.)), limit=int(np.ceil(max(old.max(), new.max()))),
                samples=[[float(x), a.tolist(), b.tolist(), swatches] for x, a, b, swatches
                         in zip(ev, old, new, palette, strict=True)])


def build(folder, earlier, points):
    models = {"r5": r5.identity(), "r6": r6.identity(), "r7": r7.identity()}
    records = {}
    for cam, title in CAMERAS.items():
        stems, original = prepare(folder, earlier, cam, models)
        size = original["width"], original["height"]
        marks = {}
        for name in ("sky", "detail", "shadow"):
            x, y = points[name][cam]
            marks[name] = [float(x), float(y)]
            r5_gallery.rect(size, marks[name], 452, 292)
        for key, path in stems.items():
            print(cam, key, flush=True)
            gallery.native_tiles(path, folder/"tiles"/cam/key, size)
        for smooth in (False, True):
            sheet(folder, cam, stems, smooth=smooth)
        records[cam] = dict(name=title, width=size[0], height=size[1], points=marks,
                            kelvin=original["scene_light"]["kelvin"],
                            stems={k: v.relative_to(folder).as_posix() for k, v in stems.items()})
    for name, filename, label in (("sky", "grain", "Sky"), ("detail", "detail", "Detail"),
                                  ("shadow", "shadow", "Shadows")):
        crops(folder, points[name], name=filename+"-inspection", label=label)
    source = Path(__file__).with_suffix(".html").read_text()
    data = json.dumps(records, allow_nan=False, ensure_ascii=True, separators=(",", ":"))
    page = source.replace("/*CAMERAS*/{}", data).replace("/*TILE*/768", str(gallery.TILE))
    chart = json.dumps(instrument(), allow_nan=False, separators=(",", ":"))
    (folder/"index.html").write_text(page.replace("/*CHART*/{}", chart))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=r7.FOLDER)
    parser.add_argument("--earlier", type=Path, default=r6.FOLDER)
    parser.add_argument("--points", type=Path, required=True, help="Private normalized inspection coordinates")
    args = parser.parse_args()
    build(args.folder, args.earlier, json.loads(args.points.read_text()))
