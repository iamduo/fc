"""Intrinsic sharpness of the 5219 proxy. Keep wide backing scatter separate."""
from functools import lru_cache

import numpy as np
from scipy.ndimage import convolve1d
from scipy.optimize import brentq, least_squares
from scipy.signal import oaconvolve

from .source import records


def targets():
    # The 3/26 Kodak H-1-5219 chart p.3 labels the traces at 80 cycles/mm:
    # R ~.38, G ~.29, B ~.16. This one input runs BGR, unlike its dye tables.
    return [np.array(sorted(points.items())).T for points in reversed(records("5219.txt")["mtf"])]


def model(frequency, params):
    core, skirt, mix, amount, radius = params

    def gaussian(sigma):
        return np.exp(-2 * (np.pi * frequency * sigma / 1000)**2)

    blur = mix * gaussian(core) + (1 - mix) * gaussian(skirt)
    return blur * (1 + amount * (1 - gaussian(radius)))


@lru_cache(maxsize=2)
def fit(*, alternating=False):
    """Fit a positive core and skirt plus development adjacency, all in µm."""
    rows = []
    for freq, measured in targets():
        step = 2 if alternating else 1
        solution = least_squares(
            lambda p: (model(freq, p) - measured)[::step], [3., 8., .5, .1, 22.],
            bounds=([.5, 3., 0., 0., 5.], [6., 22., 1., .4, 100.]), gtol=1.e-11)
        if not solution.success:
            raise ValueError("Cannot reproduce the proxy MTF fit")
        rows.append(solution.x)
    return np.asarray(rows)


@lru_cache(maxsize=96)
def kernel(sigma):
    """Match the second moment even when sampling a subpixel spread."""
    radius = max(1, int(np.ceil(4.25 * sigma)))
    offsets = np.arange(-radius, radius + 1, dtype=float)**2

    def weights(width):
        w = np.exp(-.5 * offsets / width**2)
        return w / w.sum()

    width = brentq(lambda w: weights(w) @ offsets - sigma**2, .001, max(1., 1.1 * sigma))
    return weights(width)


def smooth(x, sigma):
    if sigma < .001:
        return x
    k = kernel(sigma)
    if len(k) <= 65:
        return convolve1d(convolve1d(x, k, axis=1), k, axis=0)
    # A wide, low-gain adjacency term on a high-resolution scan.
    r = len(k) // 2
    filt = k.astype(x.dtype)
    y = oaconvolve(np.pad(x, ((0, 0), (r, r)), mode="symmetric"), filt[None], mode="valid", axes=1)
    return oaconvolve(np.pad(y, ((r, r), (0, 0)), mode="symmetric"), filt[:, None], mode="valid", axes=0)


def spread(field, pitch, amount):
    if amount:
        for c, (a, b, core, _, _) in enumerate(fit()):
            x = field[..., c]
            scale = np.sqrt(amount) / pitch
            x[:] = core * smooth(x, a*scale) + (1-core) * smooth(x, b*scale)
    return field


def adjacency(loads, maximum, pitch, amount):
    """Bound inhibition by the available local dye and unexposed headroom."""
    if amount:
        for c, (_, _, _, gain, size) in enumerate(fit()):
            x = loads[..., c]
            delta = gain * (x - smooth(x, size * np.sqrt(amount) / pitch))
            bound = np.maximum(np.minimum(np.where(delta < 0, x, maximum[c] - x), .20), 1.e-10)
            x += bound * np.tanh(delta / bound)
    return loads


def support(pitch, amount):
    if not amount:
        return 0
    return max(sum(len(kernel(v*np.sqrt(amount)/pitch))//2 for v in (b, size))
               for _, b, _, _, size in fit())
