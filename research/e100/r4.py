"""R4 adds a second daylight hypothesis at camera input. R3 still develops the film."""
import argparse
import hashlib
import json
from pathlib import Path
from time import monotonic

import numpy as np

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import camera, film, optics, proof, r3, render as r2, skylight, spectral as spec

REVISION = "ektachrome100-independent-r4"
FOLDER = Path("output/E100-R4")
margin = r3.margin


def identity():
    parent = r3.identity()
    digest = hashlib.sha256(parent["renderer_sha256"].encode("ascii"))
    for path in (skylight.__file__, __file__):
        digest.update(hashlib.sha256(Path(path).read_bytes()).digest())
    return dict(revision=REVISION, renderer_sha256=digest.hexdigest(), profiles=parent["profiles"])


def render(rgb, *, camera=None, kelvin=None, view="lightbox", gate_mm=36., full_width=None,
           origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0., master=None, latent=None):
    """With shared RGB, preserve the R3 spectrum, development and texture exactly.

    With linear camera input use estimated daylight in kelvin. Omitting the
    temperature requests the standard D55 comparison.
    """
    if camera is None:
        if kelvin is not None:
            raise ValueError("The shared RGB input is already balanced to D55")
        return r3.render(rgb, view=view, gate_mm=gate_mm, full_width=full_width, origin=origin,
                         grain=grain, diffusion=diffusion, seed=seed, ev=ev, master=master, latent=latent)
    h, w, _ = r3._shape(rgb)
    edge = max(h, w) if full_width is None else full_width
    if (len(origin) != 2 or not all(isinstance(i, (int, np.integer)) and i >= 0 for i in origin)
            or max(origin[0]+h, origin[1]+w) > edge or diffusion not in (0, 1)):
        raise ValueError("Invalid E100 crop or diffusion")
    for array, dtype in ((master, np.float64), (latent, np.float32)):
        if array is not None and (array.shape != rgb.shape or array.dtype != dtype):
            raise ValueError("Wrong E100 output dimensions or precision")
    pitch = spatial.pitch_um(edge, gate_mm)
    margin(edge, gate_mm)
    model = (skylight.calibrated(camera, kelvin) if kelvin is not None else
             skylight.fit(spec.sensor_weights(camera), 5500, reference=spec.lamp("D55")))
    slide = optics.slide()

    def strips():
        for y, layers in r2._strips(rgb, model.predict, pitch, diffusion):
            r3._copy(latent, y, layers)
            yield y, slide.develop(film.exposures(layers, ev))

    return r3._view(strips(), rgb.shape, pitch, origin, grain, seed, view, None, master)


def develop(path, folder, method="camera", *, archive=False):
    cam, neutral, matrices = proof.metadata(path)
    base = proof.destination(folder, cam, method)
    if method not in ("camera", "d55", "shared") or base.with_suffix(".layers.npy").exists():
        raise ValueError("Expected a new daylight, D55 or shared proof")
    kelvin = None
    light = dict(source="D55")
    if method == "camera":
        kelvin, distance = camera.daylight(neutral, matrices)
        light = dict(source="daylight_estimate", kelvin=kelvin, distance_uv=distance,
                     spectrum=spec.lamp(kelvin).tolist())
    elif method == "d55":
        light["spectrum"] = spec.lamp("D55").tolist()
    direct = method != "shared"
    source = photo.load(path, edge=1024 if direct else 0, daylight_gate=False)
    rgb = proof.camera_input(path, source.anchor) if direct else source.rgb
    if rgb.shape[:2] != (source.info["native_height"], source.info["native_width"]):
        raise ValueError("Mismatched RAW dimensions")
    options = dict(view="lightbox", gate_mm=36, seed=137, grain=1., diffusion=1., ev=0.)
    settings = dict(source_sha256=source.digest, input_version=photo.INPUT_VERSION,
                    anchor_ev=source.anchor, camera=cam, method=method, scene_light=light,
                    backlight=dict(source="D50"), halation=0., gray_h=film.GRAY_H, **options, **identity())
    stores = {}
    if archive:
        for key, ext, dtype in [("master", ".npy", "<f8"), ("latent", ".layers.npy", "<f4")]:
            stores[key] = np.lib.format.open_memmap(base.with_suffix(ext), "w+", dtype=dtype, shape=rgb.shape)
    result = render(rgb, camera=cam if direct else None, kelvin=kelvin, **options, **stores)
    for key, array in stores.items():
        array.flush()
        settings[key + "_sha256"] = photo.sha256(Path(array.filename))
    proof.save(base, result, settings)
    return base


def replay(path, folder, *, bracket=None, view="lightbox", lamp=None, measured=None):
    """Read the archived exposure to bracket, or its developed dyes to project."""
    layers = bracket is not None
    if path.suffix != ".json" or (layers and (lamp or measured or view != "lightbox")):
        raise ValueError("Choose the archived JSON and either a bracket or a viewing change")
    settings = json.loads(path.read_text())
    if (settings.get("method") not in ("camera", "d55", "shared")
            or any(settings.get(k) != v for k, v in identity().items())):
        raise ValueError("Expected an original R4 proof from this renderer")
    array = path.with_suffix(".layers.npy" if layers else ".npy")
    key = "latent_sha256" if layers else "master_sha256"
    if key not in settings or photo.sha256(array) != settings[key]:
        raise ValueError("Missing or altered slide archive")
    data = np.load(array, mmap_mode="r", allow_pickle=False)
    if data.shape != (settings["height"], settings["width"], 3):
        raise ValueError("Mismatched archive dimensions")
    method = "bracket" if layers else "project"
    base = proof.destination(folder, settings["camera"], method)
    backlight, description = proof.light(lamp or "D50", measured)
    options = {k: settings[k] for k in ("seed", "gate_mm", "grain")}
    if layers:
        settings["ev"] += bracket
    result = r3.replay(data, from_layers=layers, ev=settings["ev"] if layers else 0.,
                       view=view, backlight=backlight, **options)
    settings.update(method=method, original_sha256=photo.sha256(path), view=view,
                    backlight={**description, "spectrum": backlight.tolist()})
    proof.save(base, result, settings)
    return base


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("method", choices=["camera", "d55", "shared", "project", "bracket"])
    parser.add_argument("input", type=Path)
    parser.add_argument("--folder", type=Path, default=FOLDER)
    parser.add_argument("--archive", action="store_true")
    parser.add_argument("--ev", type=float, help="Exposure offset for a bracket")
    parser.add_argument("--view", choices=["lightbox", "lab_scan"], default="lightbox")
    lamps = parser.add_mutually_exclusive_group()
    lamps.add_argument("--lamp", help="Projection light, CIE name or daylight temperature")
    lamps.add_argument("--measured", type=Path, help="Measured projection light CSV")
    args = parser.parse_args()
    start = monotonic()
    if (args.ev is not None) != (args.method == "bracket"):
        parser.error("Use --ev with bracket only")
    if args.method != "project" and (args.view != "lightbox" or args.lamp or args.measured):
        parser.error("Use project to change the view or projection lamp")
    if args.method in ("project", "bracket"):
        if args.archive:
            parser.error("Replaying a proof cannot create a new archive")
        result = replay(args.input, args.folder, bracket=args.ev, view=args.view,
                        lamp=args.lamp, measured=args.measured)
    else:
        result = develop(args.input, args.folder, args.method, archive=args.archive)
    print(result.name, "finished in %.1f s" % (monotonic()-start), flush=True)
