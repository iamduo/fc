"""R2 grain calibration through the simulated microdensitometer.

Predict the mean and variance of integrated *transmission*. Quadrature at
one pixel and the first two Gaussian chaos terms propagate spatial covariance
through dye formation and spectral transmission. No random draw, photograph
or display-space residual is used to tune the amplitudes.
"""
from functools import lru_cache

import numpy as np
from numpy.polynomial.hermite_e import hermegauss
from scipy.signal import fftconvolve

from . import chemistry as chem, grain


def aperture(pitch):
    """Area of a disk within each pixel from a one-dimensional chord integral."""
    radius = grain.RADIUS / pitch
    n = int(np.ceil(radius))
    coords = np.arange(-n, n+1)
    # Symmetry at every column. Midpoints avoid double-counting boundaries.
    dx = (np.arange(256) + .5) / 256 - .5
    chord = np.sqrt(np.maximum(radius**2 - (coords[:, None] + dx)**2, 0.))
    bottom = coords[:, None, None] - .5
    area = np.maximum(np.minimum(bottom+1., chord) - np.maximum(bottom, -chord), 0.).mean(2)
    return area / area.sum()


def moments(pitch):
    """Return the local mixing matrix and the disk-weighted lag correlations."""
    disk = aperture(pitch)
    overlap = fftconvolve(disk, disk[::-1, ::-1])
    offsets = np.arange(1-len(disk), len(disk))
    covariance = np.zeros((*overlap.shape, 3, 3))
    for width, fraction, common in grain.CLOUDS:
        k = grain.taps(width, pitch)
        ac = np.correlate(k, k, mode="full")
        axis = np.interp(offsets, np.arange(len(ac)) - len(k) + 1, ac, left=0, right=0)
        spatial = np.outer(axis, axis) / (pitch * grain.disk_sigma(width))**2
        covariance += fraction * spatial[:, :, None, None] * grain.correlations(common)
    local = covariance[len(disk)-1, len(disk)-1]
    mixing = np.linalg.cholesky(local)
    # Work in the same independent, unit-variance basis as the quadrature nodes.
    inverse = np.linalg.inv(mixing)
    lag = (inverse @ covariance @ inverse.T).reshape(-1, 3, 3)
    weight = overlap.ravel()
    first = np.einsum("n,nij->ij", weight, lag)
    second = np.einsum("n,nik,njl->ijkl", weight, lag, lag)
    return mixing, first, second.reshape(9, 9)


def quadrature():
    x, w = hermegauss(5)
    grid = np.indices((5,)*3).reshape(3, -1).T
    z = x[grid]
    weights = w[grid].prod(1) / (2*np.pi)**1.5
    second = (z[:, :, None] * z[:, None, :] - np.eye(3)).reshape(len(grid), 9)
    return z, weights, np.column_stack((z, second)) * weights[:, None]


def develop(mean, std, shift, normal):
    # The same nonlinear mark as R1, now included inside the calibration.
    skew = np.clip(.27 * std / (mean + grain.FOG), .035, .30)
    z = (normal + skew * (normal**2 - 1)) / np.sqrt(1 + 2*skew**2)
    return np.maximum(mean + shift + std * z, -grain.FOG)


def quadratic(a, w):
    return ((a @ w) * a).sum(-1)


@lru_cache(maxsize=12)
def calibration(pitch):
    film = chem.film()
    axis, _, derivative, _ = grain.calibration()
    select = slice(None, None, 4)
    mean = axis[select]
    density = film.read(mean)
    target = grain.rms(density)
    j = derivative[select]
    z, weights, polynomials = quadrature()
    mix, first, second = moments(pitch)
    norm = np.linalg.norm(mix[0])
    marks = (z @ mix.T) / norm
    reconstructed = mix @ first @ mix.T
    std = grain.scales(j, target, reconstructed) * norm
    shift = np.zeros_like(mean)
    for _ in range(24):
        dye = develop(mean[:, None, :], std[:, None, :], shift[:, None, :], marks)
        transmission = np.exp(-chem.LOG10 * (dye @ film.dye)) @ film.weighted
        average = weights @ transmission
        alpha = transmission.swapaxes(1, 2) @ polynomials
        variance = quadratic(alpha[..., :3], first) + .5 * quadratic(alpha[..., 3:], second)
        rms = np.sqrt(variance) / (chem.LOG10 * average)
        error = -np.log10(average) - density
        if np.max(abs(rms/target-1)) < .0005 and np.max(abs(error)) < .00005:
            return mean, std, shift, norm
        std *= np.clip(target / rms, .8, 1.25)
        shift -= np.linalg.solve(j, error[..., None])[..., 0]
    raise RuntimeError("Aperture calibration did not converge")


def granulate(loads, pitch, seed, amount, origin=(0, 0)):
    if amount == 0:
        return loads
    axis, std, shift, norm = calibration(pitch)
    height, width = loads.shape[:2]
    step = max(32, 384_000 // width)
    for start in range(0, height, step):
        band = loads[start:start+step]
        normal = grain.clouds(band.shape[:2], pitch, (origin[0]+start, origin[1]), seed)
        normal /= np.float32(norm)

        def lookup(values):
            return np.stack([np.interp(band[..., c], axis[:, c], values[:, c]) for c in range(3)], -1)

        band[:] = develop(band, lookup(std) * amount, lookup(shift) * amount**2, normal)
    return loads
