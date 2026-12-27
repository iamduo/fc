"""Develop, bracket and reproject native E100 R3 proofs privately."""
import argparse
import json
from pathlib import Path
from time import monotonic

import numpy as np

from filmcomputer import photo
from research.e100 import camera, film, proof, r3, spectral as spec

FOLDER = Path("output/E100-R3")


def scene(neutral, matrices, method, lamp, measured):
    if method != "camera" and (lamp or measured):
        raise ValueError("Only camera input takes a scene light")
    if method == "shared":
        return None, dict(source="D55")
    if method == "d55":
        return proof.light("D55")
    if method != "camera":
        raise ValueError("Unknown scene input")
    if lamp or measured:
        return proof.light(lamp, measured)
    kelvin, distance = camera.daylight(neutral, matrices)
    return spec.lamp(kelvin), dict(source="daylight_estimate", kelvin=kelvin, distance_uv=distance)


def develop(path, method, folder, *, archive=False, ev=0., lamp=None, measured=None):
    cam, neutral, matrices = proof.metadata(path)
    base = proof.destination(folder, cam, method)
    if base.with_suffix(".layers.npy").exists():
        raise FileExistsError("Choose another folder to preserve the exposed layers")
    illuminant, description = scene(neutral, matrices, method, lamp, measured)
    if illuminant is not None:
        description["spectrum"] = illuminant.tolist()
    direct = method != "shared"
    source = photo.load(path, edge=1024 if direct else 0, daylight_gate=False)
    rgb = proof.camera_input(path, source.anchor) if direct else source.rgb
    if rgb.shape[:2] != (source.info["native_height"], source.info["native_width"]):
        raise ValueError("Mismatched RAW dimensions")
    options = dict(view="lightbox", gate_mm=36, seed=137, grain=1., diffusion=1., ev=ev, gray_h=film.GRAY_H)
    settings = dict(source_sha256=source.digest, input_version=photo.INPUT_VERSION,
                    anchor_ev=source.anchor, camera=cam, method=method, scene_light=description,
                    backlight=dict(source="D50"), halation=0., **options, **r3.identity())
    stores = {}
    if archive:
        for key, ext, dtype in [("master", ".npy", "<f8"), ("latent", ".layers.npy", "<f4")]:
            stores[key] = np.lib.format.open_memmap(base.with_suffix(ext), "w+", dtype=dtype, shape=rgb.shape)
    result = r3.render(rgb, camera=cam if direct else None, illuminant=illuminant, **options, **stores)
    for key, record in stores.items():
        record.flush()
        settings[key + "_sha256"] = photo.sha256(Path(record.filename))
    proof.save(base, result, settings)
    return base


def replay(path, method, folder, *, ev=0., view="lightbox", lamp=None, measured=None):
    if method not in ("project", "bracket") or path.suffix != ".json":
        raise ValueError("Choose project or bracket and supply a camera proof's JSON")
    if method == "project" and ev != 0:
        raise ValueError("Cannot alter the exposure of a developed slide")
    if method == "bracket" and (view != "lightbox" or lamp or measured):
        raise ValueError("Use the original viewing conditions to bracket exposure")
    settings = json.loads(path.read_text())
    if (settings.get("method") not in ("camera", "d55", "shared")
            or any(settings.get(k) != v for k, v in r3.identity().items())):
        raise ValueError("Unrecognized original or changed E100 renderer")
    layers = method == "bracket"
    array = path.with_suffix(".layers.npy" if layers else ".npy")
    key = "latent_sha256" if layers else "master_sha256"
    if key not in settings or photo.sha256(array) != settings[key]:
        raise ValueError("Missing or altered slide archive")
    data = np.load(array, mmap_mode="r", allow_pickle=False)
    if data.shape != (settings["height"], settings["width"], 3):
        raise ValueError("Mismatched archive dimensions")
    base = proof.destination(folder, settings["camera"], method)
    backlight, description = proof.light(lamp or "D50", measured)
    options = {k: settings[k] for k in ("seed", "gate_mm", "grain")}
    settings["ev"] += ev
    result = r3.replay(data, from_layers=layers, ev=settings["ev"] if layers else 0.,
                       view=view, backlight=backlight, **options)
    settings.update(method=method, original_sha256=photo.sha256(path), view=view,
                    backlight={**description, "spectrum": backlight.tolist()})
    proof.save(base, result, settings)
    return base


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("method", choices=["camera", "shared", "d55", "project", "bracket"])
    parser.add_argument("input", type=Path, help="RAW or proof JSON for project and bracket")
    parser.add_argument("--folder", type=Path, default=FOLDER)
    parser.add_argument("--archive", action="store_true", help="Keep both exposure and dye arrays")
    parser.add_argument("--ev", type=float, default=0., help="Additional exposure in stops")
    parser.add_argument("--view", choices=["lightbox", "lab_scan"], default="lightbox")
    lamps = parser.add_mutually_exclusive_group()
    lamps.add_argument("--lamp", help="CIE standard light or daylight color temperature")
    lamps.add_argument("--measured", type=Path, help="Measured scene or projector lamp CSV")
    args = parser.parse_args()
    start = monotonic()
    settings = dict(ev=args.ev, lamp=args.lamp, measured=args.measured)
    if args.method in ("project", "bracket"):
        if args.archive:
            parser.error("Replaying a proof cannot create a new archive")
        base = replay(args.input, args.method, args.folder, view=args.view, **settings)
    else:
        if args.view != "lightbox":
            parser.error("For Lab Scan select project and use an archived proof")
        base = develop(args.input, args.method, args.folder, archive=args.archive, **settings)
    print(base.name, "finished in %.1f s" % (monotonic()-start), flush=True)


if __name__ == "__main__":
    main()
