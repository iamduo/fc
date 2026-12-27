"""Measure the color of an E100 slide using the K3-constrained optical basis.

R2 retains its exact historical identity. Reuse its RAW exposure and optical
spread, replacing the dye mixture, fixed absorption and associated grain gain.
"""
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from research import e100_spatial as spatial
from research.e100 import film, grain as texture, optics, render as r2, targets

REVISION = "ektachrome100-independent-r3"
margin = r2.margin


def identity():
    previous = r2.identity()
    profiles = previous["profiles"].copy()
    h = hashlib.sha256(previous["renderer_sha256"].encode("ascii"))
    for name in optics.CALIBRATION:
        digest = hashlib.sha256(targets.verified(name)).digest()
        profiles[name + ".zip"] = digest.hex()
        h.update(digest)
    for file in ["targets.py", "optics.py", "r3.py", "capture.py"]:
        h.update(hashlib.sha256(Path(__file__).with_name(file).read_bytes()).digest())
    return dict(revision=REVISION, renderer_sha256=h.hexdigest(), profiles=profiles)


def neutral_amounts(density):
    slide = optics.slide()

    def step(log_h):
        return slide.develop(np.full(3, 10.**log_h))

    def residual(x):
        return -np.log10(slide.transmittance(step(x)) @ texture.visual()) - density

    return step(brentq(residual, slide.log_h[0], slide.log_h[-1]))


@lru_cache(maxsize=1)
def gain():
    """Place the 48 µm RMS anchor at D=1 with the new fixed absorption."""
    slide = optics.slide()
    a = neutral_amounts(1.)
    y = texture.visual() * slide.transmittance(a)
    return float(y.sum() / np.linalg.norm(a * (slide.basis @ y)))


@lru_cache(maxsize=12)
def _transform(pitch):
    # Convert density variance to wavelength-dependent attenuation, as in R2.
    _, _, bias = spatial._grain_model(pitch)
    slide = optics.slide()
    basis = -texture.LN10 * slide.basis
    return -texture.LN10*slide.fixed, np.vstack((basis, -float(bias)/texture.LN10 * basis**2))


def transmit(amount, pitch, noise=None, strength=1.):
    if noise is None or strength == 0:
        return optics.slide().transmittance(amount)
    if amount.shape != noise.shape or not 0 <= strength <= 2:
        raise ValueError("Invalid dye fluctuations")
    fixed, transform = _transform(pitch)
    amplitude = amount * (strength * gain())
    log_t = np.concatenate((amount + amplitude * noise, amplitude**2), axis=-1) @ transform
    log_t += fixed
    np.minimum(log_t, 0., out=log_t)
    return np.exp(log_t, out=log_t)


def _copy(target, y, strip):
    if target is not None:
        target[y:y+len(strip)] = strip


def _view(strips, shape, pitch, origin, grain, seed, view, backlight, master=None):
    """Convert each strip of developed dye to 401-band transmission, then sRGB."""
    if not 0 <= grain <= 2 or not all(isinstance(v, (int, np.integer)) and v >= 0 for v in origin):
        raise ValueError("Invalid texture or origin")
    weights = optics.slide().observer(view, backlight)
    out = np.empty(shape, np.float32)
    for y, amount in strips:
        if not np.isfinite(amount).all() or np.any(amount < 0):
            raise ValueError("Invalid dye amounts")
        _copy(master, y, amount)
        if grain:
            field = texture.fields(amount.shape, pitch, seed=seed, origin=(origin[0]+y, origin[1]))
            noise = field.reshape(-1, 3)
        flat = amount.reshape(-1, 3)
        dst = out[y:y+len(amount)].reshape(-1, 3)
        for start in range(0, len(flat), 4096):
            s = slice(start, start+4096)
            t = transmit(flat[s], pitch, noise[s] if grain else None, grain)
            dst[s] = r2.screen(t @ weights)
    return out


def _shape(data):
    if data.ndim != 3 or data.shape[-1] != 3 or min(data.shape) < 1:
        raise ValueError("Expected nonempty H × W × 3 data")
    return data.shape


def render(rgb, *, view="lightbox", gate_mm=36., full_width=None, origin=(0, 0),
           grain=1., diffusion=1., seed=137, ev=0., camera=None, illuminant=None,
           backlight=None, gray_h=film.GRAY_H, master=None, latent=None):
    """Optionally record layer exposure and/or developed dye before viewing."""
    shape = _shape(rgb)
    h, w = shape[:2]
    width = max(h, w) if full_width is None else full_width
    if (len(origin) != 2 or max(origin[0]+h, origin[1]+w) > width or diffusion not in (0, 1)):
        raise ValueError("Invalid E100 crop or diffusion")
    for output, dtype in [(master, np.float64), (latent, np.float32)]:
        if output is not None and (output.shape != shape or output.dtype != dtype):
            raise ValueError("Wrong E100 output dimensions or precision")
    pitch = spatial.pitch_um(width, gate_mm)
    margin(width, gate_mm)
    project = r2.exposure_function(camera, illuminant)
    slide = optics.slide()

    def develop():
        for y, values in r2._strips(rgb, project, pitch, diffusion):
            _copy(latent, y, values)
            yield y, slide.develop(film.exposures(values, ev, gray_h))

    return _view(develop(), shape, pitch, origin, grain, seed, view, backlight, master)


def replay(data, *, from_layers=False, ev=0., gray_h=film.GRAY_H, backlight=None,
           view="lightbox", grain=1., seed=137, gate_mm=36.):
    """Bracket a stored exposure or reilluminate the developed full-frame slide."""
    shape = _shape(data)
    if from_layers:
        if data.dtype != np.float32:
            raise ValueError("Layer exposure needs float32")
    elif ev != 0 or gray_h != film.GRAY_H or data.dtype != np.float64:
        raise ValueError("Expected a float64 dye master at its original exposure")
    pitch = spatial.pitch_um(max(shape[:2]), gate_mm)
    margin(max(shape[:2]), gate_mm)

    def strips():
        step = max(64, 1800000 // shape[1])
        for y in range(0, shape[0], step):
            tile = data[y:y+step]
            yield y, optics.slide().develop(film.exposures(tile, ev, gray_h)) if from_layers else tile

    return _view(strips(), shape, pitch, (0, 0), grain, seed, view, backlight)
