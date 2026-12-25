"""Independent E100 small-signal contrast and visual granularity for research proofs.

Kodak E-4000 p. 3 gives three MTF curves and ONE granularity point. We assume
separable nonnegative exposure spread and stationary monochrome log-density
noise with a 1.5 µm Gaussian cloud. Kernel shape, tails and spatial covariance
are modeling assumptions. No measured color-grain or halo profile is implied.
"""
from functools import lru_cache
import hashlib
import io
from pathlib import Path

import numpy as np
from scipy.ndimage import correlate1d
from scipy.optimize import nnls
from scipy.signal import correlate
from scipy.special import ndtr, ndtri

MTF = Path(".work/cameras/e100_mtf.csv")
MTF_SHA256 = "9f32ac75d4c9d24fd238977afd8d6de14b900814bd3f5efddd99e9d4c06b8441"


def pitch_um(long_edge, gate_mm=36):
    if not (long_edge > 0 and gate_mm > 0):
        raise ValueError("Positive image width and gate required")
    return 1000. * gate_mm / long_edge


def margin(pitch):
    """Pad source stripes by this many pixels per side before spread, then trim."""
    if not np.isfinite(pitch) or pitch < .5:
        raise ValueError("Expected pixel pitch >= 0.5 µm")
    return int(np.ceil(72 / pitch))


def chart():
    data = MTF.read_bytes()
    if hashlib.sha256(data).hexdigest() != MTF_SHA256:
        raise ValueError("Unexpected E100 MTF. Rebuild with research.e100_mtf_chart")
    return np.loadtxt(io.BytesIO(data), delimiter=",", skiprows=1)


def _fit(pitch, table):
    # Fit the *sampled* response up to Nyquist. Monotonically decreasing symmetric
    # taps are a nonnegative sum of box functions. DC is fixed to 1 at the center.
    offsets = pitch * np.arange(1, margin(pitch) + 1)
    f = np.linspace(0., 500. / pitch, 384)
    basis = np.cumsum(2 - 2 * np.cos(2 * np.pi * f[:, None] * offsets / 1000), axis=1)
    freq = table[:, 0]
    tail = f > freq[-1]
    weights = np.where(tail, .7, 1.) / np.sqrt(np.maximum(f, 20))
    kernels = []
    for response in table[:, 1:].T:
        target = np.interp(f, np.r_[0., freq], np.r_[1., response])
        # Extrapolate above the last chart sample with a Gaussian in frequency.
        decay = np.log(response[-1] / np.interp(65, freq, response)) / (freq[-1]**2 - 65**2)
        target[tail] = response[-1] * np.exp(decay * (f[tail]**2 - freq[-1]**2))
        delta, _ = nnls(basis * weights[:, None], (1 - target) * weights)
        side = np.cumsum(delta[::-1])[::-1]
        center = 1 - 2 * side.sum()
        if center < 0:
            raise ValueError("Invalid MTF kernel")
        kernels.append(np.r_[side[::-1], center, side])
    return tuple(kernels)


@lru_cache(maxsize=16)
def kernels(pitch):
    return _fit(pitch, chart())


def spread(exposure, pitch):
    """Apply the MTF once, in linear layer exposure before the characteristic curves."""
    if exposure.ndim != 3 or exposure.shape[2] != 3:
        raise ValueError("Expected H × W × 3 layer exposures")
    result = np.empty(exposure.shape, np.float32)
    for i, taps in enumerate(kernels(pitch)):
        row = correlate1d(exposure[..., i], taps, axis=1, output=np.float32)
        correlate1d(row, taps, axis=0, output=result[..., i])
    return result


def _aperture(pitch):
    # Area-weighted 48 µm diameter readout using subpixel quadrature.
    radius = 24. / pitch
    n = int(np.ceil(radius))
    samples = np.arange(-n, n + 1)[:, None] + (np.arange(16) + .5) / 16 - .5
    inside = (samples.ravel()[:, None]**2 + samples.ravel()**2) <= radius**2
    area = inside.reshape(len(samples), 16, len(samples), 16).mean(axis=(1, 3))
    return area / area.sum()


@lru_cache(maxsize=16)
def _grain_model(pitch):
    margin(pitch)
    sigma = 1.5 / pitch
    r = int(np.ceil(4 * sigma))
    taps = np.diff(ndtr((np.arange(-r, r + 2) - .5) / sigma))
    taps /= taps.sum()
    if pitch <= 12:
        # Set the RMS of the *aperture average*, not each pixel, to 0.008.
        # Variance after two filters is the squared length of their convolution.
        aperture = _aperture(pitch)
        # Preserve the cloud tails outside the measurement disk.
        combined = correlate(aperture, np.outer(taps, taps), mode="full")
        scale = .008 / np.linalg.norm(combined)
    else:
        # At low resolutions a circular measurement spans only a few pixels.
        # Approximate the density RMS by inverse square root of sampled area.
        scale = .008 * np.sqrt(np.pi) * 24 / pitch
    variance = scale**2 * (taps @ taps)**2
    # Correct the lognormal mean so flat-field transmission stays constant.
    return taps, np.float32(scale), np.float32(.5 * np.log(10.) * variance)


@lru_cache(maxsize=1)
def _normal():
    return ndtri((np.arange(65536) + .5) / 65536).astype(np.float32)


def granularity(shape, pitch, *, seed=137, origin=(0, 0)):
    """H×W additive visual density. Apply 10**(-noise) to linear light before gamut mapping.

    origin is the top-left (y,x) in the full frame. No caller padding is needed.
    A Philox block has four 64-bit words, yielding 16 indexed normal deviates.
    """
    h, w = shape[:2]
    y, x = origin
    taps, scale, bias = _grain_model(pitch)
    r = len(taps) // 2
    noise = np.empty((h + 2 * r, w + 2 * r), np.float32)
    start, skip = divmod(int(x) - r + 2**31, 16)
    count = (skip + noise.shape[1] + 3) // 4
    lut = _normal()
    for row, destination in enumerate(noise):
        counter = ((int(y) + row - r + 2**31) << 64) + start
        words = np.random.Philox(key=seed, counter=counter).random_raw(count)
        indices = words.astype("<u8", copy=False).view("<u2")
        destination[:] = lut[indices[skip:skip + len(destination)]]
    field = correlate1d(noise, taps, axis=1)
    field = correlate1d(field, taps, axis=0)
    out = field[r:r + h, r:r + w] * scale
    out += bias
    return out
