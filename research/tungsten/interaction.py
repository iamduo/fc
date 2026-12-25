"""R3 interimage development. See the independent synthetic fit in design.py.

A layer develops more when its neighbors would have produced less inhibitor
than on the neutral wedge. Work in equivalent log-exposure units so that the
original toe and shoulder still bound each dye. No effect on the neutral axis.
"""
from functools import lru_cache

import numpy as np

from . import aperture, chemistry as chem

# Log10 H per unit of neighboring dye. A model assumption, not measured 800T.
INHIBITION = np.array([[0., .11171, .07107],
                       [.40199, 0., 1.04898],
                       [0., 0., 0.]])


def effective(h, k=INHIBITION):
    film = chem.film()
    h = np.clip(h, film.h[0], film.h[-1])
    same = film.develop(h[..., :, None] * np.ones(3))
    delta = same - film.develop(h)[..., None, :]
    return h + (delta * k).sum(-1)


@lru_cache(maxsize=1)
def inverse():
    film = chem.film()
    if np.any(np.diff(film.lut, axis=0) <= 0):
        raise ValueError("Need invertible dye curves for R3")
    # Compose the inverse and neutral contribution once per dye.
    h = np.linspace(film.h[0], film.h[-1], len(film.lut))
    return h[:, None] + film.lut @ INHIBITION.T


def interact(loads):
    """Input is the ungranulated CMY after short-range development adjacency."""
    film = chem.film()
    lut = inverse()
    step = max(1, 256_000 // loads.shape[1])
    for i in range(0, len(loads), step):
        band = loads[i:i+step]
        equivalent = np.stack([np.interp(band[..., c], film.lut[:, c], lut[:, c])
                               for c in range(3)], axis=-1)
        band[:] = film.develop(equivalent - band @ INHIBITION.T)
    return loads


def granulate(loads, pitch, seed, amount, origin=(0, 0)):
    return aperture.granulate(interact(loads), pitch, seed, amount, origin)
