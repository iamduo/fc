"""Seeded E100 dye granularity with an aperture and a spectral mean constraint.

E-4000 specifies one point, diffuse visual RMS 8 at D=1 through 48 μm.
The cloud size, independence between dyes and proportional density law
are hypotheses. Do not interpret simulated granules as measured geometry.
"""
from functools import lru_cache

import numpy as np
from scipy.optimize import brentq

from research import e100_spatial as r1
from research.e100 import film, spectral as spec

LN10 = np.log(10.)


def visual():
    """D50 photopic transmission weights, normalized on open gate."""
    return spec.observer_xyz()[:, 1] * spec.lamp("D50")


def neutral_amounts(density):
    """Find the neutral step with the requested gross diffuse visual density."""
    slide = film.slide()
    weights = visual()

    def step(x):
        return slide.develop(np.full(3, 10.**x))

    def residual(x):
        return -np.log10(slide.transmittance(step(x)) @ weights) - density

    return step(brentq(residual, slide.log_h[0], slide.log_h[-1]))


@lru_cache(maxsize=1)
def gain():
    """First-order conversion of unit visual density noise into fractional dye noise."""
    slide = film.slide()
    amounts = neutral_amounts(1.)
    weights = visual() * slide.transmittance(amounts)
    # d(-log10 Y)/d(a_i) is the transmission-weighted mean of dye i.
    slope = (slide.basis @ weights) / weights.sum()
    return float(1 / np.linalg.norm(slope * amounts))


def fields(shape, pitch, *, seed=137, origin=(0, 0)):
    """One centered, crop-stable random field per dye record."""
    if not isinstance(seed, (int, np.integer)) or not 0 <= seed < 2**64:
        raise ValueError("Expected an unsigned 64-bit seed")
    _, _, bias = r1._grain_model(pitch)
    result = np.empty((*shape[:2], 3), np.float32)
    for i in range(3):
        noise = r1.granularity(shape, pitch, seed=(i << 64) + int(seed), origin=origin)
        result[..., i] = noise - bias
    return result


@lru_cache(maxsize=12)
def transform(pitch):
    # The R1 filter supplies the per-pixel variance before the 48 μm aperture.
    _, _, bias = r1._grain_model(pitch)
    variance = 2 * float(bias) / LN10
    b = -LN10 * film.slide().basis
    return np.vstack((b, -.5 * variance * b**2))


def transmit(amounts, pitch, noise, strength=1.):
    """Return T(λ). Correct each wavelength for the lognormal transmission bias.

    With a centered Gaussian z of variance v, E[exp(kz - k²v/2)] = 1. The
    correction is per wavelength to retain both mean luminance and hue.
    """
    if noise is None or strength == 0:
        return film.slide().transmittance(amounts)
    if noise.shape != amounts.shape or not 0 <= strength <= 2:
        raise ValueError("Invalid grain parameters")
    amplitude = amounts * (gain() * strength)
    log_t = np.concatenate((amounts + amplitude * noise, amplitude**2), axis=-1) @ transform(pitch)
    np.minimum(log_t, 0., out=log_t)
    return np.exp(log_t, out=log_t)
