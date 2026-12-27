"""Local R5 comparison. Keep the full scans, metadata and proof tiles private."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
import tifffile

from filmcomputer import photo
from research import e100_compare as desk
from research.e100 import gallery, proof, r3, r4, r5

CAMERAS = {"x2d": "Hasselblad X2D", "q1": "Leica Q1"}
PRIMARY = ("current", "r4", "r5")
LABELS = ("Current E100", "Independent R4", "Independent R5")
STEMS = {
    "current": "controls/{cam}-current", "r4": "controls/{cam}-r4",
    "r5": "{cam}-camera", "r4off": "smooth-r4/{cam}-project",
    "r5off": "smooth/{cam}-project", "d55": "{cam}-d55", "scan": "scan/{cam}-project",
    "r4gray": "controls/{cam}-r4gray", "r5gray": "matched/{cam}-bracket",
}


def metadata(base):
    data = json.loads(base.with_suffix(".json").read_text())
    for ext in (".jpg", ".tif"):
        if (data["method"] != "current"
                and data["files"][ext] != photo.sha256(base.with_suffix(ext))):
            raise ValueError(f"Changed proof {base.name}{ext}")
    return data


def primary(folder, earlier, camera):
    """Matched input, meter, viewing conditions and bit-identical camera exposures."""
    stems = {k: folder / v.format(cam=camera) for k, v in STEMS.items()}
    gallery.copy_proof(earlier / f"{camera}-camera", stems["r4"])
    original = metadata(stems["r5"])
    control = metadata(stems["r4"])
    for record, model in ((original, r5), (control, r4)):
        gallery.check("camera", record, original, model.identity())
    if (original["camera"] != camera or original["view"] != "lightbox"
            or original["ev"] != 0 or original["grain"] != 1
            or original["latent_sha256"] != control["latent_sha256"]
            or original["scene_light"] != control["scene_light"]):
        raise ValueError("Mismatched R4 and R5 exposures")
    current = stems["current"]
    gallery.check("current", metadata(current), original, r5.identity())
    signature = json.loads(current.with_suffix(".source.json").read_text())
    if signature["source_sha256"] != original["source_sha256"] or any(
            signature["files"][ext] != photo.sha256(current.with_suffix(ext))
            for ext in (".tif", ".jpg", ".json")):
        raise ValueError("Changed current control or mismatched RAW")
    return stems, original


def smooth(folder, earlier, camera):
    """Project the existing R4 master with its original Lightbox, grain disabled."""
    parent = earlier / f"{camera}-camera"
    data = metadata(parent)
    gallery.check("camera", data, data, r4.identity())
    path = parent.with_suffix(".npy")
    if data["master_sha256"] != photo.sha256(path):
        raise ValueError("Changed R4 master")
    target = proof.destination(folder/"smooth-r4", camera, "project")
    slide = np.load(path, mmap_mode="r", allow_pickle=False)
    result = r3.replay(slide, view="lightbox", grain=0., seed=data["seed"], gate_mm=data["gate_mm"])
    data.update(method="project", grain=0., original_sha256=photo.sha256(parent.with_suffix(".json")))
    proof.save(target, result, data)


def sheet(folder, camera, stems, *, matched=False):
    """Use the saved, color-tagged proof overviews with no individual edits."""
    keys = ("current", "r4gray", "r5gray") if matched else PRIMARY
    labels = ("Current E100", "R4   +0.370 EV", "R5   +0.374 EV") if matched else LABELS
    filename = camera + ("-matched" if matched else "")
    photos = []
    for key in keys:
        with Image.open(stems[key].with_suffix(".jpg")) as image:
            if photos and image.size != photos[0].size:
                raise ValueError("Different proof dimensions")
            photos.append(image.copy())
    w, h = photos[0].size
    pad, gap, top = 42, 20, 188
    board = Image.new("RGB", (3*w+2*(pad+gap), h+top+pad), "#151618")
    draw = ImageDraw.Draw(board)
    for i, (label, image) in enumerate(zip(labels, photos, strict=True)):
        x = pad+i*(w+gap)
        draw.text((x, top//2), label, "#f5f4ee", font=desk.lettering(96, 2), anchor="lm")
        board.paste(image, (x, top))
    draw.text((board.width-pad, top//2), CAMERAS[camera], "#bbbcbf",
              font=desk.lettering(67, 5), anchor="rm")
    icc = photos[0].info.get("icc_profile")
    board.save(folder/f"{filename}-side-by-side.jpg", quality=97, subsampling=0, icc_profile=icc)
    board.thumbnail((2040, 1100), Image.Resampling.LANCZOS)
    board.save(folder/f"{filename}-preview.jpg", quality=95, subsampling=0, icc_profile=icc)


def rect(size, point, w, h):
    width, height = size
    if min(width-w, height-h) < 0 or len(point) != 2 or not all(0 <= t <= 1 for t in point):
        raise ValueError("Invalid native inspection patch")
    x = min(width-w, max(0, int(width*point[0]-w/2)))
    y = min(height-h, max(0, int(height*point[1]-h/2)))
    return np.s_[y:y+h, x:x+w, :]


def crops(folder, points, *, name="grain-inspection", label="Sky"):
    """Unscaled 1:1 TIFF samples, rounded like the full-size tile viewer."""
    w, h = 452, 292
    pad, gap, header, caption = 18, 10, 46, 42
    board = Image.new("RGB", (3*w+2*(pad+gap), header+2*(caption+h)+pad), "#151618")
    draw = ImageDraw.Draw(board)
    for col, title in enumerate(LABELS):
        draw.text((pad+col*(w+gap), 29), title, "#f8f6ef", font=desk.lettering(24, 2), anchor="lm")
    for row, (cam, title) in enumerate(CAMERAS.items()):
        top = header + row*(caption+h)
        draw.text((pad, top+caption//2), f"{title}    /    {label} at native resolution",
                  "#bbbcbf", font=desk.lettering(19, 5), anchor="lm")
        for col, key in enumerate(PRIMARY):
            path = folder/STEMS[key].format(cam=cam)
            data = tifffile.memmap(path.with_suffix(".tif"), mode="r")
            sample = data[rect((data.shape[1], data.shape[0]), points[cam], w, h)].astype(np.uint32)
            tile = Image.fromarray(((sample+128)//257).astype(np.uint8))
            board.paste(tile, (pad+col*(w+gap), top+caption))
    with Image.open(path.with_suffix(".jpg")) as proof_image:
        board.save(folder/f"{name}.png", icc_profile=proof_image.info.get("icc_profile"))


def check_variants(stems, original, folder, camera):
    """The grain, illumination and reference-white controls change one thing each."""
    earlier = metadata(stems["r4"])
    for key in ("r4off", "r5off", "r4gray", "r5gray", "scan", "d55"):
        source = stems["r4" if key.startswith("r4") else "r5"]
        parent = earlier if key.startswith("r4") else original
        record = metadata(stems[key])
        if key in ("d55", "scan"):
            gallery.check(key, record, original, r5.identity())
        else:
            off = key.endswith("off")
            expected = dict(parent, method="project" if off else "bracket",
                            grain=0. if off else 1., original_sha256=photo.sha256(source.with_suffix(".json")),
                            ev=0. if off else (gallery.GRAY_EV if key == "r4gray" else .37389))
            for field in (*desk.MATCH, "method", "source_sha256", "revision", "renderer_sha256",
                          "original_sha256", "scene_light", "profiles", "master_sha256", "latent_sha256"):
                if record.get(field) != expected[field]:
                    raise ValueError(f"Different {key} field {field}")
            if record["backlight"]["source"] != "D50":
                raise ValueError("Different lightbox")
    for suffix in (".fcslide", "-reader.fcslide"):
        path = stems["r5"].with_name(stems["r5"].name+suffix)
        report = json.loads(stems["r5"].with_suffix(".exchange.json").read_text())
        if photo.sha256(path) != report[path.name]:
            raise ValueError("Changed R5 slide")
    projected = folder/"replay"/f"{camera}-bracket"
    replay = metadata(projected)
    if (replay["ev"] != 0 or replay["original_sha256"] != photo.sha256(stems["r5"].with_suffix(".json"))
            or replay["renderer_sha256"] != original["renderer_sha256"]):
        raise ValueError("Expected 0 EV replay")
    a, b = [tifffile.memmap(path.with_suffix(".tif"), mode="r") for path in (projected, stems["r5"])]
    if a.shape != b.shape or any(not np.array_equal(a[y:y+128], b[y:y+128]) for y in range(0, len(a), 128)):
        raise ValueError("Replayed pixels differ")


def build(folder, earlier, points):
    records = {}
    for cam, title in CAMERAS.items():
        stems, original = primary(folder, earlier, cam)
        gallery.copy_proof(earlier/"matched"/f"{cam}-bracket", stems["r4gray"])
        check_variants(stems, original, folder, cam)
        size = original["width"], original["height"]
        for key, path in stems.items():
            print(cam, key, flush=True)
            gallery.native_tiles(path, folder/"tiles"/cam/key, size)
        for matched in (False, True):
            sheet(folder, cam, stems, matched=matched)
        marks = {}
        for name in ("sky", "detail", "shadow"):
            x, y = points[name][cam]
            marks[name] = [float(x), float(y)]
        records[cam] = dict(name=title, width=size[0], height=size[1], points=marks,
                            kelvin=original["scene_light"]["kelvin"],
                            stems={k: v.relative_to(folder).as_posix() for k, v in stems.items()})
    for name, filename, label in (("sky", "grain", "Sky"), ("detail", "detail", "Detail"),
                                  ("shadow", "shadow", "Shadows")):
        crops(folder, points[name], name=filename+"-inspection", label=label)
    source = Path(__file__).with_suffix(".html").read_text()
    data = json.dumps(records, allow_nan=False, ensure_ascii=True, separators=(",", ":"))
    page = source.replace("/*CAMERAS*/{}", data).replace("/*TILE*/768", str(gallery.TILE))
    (folder/"index.html").write_text(page)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=r5.FOLDER)
    parser.add_argument("--earlier", type=Path, default=r4.FOLDER)
    actions = parser.add_mutually_exclusive_group(required=True)
    actions.add_argument("--smooth-r4", action="store_true", help="Make grain-free controls from R4 archives")
    actions.add_argument("--points", type=Path, help="Private JSON file of normalized crop centers")
    args = parser.parse_args()
    if args.smooth_r4:
        for cam in CAMERAS:
            smooth(args.folder, args.earlier, cam)
    else:
        build(args.folder, args.earlier, json.loads(args.points.read_text()))
