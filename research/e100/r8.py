"""Independent E100 R8. Simulate mobile inhibition in six emulsion coats.

Neutral calibration and all optical, spatial and grain paths remain frozen.
The interactive response uses a historical reversal coating as a proxy.
"""
import argparse
from functools import lru_cache
import hashlib
import json
from pathlib import Path
from time import monotonic

import numpy as np

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import camera, film, proof, r3, r5, r6, r7, reversal
from research.e100 import render as r2, skylight, spectral as spec

REVISION = "ektachrome100-independent-r8"
FOLDER = Path("output/E100-R8")
margin = r6.margin


def identity():
    parent = r7.identity()
    digest = hashlib.sha256(parent["renderer_sha256"].encode("ascii"))
    for source in (__file__, reversal.__file__):
        digest.update(hashlib.sha256(Path(source).read_bytes()).digest())
    return dict(revision=REVISION, renderer_sha256=digest.hexdigest(), profiles=parent["profiles"])


def chemistry():
    return dict(coating="US5399466A film 201 proxy", first_developer_seconds=360,
                inhibition=round(reversal.inhibition(), 8), steps=reversal.STEPS,
                diffusion_stack_lengths=1., neutral=r7.REVISION)


def grid():
    """Original log exposure knots plus finer sampling near saturation."""
    knots = r6.slide().log_h
    edge = knots[-1] - (knots[-1]-knots[-2])*np.exp2(-np.arange(1, 9))
    return np.sort(np.r_[knots, edge])


@lru_cache(maxsize=1)
def response():
    """Solve the reaction and diffusion system on the layer exposure cube.

    Store the change relative to the same coating under neutral illumination
    for each record. This preserves the neutral curve between sample nodes.
    """
    x = grid()
    h = 10.**x
    rate = reversal.neutral_rates(h)
    reference = r7.develop(np.repeat(h[:, None], 3, axis=1))
    n = len(x)
    delta = np.empty((n, n, n, 3))
    j, k = np.indices((n, n))
    for start in range(0, n, 4):
        region = delta[start:start+4]
        i = np.arange(start, start+len(region))[:, None, None]
        latent = np.empty_like(region)
        latent[..., 0], latent[..., 1], latent[..., 2] = rate[i, 0], rate[j, 1], rate[k, 2]
        dev = reversal.process(latent.reshape(-1, 3), reversal.inhibition())
        region[:] = dev.amounts.reshape(region.shape)
        region[..., 0] -= reference[i, 0]
        region[..., 1] -= reference[j, 1]
        region[..., 2] -= reference[k, 2]
    d = np.arange(n)
    if not np.isfinite(delta).all() or abs(delta[d, d, d]).max() > 1.e-8:
        raise ArithmeticError("Neutral development mismatch")
    delta[d, d, d] = 0.
    delta.setflags(write=False)
    return delta.reshape(-1, 3)


def _difference(h, table):
    """Tetrahedral interpolation with the neutral diagonal as an edge."""
    x = grid()
    n = len(x)
    pos = np.interp(np.log10(np.maximum(h, 1.e-30)), x, np.arange(n))
    left = np.minimum(pos.astype(np.int32), n-2)
    step = np.array([n*n, n, 1], np.int32)
    index = left @ step
    f = pos - left
    order = np.argsort(-f, axis=1)
    a, b, c = np.take_along_axis(f, order, axis=1).T
    end = index + step.sum()
    return ((1.-a[:, None])*table[index] +
            (a-b)[:, None]*table[index + step[order[:, 0]]] +
            (b-c)[:, None]*table[end - step[order[:, 2]]] +
            c[:, None]*table[end])


def develop(h, *, coupled=True):
    """R/G/B exposure in lux seconds to relative C/M/Y after E-6.

    The uncoupled control is R7. It retains the effects of first development
    on grays, removing only the dependence on the other two exposures.
    """
    h = np.asarray(h, dtype=float)
    a = r7.develop(h)
    if not coupled:
        return a
    out = a.reshape(-1, 3)
    values = h.reshape(-1, 3)
    table = response()
    for i in range(0, len(out), 131072):
        s = slice(i, i+131072)
        out[s] += _difference(values[s], table)
    high, low = r7.formation().steps.amounts[[0, -1]]
    np.clip(out, low, high, out=out)
    return a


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
                    chemistry=chemistry(), grain_revision=r5.REVISION, **options, **identity())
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
            or settings.get("chemistry") != chemistry()
            or any(settings.get(k) != v for k, v in identity().items())):
        raise ValueError("Expected an original R8 proof from this renderer")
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
