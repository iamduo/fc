"""Density-dependent dye clouds with a 48 µm diffuse granularity reference.

The two spatial scales and common fractions are hypotheses. The RMS curves
are a 5219 proxy. They constrain fluctuations over a circular micro-aperture,
not the amplitude of a white-noise overlay on a scan.
"""
from functools import lru_cache

import numpy as np
from scipy.integrate import quad
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import convolve1d
from scipy.special import erfc, ndtri

from . import chemistry as chem
from .source import records

# Cloud sigma (µm), fraction of aperture variance, shared fraction.
CLOUDS = ((2.15, .62, .36), (5.25, .38, .86))
# Allow variation in developed fog below *average* D-min. Together the
# remaining base and the fog still reproduce the complete measured minimum.
FOG = np.array([.085, .12, .255])
RADIUS = 24.


def rms(densities):
    """Follow Kodak's instructions via the *companion* density graph."""
    source = records("5219.txt")
    result = np.empty_like(densities, dtype=float)
    for c, (curve, noise) in enumerate(zip(source["rms_density"], source["rms_curve"], strict=True)):
        h, d = np.asarray(sorted(curve.items())).T
        relative = np.interp(densities[..., c], np.maximum.accumulate(d), h)
        result[..., c] = chem.trace(noise, at=relative)
    return result


def correlations(shared):
    return shared + (1 - shared) * np.eye(3)


def scales(j, target, corr):
    """Invert the three measured variances including dye overlap and correlation."""
    s = target / np.diagonal(j, axis1=1, axis2=2)
    for _ in range(10):
        weighted = j * s[:, None, :]
        cov = weighted @ corr
        residual = np.sum(weighted * cov, axis=2) - target**2
        if np.max(abs(residual)) < 1.e-12:
            return s
        s -= np.linalg.solve(2 * cov * j, residual[..., None])[..., 0]
        if s.min() <= 0:
            break
    raise ValueError("Cannot reproduce the reference granularity with these correlations")


@lru_cache(maxsize=1)
def calibration():
    mat = chem.film()
    h = np.linspace(*mat.h[[0, -1]], 513)
    loads = mat.develop(np.repeat(h[:, None], 3, axis=1))
    t = 10.**-(loads @ mat.dye)
    j = chem.jacobian(t, mat.dye, mat.weighted)
    corr = correlations(sum(fraction * shared for _, fraction, shared in CLOUDS))
    target = rms(-np.log10(t @ mat.weighted))
    return loads, scales(j, target, corr), j, t


@lru_cache(maxsize=2)
def disk_sigma(sigma):
    """Std of a unit-power Gaussian cloud field integrated over a circular aperture.

    Integrate its autocovariance against the area of overlap of two disks.
    """
    area = np.pi * RADIUS**2

    def integrand(distance):
        z = distance / (2*RADIUS)
        overlap = 2 * RADIUS**2 * (np.arccos(z) - z*np.sqrt(1-z*z))
        return distance * np.exp(-.25 * (distance/sigma)**2) * overlap / (2*sigma**2 * area**2)

    return np.sqrt(quad(integrand, 0., 2*RADIUS, epsabs=1.e-13)[0])


@lru_cache(maxsize=32)
def taps(sigma, pitch):
    """Spectral factor of the exact Gaussian covariance of square pixel integrals."""
    r = sigma / pitch
    n = max(12, int(np.ceil(10*r)) + 2)
    u = np.arange(n + 2) / (2*r)
    # Second difference integrates once over each of the two pixels. At
    # lag zero the removed asymptotic |x| contributes one unit impulse.
    v = r * (np.exp(-u*u) / np.sqrt(np.pi) - u * erfc(u))
    cov = np.zeros(n * 8)
    cov[0] = 1 + 2 * (v[1] - v[0])
    cov[1:n+1] = np.diff(v, n=2)
    cov[-n:] = cov[1:n+1][::-1]
    factor = np.fft.irfft(np.sqrt(np.maximum(np.fft.rfft(cov).real, 0.)))
    k = np.roll(factor, n)[:2*n+1]
    return k / k.sum()


def gain(sigma, pitch):
    k = taps(sigma, pitch)
    return (k @ k) / (pitch * disk_sigma(sigma))


@lru_cache(maxsize=16)
def tables(pitch):
    """Dye std and second-order mean transmission correction at this pitch."""
    mat = chem.film()
    loads, scale, j, t = calibration()
    # Different scales contribute differently at the scan pixel and the aperture.
    covariance = sum(f * gain(s, pitch)**2 * correlations(rho) for s, f, rho in CLOUDS)
    std = np.sqrt(covariance[0, 0])
    local = scale[:, None, :] * covariance * scale[:, :, None]
    variance = ((local @ mat.dye) * mat.dye).sum(axis=1)
    offset = .5 * np.log(10.) * ((variance * t) @ mat.weighted) / (t @ mat.weighted)
    compensation = np.linalg.solve(j, offset[..., None])[..., 0]
    return loads, scale, std, compensation


def normal(shape, origin, seed, stream):
    """Random-access Philox samples, four independent marks per film pixel."""
    rows, cols = shape
    y, x = origin
    # A separate counter interval per row also covers negative guard pixels.
    x += 2**30
    y += 2**30
    out = np.empty((rows, cols, 4), dtype=np.float32)
    offset = (x % 2) * 4
    count = 4 * cols
    for line in range(rows):
        counter = ((y + line) << 32) + x//2
        bitgen = np.random.Philox([seed, stream], counter=counter)
        bits = bitgen.random_raw((count + offset)//2).view(np.uint32)[offset:]
        out[line] = (bits.reshape(-1, 4) >> 9).astype(np.float32)
    out += .5
    out *= 2.**-23
    return ndtri(out, out=out)


def clouds(shape, pitch, origin, seed):
    """One shared and three independent components on each spatial scale."""
    rows, cols = shape
    field = np.zeros((rows, cols, 3), dtype=np.float32)
    for i, (sigma, fraction, rho) in enumerate(CLOUDS):
        k = taps(sigma, pitch)
        pad = len(k) // 2
        noise = normal((rows+2*pad, cols+2*pad), (origin[0]-pad, origin[1]-pad), seed, i)
        convolve1d(noise, k, axis=1, output=noise)
        convolve1d(noise, k, axis=0, output=noise)
        compact = noise[pad:pad+rows, pad:pad+cols]
        factor = np.sqrt(fraction) / (pitch * disk_sigma(sigma))
        field += compact[..., :3] * np.float32(factor * np.sqrt(1 - rho))
        field += compact[..., 3:] * np.float32(factor * np.sqrt(rho))
    return field


def granulate(loads, pitch, seed, amount, origin=(0, 0)):
    """Perturb dyes *before* light passes through the developed negative."""
    if amount == 0:
        return loads
    axis, scale, std, correction = tables(pitch)
    height, width = loads.shape[:2]
    step = max(32, 512_000 // width)
    for start in range(0, height, step):
        band = loads[start:start+step]
        noise = clouds(band.shape[:2], pitch, (origin[0]+start, origin[1]), seed)
        for c in range(3):
            x = band[..., c]
            z = noise[..., c] / np.float32(std)
            strength = np.interp(x, axis[:, c], scale[:, c]) * (std * amount)
            shift = np.interp(x, axis[:, c], correction[:, c]) * amount**2
            # Sparse development skews toward denser clusters. This centered
            # quadratic mark retains unit variance for a standard normal input.
            skew = np.clip(.27 * strength / (x + FOG[c]), .035, .30)
            draw = (z + skew * (z*z - 1)) / np.sqrt(1 + 2 * skew**2)
            x[:] = np.maximum(x + shift + strength * draw, -FOG[c])
    return loads
