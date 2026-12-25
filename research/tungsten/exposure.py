"""Recover layer exposure from RGB, or integrate an incident spectrum directly."""
from functools import lru_cache
from io import BytesIO

import numpy as np
from scipy.spatial import ConvexHull

from filmcomputer import spectra
from . import chemistry as chem, halation
from .source import checked

N = 72
GLASS = {"glass.csv": ("a8d25fd2f8fe2e242d0b9c40f973d7dc8f36c05c6e3eada42f2834c9e6678655",
                       "Kodak Wratten 2 Conversion 85 Series via prepare --glass")}


def glass(name):
    if name is None:
        return None
    if name not in ("85", "85B"):
        raise ValueError("Expected 85 or 85B")
    data = np.loadtxt(BytesIO(checked("glass.csv", GLASS)), delimiter=",")
    density = np.interp(chem.NM, data[:, 0], data[:, 1 if name == "85" else 2])
    # Two thirds of a stop of exposure compensation, no white re-normalization.
    return np.exp2(2./3.) * 10.**-density


def vertices():
    i, j = np.triu_indices(N+1)
    j = N - j
    return i, j, np.column_stack((i, j, N-i-j)) / N


@lru_cache(maxsize=1)
def daylight():
    """Nonnegative spectra on a Rec.2020 mesh. Keep the daylight gate's neutral."""
    white = chem.lamp("D55")
    obs = chem.view_weights(white) @ np.linalg.solve(spectra.RGB_TO_XYZ, spectra.SRGB_TO_XYZ).T
    prior = obs.sum(1)
    _, _, rgb = vertices()
    chroma = obs / prior[:, None]
    hull = ConvexHull(chroma[:, :2]).equations
    outside = np.max(rgb[:, :2] @ hull[:, :2].T + hull[:, 2], axis=1) > 0.
    # A handful of pure primaries lie outside the sampled spectral locus.
    rgb[outside] = .99 * rgb[outside] + .01 / 3.
    mass = spectra._entropy(chroma, rgb, prior)
    return (mass / prior) * white


def pack(values):
    i, j, _ = vertices()
    table = np.zeros((N+2, N+2, values.shape[1]))
    table[i, j] = values
    return table


@lru_cache(maxsize=12)
def lookup(amount=1., filter_code=None):
    return pack(daylight() @ halation.weights(amount, glass(filter_code)))


def timing(wb, fraction):
    """One exposure of the paper per frame. Time *before* lens filtration."""
    if not fraction:
        return np.full(3, chem.REFERENCE)
    if wb is None:
        # An already balanced positive has lost the camera neutral. Match
        # the application's 4050 K fallback at the nominal 40% setting.
        target = chem.lamp("T4050") @ halation.weights(0.)
        fraction /= .40
    else:
        neutral = np.asarray(wb, float)
        if neutral.shape != (3,) or not np.all(np.isfinite(neutral) & (neutral > 0)):
            raise ValueError("Expected a positive scene neutral")
        target = sample(neutral[None, :], lookup(0.))[0]
    return chem.REFERENCE + fraction * np.log10(target)


def sample(rgb, table):
    """Barycentric exposure interpolation, homogeneous in linear intensity."""
    power = rgb.sum(axis=1, dtype=float)
    xy = (N / np.maximum(power, 1.e-30))[:, None] * rgb[:, :2]
    ij = xy.astype(np.int32)
    x, y = (xy - ij).T
    i, j = ij.T
    a, b, c = table[i, j+1], table[i+1, j], table[i, j]
    result = c + (b-c) * x[:, None] + (a-c) * y[:, None]
    result += (table[i+1, j+1] + c - a - b) * np.maximum(x+y-1., 0.)[:, None]
    return np.maximum(result * power[:, None], 0.)


def separate(rgb, table, pitch):
    """Average only the long-distance paths, after resolving each pixel's spectrum."""
    height, width = rgb.shape[:2]
    step = halation.grid_step(pitch)
    direct = np.empty((height, width, 3), dtype=np.float32)
    reduced = None
    if table.shape[-1] == 9:
        reduced = np.empty(((height+step-1)//step, (width+step-1)//step, 6), dtype=np.float32)
    band = step * max(1, 192_000 // (width * step))
    for y in range(0, height, band):
        block = np.asarray(rgb[y:y+band])
        if not np.all(np.isfinite(block)) or np.min(block) < 0.:
            raise ValueError("Input must be nonnegative finite linear RGB")
        mixed = sample(block.reshape(-1, 3), table).reshape(len(block), width, -1)
        direct[y:y+band] = mixed[..., :3]
        if reduced is not None:
            paths = np.pad(mixed[..., 3:], ((0, -len(block) % step), (0, -width % step), (0, 0)),
                           mode="symmetric")
            small = paths.reshape(-1, step, paths.shape[1]//step, step, 6).mean(axis=(1, 3))
            reduced[y//step:y//step+len(small)] = small
    return direct, reduced
