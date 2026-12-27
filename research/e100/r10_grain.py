"""The R5 spatial fields with strength in the actual R8 dye units.

Older grain envelopes referenced a K3-dependent R3 step. Use the D=1
neutral of this coating directly, so the audit files can be absent at render
time. No change to clustering, correlation, envelope shape or random draws.
"""
from functools import lru_cache

import numpy as np
from scipy.ndimage import correlate1d
from scipy.optimize import brentq

from research import e100_spatial as spatial
from research.e100 import balance, emulsion, r6, r7


def visual(log_h):
    """Approximate gross diffuse visual density on the R8 neutral scale."""
    amounts = r7.develop(np.full(3, 10.**log_h))
    return -np.log10(r6.slide().transmittance(amounts) @ balance.visual())


def at_density(density):
    lo, hi = r6.slide().log_h[[0, -1]]
    return brentq(lambda x: visual(x) - density, lo, hi)


@lru_cache(maxsize=1)
def reference():
    slide = r6.slide()
    a = r7.develop(np.full(3, 10.**at_density(1.)))
    signal = slide.transmittance(a) * balance.visual()
    return a, (slide.basis @ signal) / signal.sum()


@lru_cache(maxsize=16)
def model(pitch):
    """Meet Kodak's 8 at a 48 µm aperture. Compensate mean transmission."""
    pixel, meter = emulsion.covariances(pitch, emulsion.COUPLING)
    if pitch > 12.:
        _, meter = emulsion.covariances(1., emulsion.COUPLING)
    ref, slope = reference()
    response = ref * slope
    gain = .008 / np.sqrt(response @ meter @ response)
    dyes = -np.log(10.) * r6.slide().basis
    i, j = np.triu_indices(3)
    weight = pixel[i, j] * np.where(i == j, -.5, -1.)
    return gain, np.vstack((dyes, weight[:, None] * dyes[i] * dyes[j]))


def _coarse(shape, origin, pitch, seed):
    """R5's unresolved-plane approximation without its old gain."""
    h, w = shape
    radius = 12
    n = 2 * radius + 1
    offsets = np.fft.fftfreq(n) * n * pitch
    output = np.zeros((h, w, 3), np.float32)
    start = (origin[0]-radius, origin[1]-radius)
    for order, scale in enumerate(emulsion.widths()):
        draw = emulsion._draw((h+2*radius, w+2*radius), start, seed, order+3)
        z = spatial._normal()[draw]
        shared = z[..., 3] * np.float32(np.sqrt(emulsion.COUPLING))
        for i, sigma in enumerate(scale):
            axis = emulsion._sampled(offsets, sigma * np.sqrt(2.), pitch)
            power = np.maximum(0., np.fft.rfft(axis).real)
            taps = np.fft.fftshift(np.fft.irfft(np.sqrt(power), n=n))
            noise = z[..., i] * np.float32(np.sqrt(1-emulsion.COUPLING)) + shared
            rows = correlate1d(noise, taps, axis=1)
            plane = correlate1d(rows, taps, axis=0)
            output[..., i] += plane[radius:radius+h, radius:radius+w]
    return output * np.float32(1. / np.sqrt(2.))


def fields(shape, pitch, *, seed=137, origin=(0, 0)):
    """Sample the same two physical lattices as R5 before the gain stage."""
    h, w = shape[:2]
    if pitch > 12:
        return _coarse((h, w), origin, pitch, seed)
    output = np.zeros((h, w, 3), np.float32)
    for order, (spacing, scale) in enumerate(zip((2., 4.), emulsion.widths(), strict=True)):
        block = max(1, int(4_000_000 / (w * (pitch/spacing)**2)))
        for y in range(0, h, block):
            part = output[y:y+block]
            start = (origin[0]+y, origin[1])
            for i, plane in enumerate(emulsion._plane(part.shape[:2], start, pitch, spacing,
                                                       scale, seed, order+1)):
                part[..., i] += plane
    return output


def transmit(amount, pitch, noise, strength):
    """Project the perturbations through the original 1 nm E100 dye spectra."""
    if not strength:
        return r6.slide().transmittance(amount)
    gain, coeff = model(pitch)
    ref = reference()[0]
    amp = ref * np.interp(amount / ref, *emulsion.envelope()) * (gain * strength)
    i, j = np.triu_indices(3)
    terms = np.concatenate((np.maximum(0., amount + amp*noise), amp[:, i]*amp[:, j]), axis=1)
    log_t = terms @ coeff
    np.minimum(log_t, 0., out=log_t)
    return np.exp(log_t, out=log_t)
