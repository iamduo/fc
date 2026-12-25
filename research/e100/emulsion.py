"""R5 E100 diffuse visual granularity on a physical film plane.

The magnitude at D=1 is an E100 measurement. Shape vs density is transferred
from the related 5294/7294 coating. Cloud sizes, coupling and the latent cells
are estimates. No stored image, scanner noise or rendered color enters here.
"""
from functools import lru_cache
import hashlib
import io

import numpy as np
from scipy.ndimage import correlate1d
from scipy.optimize import isotonic_regression
from scipy.signal import correlate
from scipy.sparse import csr_matrix
from scipy.special import ndtr

from research import e100_spatial as spatial
from research.e100 import balance, optics, spectral as spec

LN10 = np.log(10.)
TREND = spec.charts.PATH.parent / "5294_grain.csv"
DIGEST = "bc8ae55f066a67ebcd63946e89529e859bb2ccd13b79e7aa85c6b6c58e0f9a06"
# Estimated from color correlations in a published 35 mm E100 scan.
# See scan_check.py. This includes scanner and processing uncertainty.
COUPLING = .1


def verified():
    data = TREND.read_bytes()
    if hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError("Unexpected 5294 relative granularity chart")
    return data


@lru_cache(maxsize=1)
def envelope():
    """Median normalized shape inside the three curves' shared range.

    A unit of dye here means that record's amount at gross visual D=1 in a
    neutral. This maps a channel's own dose to a dimensionless density proxy.
    Use the origin at zero and hold the last value beyond the measured data.
    """
    data = np.loadtxt(io.BytesIO(verified()), delimiter=",", skiprows=1)
    axis = np.arange(2, 27) / 10
    curves = []
    for i in range(3):
        pairs = data[data[:, 0] == i, 2:]
        pairs = pairs[np.argsort(pairs[:, 0], kind="stable")]
        sigma = np.interp(axis, *pairs.T)
        curves.append(sigma / np.interp(1., axis, sigma))
    pooled = isotonic_regression(np.median(curves, axis=0)).x
    return np.r_[0., axis], np.r_[0., pooled]


@lru_cache(maxsize=1)
def reference():
    a = balance.step(1.)
    slide = optics.slide()
    signal = slide.transmittance(a) * balance.visual()
    jac = slide.basis @ signal / signal.sum()
    return a, jac


def amplitude(amount):
    ref = reference()[0]
    return ref * np.interp(amount/ref, *envelope())


@lru_cache(maxsize=1)
def widths():
    """Two Gaussian widths in µm, sharing the zero-frequency power equally.

    Stephenson & Saunders give a two-scale *power* spectrum. A Gaussian
    kernel contributes exp(-(2πfσ)^2) in power. Allow as much extra Gaussian
    spread as each E-4000 layer MTF permits assuming no compensating gain.
    This bounds the fluctuation model. The image MTF is still applied once.
    """
    cloud = .5 * (2 / (9*np.pi))**(1/6) * np.array([6.5, 15.])
    chart = spec.table("e100_mtf.csv")
    k2 = (2*np.pi*chart[:, :1]/1000)**2
    power = np.exp(-k2 * cloud**2).mean(axis=1, keepdims=True)
    limit = -np.log(chart[:, 1:]**2 / power) / k2
    if not np.isfinite(limit).all() or limit.min() < 0:
        raise ValueError("Cloud prior incompatible with measured transfer")
    return np.sqrt(cloud[:, None]**2 + limit.min(axis=0))


def _sampled(offset, sigma, pitch):
    """Autocovariance of Gaussian-filtered white density over square pixels.

    Integrate over both pixel footprints, including the zero-lag case. An
    antiderivative of Φ turns the triangle / Gaussian convolution into one
    centered second difference. Use the decaying tail for distant lags.
    """
    def residual(z):
        t = np.abs(z) / sigma
        return sigma * (np.exp(-.5*t*t)/np.sqrt(2*np.pi) - t * ndtr(-t))

    triangle = np.maximum(0., pitch-np.abs(offset))
    return (triangle + residual(offset-pitch) + residual(offset+pitch)
            - 2*residual(offset)) / pitch**2


def covariances(pitch, rho):
    """Pixel covariance and, where resolved, 48 µm covariance before scaling."""
    spatial.margin(pitch)
    aperture = spatial._aperture(pitch) if pitch <= 12 else np.ones((1, 1))
    overlap = correlate(aperture, aperture, mode="full", method="fft")
    center = len(overlap)//2
    offsets = (np.arange(len(overlap))-center) * pitch
    local, averaged = np.zeros((2, 3, 3))
    for scale in widths():
        for i in range(3):
            for j in range(i+1):
                axis = _sampled(offsets, np.hypot(scale[i], scale[j]), pitch)
                weight = .5 * (1. if i == j else rho)
                for dest, value in ((local, axis[center]**2), (averaged, axis @ overlap @ axis)):
                    dest[i, j] += weight * value
                    dest[j, i] = dest[i, j]
    return local, averaged


@lru_cache(maxsize=16)
def model(pitch):
    pixel, meter = covariances(pitch, COUPLING)
    ref, slope = reference()
    response = slope * ref
    # A coarse thumbnail cannot resolve the circular instrument. Use the
    # fine-grid, large-area calibration in that case, never 8 per pixel.
    if pitch > 12:
        _, meter = covariances(1., COUPLING)
    gain = .008 / np.sqrt(response @ meter @ response)
    return gain, pixel * gain**2


@lru_cache(maxsize=1)
def _deviates():
    # Three-point normal quadrature rounded to a 16-bit uniform draw. Zero
    # represents an inactive cell. Unit variance, fourth moment within 1e-4
    # of three. Unlike an RGB pixel, a cell contributes to many neighbors.
    active = round(65536/6)
    table = np.zeros(65536, np.float32)
    table[:active] = -(32768/active)**.5
    table[-active:] = -table[0]
    return table


def _draw(shape, position, seed, stream):
    """One 64-bit word per physical cell. Addressed directly, no tile seams."""
    y, x = position
    start, skip = divmod(int(x) + 2**31, 4)
    key = int(seed) + (stream << 64)
    out = np.empty(shape, dtype="<u8")
    for row, data in enumerate(out):
        counter = ((int(y)+row+2**31) << 64) + start
        data[:] = np.random.Philox(key=key, counter=counter).random_raw(skip+len(data))[skip:]
    return out.view("<u2").reshape(*shape, 4)


def _spans(origin, size, pitch, cell, sigma):
    """The same cell locations for all dyes in one plane, through 5.5σ."""
    edges = (origin + np.arange(size+1, dtype=float)) * pitch
    radius = int(np.ceil((.5*pitch + 5.5*sigma)/cell))
    center = np.floor((edges[:-1]+.5*pitch)/cell).astype(np.int64)
    index = center[:, None] + np.arange(-radius, radius+1)
    return edges, index, int(index[0, 0]), int(index[-1, -1] - index[0, 0] + 1)


def _integrator(span, cell, sigma):
    edges, index, first, count = span
    locations = (index + .5) * cell
    mass = ndtr((edges[1:, None]-locations)/sigma) - ndtr((edges[:-1, None]-locations)/sigma)
    mass /= mass.sum(axis=1, keepdims=True)
    pointers = np.arange(0, index.size+1, index.shape[1])
    return csr_matrix((mass.astype(np.float32).ravel(), (index-first).ravel(), pointers),
                      shape=(len(mass), count))


def _plane(shape, origin, pitch, cell, scale, seed, stream):
    y, x = [_spans(start, n, pitch, cell, max(scale)) for start, n in zip(origin, shape, strict=True)]
    words = _draw((y[3], x[3]), (y[2], x[2]), seed, stream)
    table = _deviates()
    shared = table[words[:, :, 3]] * np.float32(np.sqrt(COUPLING))
    for i, sigma in enumerate(scale):
        raw = table[words[:, :, i]]
        raw *= np.float32(np.sqrt(1-COUPLING))
        raw += shared
        # Integrate the Gaussian over each pixel edge, not at its center.
        rows = _integrator(y, cell, sigma) @ raw
        result = _integrator(x, cell, sigma) @ rows.T
        # Unit white power per square µm. Half the power belongs to this plane.
        yield result.T * np.float32(1/(cell * np.sqrt(2.)))


def _coarse(shape, origin, pitch, seed):
    """For unresolved grains, factor the pixel covariance on the output grid.

    Approximate the two physical planes with short separable Gaussian random
    fields. This preserves the per-dye sampled power, not the phase of a
    finer render. For comparisons always reduce the native proof instead.
    """
    h, w = shape
    radius = 12
    n = 2 * radius + 1
    offsets = np.fft.fftfreq(n) * n * pitch
    output = np.zeros((h, w, 3), np.float32)
    start = (origin[0]-radius, origin[1]-radius)
    for order, scale in enumerate(widths()):
        draw = _draw((h+2*radius, w+2*radius), start, seed, order+3)
        z = spatial._normal()[draw]
        shared = z[..., 3] * np.float32(np.sqrt(COUPLING))
        for i, sigma in enumerate(scale):
            axis = _sampled(offsets, sigma * np.sqrt(2.), pitch)
            power = np.maximum(0., np.fft.rfft(axis).real)
            taps = np.fft.fftshift(np.fft.irfft(np.sqrt(power), n=n))
            noise = z[..., i] * np.float32(np.sqrt(1-COUPLING)) + shared
            row = correlate1d(noise, taps, axis=1)
            plane = correlate1d(row, taps, axis=0)
            output[..., i] += plane[radius:radius+h, radius:radius+w]
    return output * np.float32(model(pitch)[0] / np.sqrt(2.))


def fields(shape, pitch, *, seed=137, origin=(0, 0)):
    """Fractional density fluctuations, deterministic for a fixed emulsion."""
    if (not isinstance(seed, (int, np.integer)) or not 0 <= seed < 2**64
            or len(origin) != 2 or not all(isinstance(i, (int, np.integer)) and i >= 0 for i in origin)):
        raise ValueError("Invalid E100 seed or crop origin")
    gain, _ = model(pitch)
    h, w = shape[:2]
    if pitch > 12:
        return _coarse((h, w), origin, pitch, seed)
    output = np.zeros((h, w, 3), np.float32)
    for order, (spacing, scale) in enumerate(zip((2., 4.), widths(), strict=True)):
        # Bound the temporary fine lattice even at the widest film gates.
        block = max(1, int(4_000_000 / (w*(pitch/spacing)**2)))
        for y in range(0, h, block):
            part = output[y:y+block]
            start = (origin[0]+y, origin[1])
            for i, layer in enumerate(_plane(part.shape[:2], start, pitch, spacing, scale, seed, order+1)):
                part[..., i] += layer
    output *= np.float32(gain)
    return output


@lru_cache(maxsize=16)
def _spectral(pitch):
    """Small-signal log transmission correction, including all cross terms."""
    slide = optics.slide()
    log_dye = -LN10 * slide.basis
    covariance = model(pitch)[1]
    i, j = np.triu_indices(3)
    weight = covariance[i, j] * np.where(i == j, -.5, -1.)
    return -LN10 * slide.fixed, np.vstack((log_dye, weight[:, None] * log_dye[i] * log_dye[j]))


def transmit(amount, pitch, noise=None, strength=1.):
    if not 0 <= strength <= 2:
        raise ValueError("Invalid grain strength")
    if noise is None or strength == 0:
        return optics.slide().transmittance(amount)
    if amount.shape != noise.shape:
        raise ValueError("Mismatched dye and granularity arrays")
    fixed, transform = _spectral(pitch)
    amp = amplitude(amount) * strength
    i, j = np.triu_indices(3)
    terms = np.concatenate((np.maximum(0., amount + amp*noise), amp[..., i]*amp[..., j]), axis=-1)
    log_t = terms @ transform
    log_t += fixed
    np.minimum(log_t, 0., out=log_t)
    return np.exp(log_t, out=log_t)
