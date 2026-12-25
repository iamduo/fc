"""Independent E100 R6. Keep the two E-4000 experiments separate.

Invert each published Status A knot with the three individual Kodak dyes.
The combined normalized trace never sets a scene exposure. Use R5's fields,
strength envelope and covariance, projecting fluctuations through these dyes.
"""
import argparse
from functools import lru_cache
import hashlib
import json
from pathlib import Path
from time import monotonic

import numpy as np
from scipy.optimize import brentq

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import balance, camera, emulsion, film, optics, proof, r3, r5
from research.e100 import render as r2, skylight, spectral as spec

REVISION = "ektachrome100-independent-r6"
FOLDER = Path("output/E100-R6")
margin = r3.margin


def identity():
    parent = r5.identity()
    digest = hashlib.sha256(parent["renderer_sha256"].encode("ascii"))
    digest.update(hashlib.sha256(Path(__file__).read_bytes()).digest())
    return dict(revision=REVISION, renderer_sha256=digest.hexdigest(), profiles=parent["profiles"])


@lru_cache(maxsize=1)
def slide():
    """Use the individual curves as drawn. Reserve their plotted sum for audit.

    No base spectrum is supplied, so these are effective densities with zero
    separate base. Keep even small reversals of the inferred concentrations.
    The sheet constrains the neutral-axis response only.
    """
    dyes = spec.table(spec.charts.PATH.name)[:, 4:7].T
    steps = spec.table("e100_status_a.csv")
    amounts = optics.invert(steps[:, 1:], dyes)
    amounts.setflags(write=False)
    fixed = np.zeros(len(spec.NM))
    fixed.setflags(write=False)
    return optics.Slide(steps[:, 0], amounts, dyes, fixed)


@lru_cache(maxsize=1)
def grain_reference():
    """Sensitivity of a visual densitometer at gross density 1, in R6 dye units.

    This is a grain measurement on a daylight step. It has no chromaticity
    target and does not affect any scene exposure, dye curve or camera.
    """
    model = slide()
    visual = balance.visual()

    def amounts(x):
        return model.develop(np.full(3, 10.**x))

    def error(x):
        return -np.log10(model.transmittance(amounts(x)) @ visual) - 1.

    a = amounts(brentq(error, model.log_h[0], model.log_h[-1]))
    transmitted = model.transmittance(a) * visual
    return a, (model.basis @ transmitted) / transmitted.sum()


@lru_cache(maxsize=16)
def grain_scale(pitch):
    """One scalar for all three fluctuations, using the same aperture as R5.

    R5 fields already include a gain in their original dye units. Translate
    it once using the predicted response to a unit fluctuation in R6. Never
    fit to an image or the observed noise in a particular realization.
    """
    amount, slope = grain_reference()
    response = slope * emulsion.amplitude(amount)
    meter = emulsion.covariances(pitch if pitch <= 12 else 1., emulsion.COUPLING)[1]
    gain = .008 / np.sqrt(response @ meter @ response)
    return gain / emulsion.model(pitch)[0]


@lru_cache(maxsize=16)
def _spectral(pitch):
    # Same second-order mean-transmission compensation as R5. Only the
    # absorption vectors have changed. Grain never sets the scene response.
    log_dyes = -emulsion.LN10 * slide().basis
    covariance = emulsion.model(pitch)[1]
    i, j = np.triu_indices(3)
    weight = covariance[i, j] * np.where(i == j, -.5, -1.)
    return np.vstack((log_dyes, weight[:, None] * log_dyes[i] * log_dyes[j]))


def transmit(amount, pitch, noise=None, strength=1.):
    """R5 density fluctuations evaluated with the R6 transmission law."""
    if not 0 <= strength <= 2:
        raise ValueError("Invalid grain strength")
    if noise is None or strength == 0:
        return slide().transmittance(amount)
    if noise.shape != amount.shape:
        raise ValueError("Mismatched dye and granularity arrays")
    amp = emulsion.amplitude(amount) * (strength * grain_scale(pitch))
    i, j = np.triu_indices(3)
    terms = np.concatenate((np.maximum(0., amount + amp*noise), amp[..., i]*amp[..., j]), axis=-1)
    log_t = terms @ _spectral(pitch)
    np.minimum(log_t, 0., out=log_t)
    return np.exp(log_t, out=log_t)


def _view(strips, shape, pitch, origin, grain, seed, view, backlight, master=None):
    if not 0 <= grain <= 2:
        raise ValueError("Invalid E100 grain strength")
    weights = slide().observer(view, backlight)
    out = np.empty(shape, np.float32)
    for y, amount in strips:
        if not np.isfinite(amount).all() or np.any(amount < 0):
            raise ValueError("Invalid dye amounts")
        r3._copy(master, y, amount)
        if grain:
            field = emulsion.fields(amount.shape, pitch, seed=seed, origin=(origin[0]+y, origin[1]))
            noise = field.reshape(-1, 3)
        flat = amount.reshape(-1, 3)
        dst = out[y:y+len(amount)].reshape(-1, 3)
        for start in range(0, len(flat), 4096):
            s = slice(start, start+4096)
            t = transmit(flat[s], pitch, noise[s] if grain else None, grain)
            dst[s] = r2.screen(t @ weights)
    return out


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
            yield y, slide().develop(film.exposures(layers, ev))

    return _view(strips(), rgb.shape, pitch, origin, grain, seed, view, None, master)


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
            yield y, slide().develop(film.exposures(tile, ev)) if from_layers else tile

    return _view(strips(), shape, pitch, (0, 0), grain, seed, view, backlight)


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
                    backlight=dict(source="D50"), halation=0., gray_h=film.GRAY_H,
                    grain_revision=r5.REVISION, **options, **identity())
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
            or any(settings.get(k) != v for k, v in identity().items())):
        raise ValueError("Expected an original R6 proof from this renderer")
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
        result = develop(args.input, args.folder, args.method, archive=args.archive)
    print(result.name, "finished in %.1f s" % (monotonic()-start), flush=True)
