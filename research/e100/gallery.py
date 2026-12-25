"""Assemble an offline proof table. Full-size TIFFs stay local in output/."""
import argparse
import json
from pathlib import Path
import shutil

import numpy as np
from PIL import Image, ImageDraw
import tifffile

from filmcomputer import photo
from filmcomputer.versions import stock_revision
from research import e100_compare as desk
from research.e100 import capture, field, proof, r3, r4, render, spectral as spec

TILE = 768
STEMS = {
    "current": "controls/{cam}-current", "r1": "controls/{cam}-r1", "r2": "controls/{cam}-r2",
    "camera": "{cam}-camera", "d55": "{cam}-d55", "shared": "{cam}-shared",
    "minus": "minus/{cam}-bracket", "plus": "plus/{cam}-bracket", "scan": "scan/{cam}-project",
}
PREVIOUS = {"current": "ektachrome100-v3-lightbox", "r1": "ektachrome100-independent-r1",
            "r2": render.REVISION, "r3": r3.REVISION}
# Comparison-only exposure for a D55 gray card. See exposure_check.gray_control.
# No production setting, camera fit or independent renderer uses this number.
GRAY_EV = .369629
OPTIONS = {"minus": ("bracket", -.5), "plus": ("bracket", .5), "scan": ("project", 0.),
           "matched": ("bracket", GRAY_EV)}


def copy_proof(source, dest):
    dest.parent.mkdir(exist_ok=True, parents=True, mode=0o700)
    for ext in (".json", ".jpg", ".tif"):
        original, target = source.with_suffix(ext), dest.with_suffix(ext)
        if not target.exists():
            shutil.copyfile(original, target)
            target.chmod(0o600)
        if photo.sha256(target) != photo.sha256(original):
            raise ValueError(f"Different existing control at {target.name}")


def check(key, settings, original, model):
    """Only the requested variable may change between a control and a test."""
    method, ev = OPTIONS.get(key, ("camera" if key in ("r1", "r2", "r3") else key, 0.))
    expectation = {field: original[field] for field in desk.MATCH}
    expectation.update(method=method, ev=ev, view="lab_scan" if key == "scan" else "lightbox",
                       revision=PREVIOUS.get(key, model.get("revision", r3.REVISION)))
    if key in PREVIOUS:
        if stock_revision("reversal", settings["renderer_sha256"]) != PREVIOUS[key]:
            raise ValueError("Expected a registered E100 control")
    if key == "current":
        expectation["halation"] = 1.
    if key not in ("current", "r1"):
        expectation.update(source_sha256=original["source_sha256"], input_version=original["input_version"],
                           gray_h=original["gray_h"], halation=0.)
        if settings["backlight"]["source"] != "D50":
            raise ValueError("Only D50 controls can be compared")
        if key in ("r2", "r3"):
            expectation["scene_light"] = original["scene_light"]
    if key not in PREVIOUS:
        expectation.update(model)
        if key in OPTIONS:
            expectation["scene_light"] = original["scene_light"]
        elif key in ("shared", "d55") and settings["scene_light"]["source"] != "D55":
            raise ValueError("Expected fixed D55")
    for field, expected in expectation.items():
        if settings.get(field) != expected:
            raise ValueError(f"Unmatched {key} field {field}")


def native_tiles(stem, directory, size):
    """Write lossless sRGB tiles rounded to the nearest 8-bit code, no resize."""
    rgb = tifffile.memmap(stem.with_suffix(".tif"), mode="r")
    w, h = size
    if rgb.dtype != np.uint16 or rgb.shape != (h, w, 3):
        raise ValueError(f"Expected a matching 16-bit TIFF for {stem.name}")
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    for y in range(0, h, TILE):
        for x in range(0, w, TILE):
            tile = directory / f"{x//TILE}-{y//TILE}.png"
            patch = rgb[y:y+TILE, x:x+TILE].astype(np.uint32)
            expected = ((patch + 128)//257).astype(np.uint8)
            if not tile.exists():
                Image.fromarray(expected).save(tile, compress_level=1)
            with Image.open(tile) as saved:
                if not np.array_equal(np.asarray(saved), expected):
                    raise ValueError(f"Different existing native tile {directory.name}/{tile.name}")


def sheet(folder, camera, stems, revision, *, matched=False):
    key = "matched" if matched else "camera"
    left, right = folder / stems["current"], folder / stems[key]
    filename = camera + ("-matched" if matched else "")
    exposure = f"D55 gray matched   /   {revision} {GRAY_EV:+.2f} EV" if matched else "Same RAW and meter   /   0 EV"
    with Image.open(left.with_suffix(".jpg")) as a, Image.open(right.with_suffix(".jpg")) as b:
        if a.size != b.size:
            raise ValueError("Different overview dimensions")
        w, h = a.size
        pad, gap, top, bottom = 36, 20, 152, 105
        page = Image.new("RGB", (2*w + 2*pad + gap, h + top + bottom), "#17181a")
        draw = ImageDraw.Draw(page)
        for i, (image, name) in enumerate(((a, "Current E100"), (b, f"Independent E100  /  {revision}"))):
            offset = pad + i * (w + gap)
            page.paste(image, (offset, top))
            draw.text((offset, top//2), name, "#f6f5ef", font=desk.lettering(74, 2), anchor="lm")
        draw.text((page.width-pad, top//2), desk.CAMERAS[camera], "#cececb",
                  font=desk.lettering(62, 5), anchor="rm")
        draw.text((pad, top+h+bottom//2), exposure + "   /   D50 Lightbox   /   36 mm",
                  "#c9c9c6", font=desk.lettering(47, 5), anchor="lm")
        icc = a.info.get("icc_profile")
        page.save(folder / f"{filename}-side-by-side.jpg", quality=96, subsampling=0, icc_profile=icc)
        page.thumbnail((1800, 1100), Image.Resampling.LANCZOS)
        page.save(folder / f"{filename}-preview.jpg", quality=95, subsampling=0, icc_profile=icc)


def prepare(folder, camera, first, second, model, *, third=None, controls_only=False):
    stems = {key: path.format(cam=camera) for key, path in STEMS.items()}
    current, size = desk.inputs(first, camera)
    root = folder / stems["camera"]
    original = json.loads(root.with_suffix(".json").read_text())
    if (size != (original["height"], original["width"]) or original["camera"] != camera
            or original["scene_light"].get("source") != "daylight_estimate" or original["ev"] != 0
            or original["backlight"]["source"] != "D50"):
        raise ValueError("Expected a matching zero-stop camera daylight proof")
    check("camera", original, original, model)
    controls = {"current": current[0], "r1": current[2], "r2": second / f"{camera}-camera"}
    if third is not None:
        controls["r3"] = third / f"{camera}-camera"
        stems["r3"] = f"controls/{camera}-r3"
        stems["matched"] = f"matched/{camera}-bracket"
    for key, source in controls.items():
        copy_proof(source, folder / stems[key])
    for key, rel in stems.items():
        if controls_only and key not in (*PREVIOUS, "camera"):
            continue
        base = folder / rel
        settings = json.loads(base.with_suffix(".json").read_text())
        check(key, settings, original, model)
        if key in OPTIONS and settings["original_sha256"] != photo.sha256(root.with_suffix(".json")):
            raise ValueError("Wrong bracket or projection source")
        if key not in ("current", "r1") and set(settings["files"]) != {".tif", ".jpg"}:
            raise ValueError("Incomplete proof hashes")
        for ext, digest in settings.get("files", {}).items():
            if ext not in (".jpg", ".tif") or photo.sha256(base.with_suffix(ext)) != digest:
                raise ValueError(f"Proof changed for {key}")
        with Image.open(base.with_suffix(".jpg")) as jpg:
            if jpg.size != (2400, round(size[0] * 2400 / size[1])):
                raise ValueError(f"Unexpected overview size for {key}")
        if not controls_only:
            native_tiles(base, folder / "tiles" / camera / key, size[::-1])
        print(camera, key, "verified", flush=True)
    sheet(folder, camera, stems, "R4" if third else "R3")
    if third and not controls_only:
        sheet(folder, camera, stems, "R4", matched=True)
    exchange = root.with_suffix(".exchange.json")
    slides = []
    if exchange.is_file():
        report = json.loads(exchange.read_text())
        for suffix in ("-reader.fcslide", ".fcslide"):
            path = root.with_name(root.name + suffix)
            if photo.sha256(path) != report[path.name]:
                raise ValueError("Changed exported slide")
            slides.append(dict(path=path.name, size=round(path.stat().st_size / 1.e6, 1)))
    return dict(width=size[1], height=size[0], kelvin=original["scene_light"]["kelvin"],
                stems=stems, name=desk.CAMERAS[camera], slides=slides,
                example=field.metamers(spec.sensor_weights(camera)))


def build(folder, first, second, *, third=None, controls_only=False):
    model = r4.identity() if third else r3.identity()
    data = {cam: prepare(folder, cam, first, second, model, third=third, controls_only=controls_only)
            for cam in desk.CAMERAS}
    if not controls_only:
        template = Path(__file__).with_suffix(".html").read_text().replace("{{revision}}", "R4" if third else "R3")
        choices = '<option value="r3">R3 vs R4 · Skylight</option>' if third else ""
        line = ("R4 also asks if a cool pixel could be light from a blue sky. "
                "Some blue objects can look the same to a camera.") if third else ""
        matched = '<option value="matched">Current vs R4 · Matched gray</option>' if third else ""
        template = template.replace("{{daylight}}", line).replace("{{options}}", choices)
        template = template.replace("{{matched}}", matched).replace("{{grayEV}}", f"{GRAY_EV:+.2f}")
        page = template.replace("/*CAMERAS*/{}", json.dumps(data)).replace("/*TILE*/768", str(TILE))
        (folder / "index.html").write_text(page)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--first", type=Path, default=Path("output/E100-comparison"))
    parser.add_argument("--second", type=Path, default=proof.FOLDER)
    parser.add_argument("--third", type=Path, help="R3 controls to include with the R4 camera proofs")
    parser.add_argument("--folder", type=Path)
    parser.add_argument("--controls-only", action="store_true", help="Make only the matched comparison sheets")
    args = parser.parse_args()
    target = args.folder or (r4.FOLDER if args.third else capture.FOLDER)
    build(target, args.first, args.second, third=args.third, controls_only=args.controls_only)
