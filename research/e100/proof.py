"""Develop a native X2D or Q1 RAW, optionally keeping the spectral slide master."""
import argparse
import hashlib
import io
import json
from pathlib import Path
from time import monotonic

import numpy as np
import tifffile

from filmcomputer import photo
from research.camera_raw import _metadata
from research.e100_proof import camera_input
from research.e100 import camera, film, render, spectral as spec

FOLDER = Path("output/E100-R2")


def metadata(path):
    with tifffile.TiffFile(path) as f:
        tags = f.pages[0].tags
        codes = (271, 272, 50721, 50722, 50728, 50778, 50779)
        details = _metadata({k: tags[k].value for k in codes if k in tags})
    if path.suffix.lower() != {"x2d": ".3fr", "q1": ".dng"}[details[0]]:
        raise ValueError("Use a native X2D 3FR or Q1 DNG")
    return details


def light(name, measured=None):
    """A pinned measurement, a standard lamp or a numeric daylight temperature."""
    if measured is not None:
        data = measured.read_bytes()
        rows = np.loadtxt(io.BytesIO(data), delimiter=",", skiprows=1)
        if rows.shape != (401, 2) or not np.array_equal(rows[:, 0], spec.NM):
            raise ValueError("Expected header then nm,power from 380 to 780 in 1 nm steps")
        return spec.light(rows[:, 1]), dict(source="measured", sha256=hashlib.sha256(data).hexdigest())
    if name.isdigit():
        return spec.lamp(int(name)), dict(source="daylight", kelvin=int(name))
    return spec.lamp(name), dict(source=name)


def destination(folder, cam, method):
    if cam not in ("x2d", "q1"):
        raise ValueError("Unknown camera")
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    base = folder / f"{cam}-{method}"
    if any(base.with_suffix(ext).exists() for ext in (".tif", ".jpg", ".json", ".npy")):
        raise FileExistsError("Choose another folder to preserve earlier proofs")
    return base


def save(base, result, settings):
    photo.write_image(base.with_suffix(".tif"), result)
    photo.write_image(base.with_suffix(".jpg"), photo.resize(result, 2400))
    settings["height"], settings["width"] = result.shape[:2]
    files = {ext: photo.sha256(base.with_suffix(ext)) for ext in (".tif", ".jpg")}
    settings["files"] = files
    base.with_suffix(".json").write_text(json.dumps(settings, indent=2, allow_nan=False) + "\n")


def develop(path, method, folder, *, lamp=None, measured=None, ev=0., keep_master=False):
    start = monotonic()
    cam, neutral, matrices = metadata(path)
    if method not in ("camera", "shared", "d55"):
        raise ValueError("Choose camera, shared or d55")
    if method != "camera" and (lamp or measured):
        raise ValueError("Only the direct camera method can select the scene light")
    base = destination(folder, cam, method)
    if method == "shared":
        source_light, description = None, dict(source="D55")
    elif method == "d55":
        source_light, description = light("D55")
    elif lamp or measured:
        source_light, description = light(lamp, measured)
    else:
        kelvin, distance = camera.daylight(neutral, matrices)
        source_light = spec.lamp(kelvin)
        description = dict(source="daylight_estimate", kelvin=kelvin, distance_uv=distance)
    if source_light is not None:
        description["spectrum"] = source_light.tolist()
    direct = method != "shared"
    source = photo.load(path, edge=1024 if direct else 0, daylight_gate=False)
    rgb = camera_input(path, source.anchor) if direct else source.rgb
    if rgb.shape[:2] != (source.info["native_height"], source.info["native_width"]):
        raise ValueError("Mismatched native RAW dimensions")
    options = dict(view="lightbox", gate_mm=36, seed=137, grain=1., diffusion=1., ev=ev, gray_h=film.GRAY_H)
    settings = dict(source_sha256=source.digest, input_version=photo.INPUT_VERSION,
                    anchor_ev=source.anchor, camera=cam, method=method, scene_light=description,
                    backlight=dict(source="D50"), halation=0., **options, **render.identity())
    master = None
    if keep_master:
        master = np.lib.format.open_memmap(base.with_suffix(".npy"), "w+", dtype="<f8", shape=rgb.shape)
    result = render.render(rgb, camera=cam if direct else None, illuminant=source_light, master=master, **options)
    if master is not None:
        master.flush()
        del master
        settings["master_sha256"] = photo.sha256(base.with_suffix(".npy"))
    save(base, result, settings)
    print(cam, method, result.shape, round(source.anchor, 4), "EV", description.get("kelvin", description["source"]),
          round(monotonic()-start, 2), "s", flush=True)


def project(path, folder, *, lamp="D50", measured=None, view="lightbox"):
    settings = json.loads(path.with_suffix(".json").read_text())
    if (path.suffix != ".npy" or settings.get("master_sha256") != photo.sha256(path)
            or any(settings.get(key) != value for key, value in render.identity().items())):
        raise ValueError("Slide master or renderer changed")
    master = np.load(path, mmap_mode="r", allow_pickle=False)
    if master.shape != (settings["height"], settings["width"], 3):
        raise ValueError("Master dimensions do not match the proof")
    cam = settings["camera"]
    base = destination(folder, cam, "projected")
    backlight, description = light(lamp, measured)
    options = {key: settings[key] for key in ("gate_mm", "seed", "grain")}
    result = render.relight(master, backlight=backlight, view=view, **options)
    settings.update(view=view, backlight={**description, "spectrum": backlight.tolist()},
                    projected_from=settings["method"], method="projected")
    save(base, result, settings)
    print(cam, "projected", view, description["source"], result.shape, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("method", choices=["shared", "camera", "d55", "project"])
    parser.add_argument("input", type=Path, help="RAW file, or .npy master for project")
    parser.add_argument("--folder", type=Path, default=FOLDER)
    parser.add_argument("--master", action="store_true", help="Keep float64 dye amounts before grain")
    parser.add_argument("--ev", type=float, default=0.)
    parser.add_argument("--view", choices=("lightbox", "lab_scan"), default="lightbox")
    lights = parser.add_mutually_exclusive_group()
    lights.add_argument("--lamp", help="CIE lamp or daylight in K, scene for camera, backlight for project")
    lights.add_argument("--measured", type=Path, help="CSV with nm,power columns from 380 to 780 nm")
    args = parser.parse_args()
    if args.method == "project":
        if args.master or args.ev:
            parser.error("Reprojection cannot change film exposure")
        project(args.input, args.folder, lamp=args.lamp or "D50", measured=args.measured, view=args.view)
    else:
        if args.view != "lightbox":
            parser.error("Choose Lab Scan when projecting a master")
        develop(args.input, args.method, args.folder, lamp=args.lamp, measured=args.measured,
                ev=args.ev, keep_master=args.master)
