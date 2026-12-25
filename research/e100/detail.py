"""Fit one symmetric, nonnegative, energy-preserving 2D spread per E100 layer."""
from functools import lru_cache

import numpy as np
from scipy.optimize import nnls
from scipy.signal import fftconvolve

from research import e100_spatial as r1


def margin(pitch):
    if not np.isfinite(pitch) or pitch < .5:
        raise ValueError("Expected a film pitch of at least 0.5 µm")
    return int(np.ceil(150. / pitch))


def _target(f, table):
    limit = table[-1, 0]
    for curve in table[:, 1:].T:
        values = np.interp(f, np.r_[0., table[:, 0]], np.r_[1., curve])
        # Extrapolate the last measured decay only to constrain unresolved taps.
        decay = np.log(curve[-1] / np.interp(65, table[:, 0], curve)) / (limit**2 - 65**2)
        past = f > limit
        values[past] = curve[-1] * np.exp(decay * (f[past]**2 - limit**2))
        yield values


def _basis(radius):
    """Pixel orbits near the center, cumulative circular annuli in the tails.

    Within three pixels allow the axis and diagonal to compensate differently
    for sampling on a square lattice. Outside, positive mixtures of nested disks
    keep the tail radially decreasing. Quarter-pixel bins bound the fit size.
    """
    y, x = np.abs(np.indices((2 * radius + 1,) * 2) - radius)
    d2 = x*x + y*y
    base = (radius + 1)**2
    near = np.maximum(x, y) * (radius + 1) + np.minimum(x, y)
    far = base + np.rint(4 * np.sqrt(d2)).astype(int)
    groups = np.where(d2 <= radius**2, np.where(d2 <= 9, near, far), base + 4 * radius + 1)
    tags, index = np.unique(groups, return_inverse=True)
    boundary = int(np.searchsorted(tags, base))
    sizes = np.bincount(index.ravel())[:-1]  # last bin is outside the disk
    sizes[boundary:] = np.cumsum(sizes[boundary:])
    return index.reshape(d2.shape), boundary, sizes


def fit(pitch, table):
    """Match the measured frequency curve at seven angles up to Nyquist."""
    radius = margin(pitch)
    indices, first, sizes = _basis(radius)
    groups = indices[radius:, radius:].ravel()
    nyquist = 500. / pitch
    freq = np.linspace(0, nyquist, 180)
    if nyquist > table[0, 0]:
        freq = np.r_[freq, np.geomspace(table[0, 0], min(nyquist, table[-1, 0]), 65)]
    angles = np.linspace(0., np.pi / 4, 7)
    offsets = np.arange(radius + 1) * (2 * np.pi * pitch / 1000)
    # Fourier response of a reflection-symmetric 2D PSF, evaluated in one quadrant.
    def axis(project):
        values = np.cos(freq[None, :, None] * project[:, None, None] * offsets)
        values[:, :, 1:] *= 2
        return values

    rows, cols = axis(np.cos(angles)), axis(np.sin(angles))
    response = np.empty((*rows.shape[:2], len(sizes)))
    for i in range(len(angles)):
        for j in range(len(freq)):
            contributions = np.outer(rows[i, j], cols[i, j]).ravel()
            response[i, j] = np.bincount(groups, weights=contributions)[:-1]
    response[:, :, first:] = np.cumsum(response[:, :, first:], axis=-1)
    weights = np.where(freq <= table[-1, 0], 1., .25)
    response *= weights[None, :, None] / sizes
    # Penalize angular variation and enforce unit DC before final normalization.
    delta = response - response.mean(axis=0, keepdims=True)
    design = np.vstack((response.reshape(-1, len(sizes)), 10 * delta.reshape(-1, len(sizes)),
                        np.full((1, len(sizes)), 500.)))
    kernels = []
    for goal in _target(freq, table):
        rhs = np.r_[np.tile(goal * weights, len(angles)), np.zeros(len(freq)*len(angles)), 500.]
        mass, _ = nnls(design, rhs, maxiter=10*len(sizes))
        amplitude = mass / (sizes * mass.sum())
        amplitude[first:] = np.cumsum(amplitude[first:][::-1])[::-1]
        kernel = np.r_[amplitude, 0.][indices]
        kernel.setflags(write=False)
        kernels.append(kernel)
    return tuple(kernels)


@lru_cache(maxsize=12)
def kernels(pitch):
    return fit(pitch, r1.chart())


def spread(exposure, pitch):
    if exposure.ndim != 3 or exposure.shape[-1] != 3:
        raise ValueError("Expected a layer exposure image")
    output = np.empty_like(exposure, dtype=np.float32)
    pad = margin(pitch)
    for i, k in enumerate(kernels(pitch)):
        pixels = np.pad(exposure[..., i], pad, mode="symmetric")
        values = fftconvolve(pixels.astype(float), k, mode="valid")
        output[..., i] = np.maximum(values, 0)
    return output
