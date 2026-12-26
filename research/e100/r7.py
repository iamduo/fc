"""Independent E100 R7. Test a bounded change in dye formation.

R6 supplies the density inversion, unaltered absorption spectra, grain and
viewing model. Only the relative amounts formed in development change.
"""
from dataclasses import dataclass
import argparse
from functools import lru_cache
import hashlib
import json
from pathlib import Path
from time import monotonic

import numpy as np
from scipy.optimize import brentq, isotonic_regression

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import camera, film, proof, r3, r5, r6
from research.e100 import render as r2, skylight, spectral as spec

REVISION = "ektachrome100-independent-r7"
FOLDER = Path("output/E100-R7")
margin = r6.margin


def identity():
    parent = r6.identity()
    digest = hashlib.sha256(parent["renderer_sha256"].encode("ascii"))
    digest.update(hashlib.sha256(Path(__file__).read_bytes()).digest())
    return dict(revision=REVISION, renderer_sha256=digest.hexdigest(), profiles=parent["profiles"])


@dataclass(frozen=True)
class Formation:
    steps: film.Transparency
    log_h: float
    odds: np.ndarray

    def metadata(self):
        return dict(unit_h=float(10.**self.log_h), odds=self.odds.tolist())


@lru_cache(maxsize=1)
def formation():
    """Assume unit C/M/Y occurs on the neutral scale at equal D50 luminance.

    This correspondence is a hypothesis, not an exposure reported by Kodak.
    Use the individual dyes only. Neither the separate combined trace nor
    measurements of a finished target enter this calculation.
    """
    raw = r6.slide()
    high, low = raw.amounts[[0, -1]]
    if not np.all((low < 1.) & (1. < high)):
        raise ValueError("Unit amounts outside the Kodak step limits")
    # Pool adjacent reversals and retain both measured endpoints.
    monotone = np.column_stack([isotonic_regression(a, increasing=False).x
                                for a in raw.amounts.T])
    np.clip(monotone, low, high, out=monotone)
    monotone[0], monotone[-1] = high, low
    monotone.setflags(write=False)
    steps = film.Transparency(raw.log_h, monotone, raw.basis)
    weights = spec.lamp("D50") * spec.observer_xyz()[:, 1]
    target = raw.transmittance(np.ones(3)) @ weights

    def amount(x):
        return steps.develop(np.full(3, 10.**x))

    def error(x):
        return raw.transmittance(amount(x)) @ weights - target

    x = brentq(error, raw.log_h[0], raw.log_h[-1])
    a = amount(x)
    if not np.all((low < a) & (a < high)):
        raise ValueError("Unit reference reached a saturated layer")
    # Odds at unit amount divided by odds at the same unmodified brightness.
    odds = (1. - low) * (high - a) / ((high - 1.) * (a - low))
    odds.setflags(write=False)
    return Formation(steps, x, odds)


def develop(h):
    """Return relative C/M/Y amounts after E-6 for R/G/B layer exposures.

    Map each fraction f of its measured dye range to k*f/(1-f+k*f).
    This keeps the clear and dark limits exact. Fractions describe optical
    density contributions, not measured silver fractions or grams of dye.
    """
    model = formation()
    high, low = model.steps.amounts[[0, -1]]
    a = model.steps.develop(h)
    remaining = model.odds * (a - low)
    return np.where(a == high, high, low + (high-low) * (remaining / (high-a+remaining)))


def render(rgb, *, camera=None, kelvin=None, view="lightbox", gate_mm=36., full_width=None,
           origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0., master=None, latent=None):
    """Retain identical R4 layer exposure, including the optional RGB control."""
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
    if camera is None:
        project = r2.exposure_function(None, kelvin)
    elif kelvin is None:
        project = skylight.fit(spec.sensor_weights(camera), 5500, reference=spec.lamp("D55")).predict
    else:
        project = skylight.calibrated(camera, kelvin).predict

    def strips():
        for y, layers in r2._strips(rgb, project, pitch, diffusion):
            r3._copy(latent, y, layers)
            yield y, develop(film.exposures(layers, ev))

    return r6._view(strips(), rgb.shape, pitch, origin, grain, seed, view, None, master)


def reprocess(data, *, from_layers=False, ev=0., backlight=None,
              view="lightbox", grain=1., seed=137, gate_mm=36.):
    """Re-develop the archived layer exposures or view the stored clear dye image."""
    shape = r3._shape(data)
    if from_layers:
        if data.dtype != np.float32:
            raise ValueError("Layer exposure needs float32")
    elif ev != 0 or data.dtype != np.float64:
        raise ValueError("Expected a float64 dye master at its original exposure")
    pitch = spatial.pitch_um(max(shape[:2]), gate_mm)
    margin(max(shape[:2]), gate_mm)

    def strips():
        step = max(64, 1800000 // shape[1])
        for y in range(0, shape[0], step):
            tile = data[y:y+step]
            yield y, develop(film.exposures(tile, ev)) if from_layers else tile

    return r6._view(strips(), shape, pitch, (0, 0), grain, seed, view, backlight)


def develop_raw(path, folder, method="camera", *, archive=False):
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
                    backlight=dict(source="D50"), halation=0., gray_h=film.GRAY_H,
                    formation=formation().metadata(), grain_revision=r5.REVISION, **options, **identity())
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


def replay(path, folder, *, bracket=None, view="lightbox", lamp=None, measured=None, smooth=False):
    """Read the archived exposure to bracket, or its developed dyes to project."""
    layers = bracket is not None
    if path.suffix != ".json" or (layers and (lamp or measured or view != "lightbox" or smooth)):
        raise ValueError("Choose the archived JSON and either a bracket or a viewing change")
    settings = json.loads(path.read_text())
    if (settings.get("method") not in ("camera", "d55", "shared")
            or settings.get("formation") != formation().metadata()
            or any(settings.get(k) != v for k, v in identity().items())):
        raise ValueError("Expected an original R7 proof from this renderer")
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
    if smooth:
        settings["grain"] = options["grain"] = 0.
    result = reprocess(data, from_layers=layers, ev=settings["ev"] if layers else 0.,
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
    parser.add_argument("--smooth", action="store_true", help="Project without grain for inspection")
    lamps = parser.add_mutually_exclusive_group()
    lamps.add_argument("--lamp", help="Projection light, CIE name or daylight temperature")
    lamps.add_argument("--measured", type=Path, help="Measured projection light CSV")
    args = parser.parse_args()
    start = monotonic()
    if (args.ev is not None) != (args.method == "bracket"):
        parser.error("Use --ev with bracket only")
    if args.method != "project" and (args.view != "lightbox" or args.lamp or args.measured or args.smooth):
        parser.error("Use project to change the view or projection lamp or turn grain off")
    if args.method in ("project", "bracket"):
        if args.archive:
            parser.error("Replaying a proof cannot create a new archive")
        result = replay(args.input, args.folder, bracket=args.ev, view=args.view,
                        lamp=args.lamp, measured=args.measured, smooth=args.smooth)
    else:
        result = develop_raw(args.input, args.folder, args.method, archive=args.archive)
    print(result.name, "finished in %.1f s" % (monotonic()-start), flush=True)
