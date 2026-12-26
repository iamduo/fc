"""Assemble a local four-way comparison of two independent models and two controls.

Only the explicit --controls command needs the released profile installed.
All other commands work without an installed stock library. The page reads
relative images directly, including the lossless, unscaled inspection tiles.
"""
import argparse
import json
from pathlib import Path

from PIL import Image

from filmcomputer import photo, versions
from research.e100 import camera, gallery, proof, r8, r10

COLUMNS = ("fc", "r8", "r10a", "r10b")
CAMERAS = ("x2d", "q1")
RELEASE = "ektachrome100-v3-lightbox"


def controls(path, folder):
    """Render both controls separately from R10, with the same FC meter."""
    from filmcomputer.darkroom import Darkroom, Finish, Settings

    key, neutral, matrices = proof.metadata(path)
    kelvin, distance = camera.daylight(neutral, matrices)
    src = photo.load(path, edge=0, daylight_gate=False)
    direct = proof.camera_input(path, src.anchor)
    for column in ("fc", "r8"):
        for smooth in (False, True):
            name = column + ("off" if smooth else "")
            base = proof.destination(folder / "assets", key, name)
            options = dict(view="lightbox", seed=137, grain=float(not smooth),
                           gate_mm=36., diffusion=1., ev=0.)
            data = dict(source_sha256=src.digest, input_version=photo.INPUT_VERSION,
                        anchor_ev=src.anchor, camera=key, backlight=dict(source="D50"), **options)
            if column == "fc":
                cfg = Settings(material="reversal", slide_stock="ektachrome100", assist=False,
                               slide_view="lightbox", finish=Finish(grain=options["grain"]))
                recipe = Darkroom(src).resolve(cfg)
                if cfg.revision(recipe.model) != RELEASE:
                    raise ValueError("Expected the released v3 Lightbox control")
                rgb = recipe.render(src)
                data.update(method="current", halation=1., revision=RELEASE,
                            renderer_sha256=recipe.model)
            else:
                rgb = r8.render(direct, camera=key, kelvin=kelvin, **options)
                data.update(method="camera", halation=0., **r8.identity(),
                            scene_light=dict(kelvin=kelvin, distance_uv=distance))
            proof.save(base, rgb, data)
            del rgb
            print(base.name, flush=True)


def check(data, reference, key, model, smooth):
    common = ("source_sha256", "input_version", "camera", "width", "height", "anchor_ev")
    methods = {"fc": ("current",), "r8": ("camera", "project"),
               "r10a": ("camera",), "r10b": ("shared",)}
    if (any(data.get(k) != reference[k] for k in common)
            or data["revision"] != model["revision"]
            or data["renderer_sha256"] != model["renderer_sha256"]
            or data["view"] != "lightbox" or data["seed"] != 137
            or data.get("method") not in methods[key]
            or data.get("backlight", {}).get("source") != "D50"
            or data["gate_mm"] != 36 or data["ev"] != 0
            or data["diffusion"] != 1 or data["grain"] != float(not smooth)
            or data["halation"] != float(key in ("fc", "r10b"))):
        raise ValueError(f"Mismatched {key} input, model, view or finish")
    if key in ("r8", "r10a"):
        if any(data["scene_light"][k] != reference["scene_light"][k]
               for k in ("kelvin", "distance_uv")):
            raise ValueError("Different source white between direct camera proofs")
    if key == "r10a" and data["scene_light"] != reference["scene_light"]:
        raise ValueError("Different daylight spectrum in grain comparison")
    if key == "r10b" and data.get("scene_light", {}).get("source") != "D55":
        raise ValueError("Expected the D55 film profile")
    if key != "fc" and data["profiles"] != model["profiles"]:
        raise ValueError("Independent input digest mismatch")


def models():
    released, = (m for m in versions.history()["reversal"] if m["revision"] == RELEASE)
    return dict(fc=dict(revision=RELEASE, renderer_sha256=released["reference_sha256"]),
                r8=r8.identity(), r10a=r10.identify("a"), r10b=r10.identify("b"))


def inspect(folder, key, renderers):
    base = folder / "assets"
    ref = json.loads((base / f"{key}-r10a.json").read_text())
    if ref["camera"] != key or ref["input_version"] != photo.INPUT_VERSION:
        raise ValueError("Unexpected camera or RAW conversion")
    size = (ref["width"], ref["height"])
    for k in COLUMNS:
        for smooth in (False, True):
            variant = k + ("off" if smooth else "")
            stem = base / f"{key}-{variant}"
            data = json.loads(stem.with_suffix(".json").read_text())
            check(data, ref, k, renderers[k], smooth)
            for ext in (".tif", ".jpg"):
                if photo.sha256(stem.with_suffix(ext)) != data["files"][ext]:
                    raise ValueError(f"Changed {stem.name}{ext}")
            gallery.native_tiles(stem, folder / "tiles" / key / variant, size)
            print("Verified", stem.name, flush=True)
    return dict(size=size, ev=round(float(ref["anchor_ev"]), 3),
                kelvin=int(ref["scene_light"]["kelvin"]), sha256=ref["source_sha256"])


def supplements(folder, name, reference, renderers):
    """Optional private unmetered or held-out full-frame JPEGs only."""
    root = folder / name
    if not root.is_dir():
        return False
    for key in CAMERAS:
        group = set()
        for k in COLUMNS:
            stem = root / f"{key}-{k}"
            data = json.loads(stem.with_suffix(".json").read_text())
            if (data["key"] != k or data["renderer"] != renderers[k]["renderer_sha256"]
                    or data["preview_sha256"] != photo.sha256(stem.with_suffix(".jpg"))):
                raise ValueError(f"Mismatched {name} proof")
            h, w, c = data["dimensions"]
            with Image.open(stem.with_suffix(".jpg")) as image:
                if c != 3 or abs(image.width/w - image.height/h) > 1 / min(w, h):
                    raise ValueError("Mismatched proof shape")
            group.add((data["sha256"], data["anchor"], w, h))
        if len(group) != 1:
            raise ValueError("Different sources or meters in supplementary set")
        digest, anchor, w, h = group.pop()
        original = reference[key]
        if name == "unmetered":
            if digest != original["sha256"] or anchor != 0 or (w, h) != tuple(original["size"]):
                raise ValueError("Invalid unmetered reference")
        elif digest == original["sha256"]:
            raise ValueError("Duplicate held-out scene")
    return True


def build(folder, points=None):
    renderers = models()
    info = {key: inspect(folder, key, renderers) for key in CAMERAS}
    available = {name: supplements(folder, name, info, renderers)
                 for name in ("extra", "unmetered")}
    for value in info.values():
        del value["sha256"]
    if points:
        for name in ("sky", "detail", "shadow"):
            for key in CAMERAS:
                x, y = points[name][key]
                if not (0 <= x <= 1 and 0 <= y <= 1):
                    raise ValueError("Invalid inspection coordinate")
        points = {name: {k: list(map(float, points[name][k])) for k in CAMERAS}
                  for name in ("sky", "detail", "shadow")}
    data = dict(cameras=info, tile=gallery.TILE, points=points, study=(folder/"review.html").is_file(),
                **available)
    template = Path(__file__).with_suffix(".html").read_text()
    (folder/"index.html").write_text(template.replace("/*DATA*/{}", json.dumps(data, allow_nan=False)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=r10.FOLDER.parent)
    parser.add_argument("--controls", type=Path, help="Render the two historical controls for one RAW")
    parser.add_argument("--points", type=Path, help="Private inspection point JSON")
    args = parser.parse_args()
    if args.controls:
        controls(args.controls, args.folder)
    else:
        build(args.folder, json.loads(args.points.read_text()) if args.points else None)
