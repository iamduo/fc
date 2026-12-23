"""Two white references for a single developed transparency."""
from dataclasses import replace
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np

from . import spectra

LAB_SCAN = 'lab_scan'
LIGHTBOX = 'lightbox'
VIEWS = (LIGHTBOX, LAB_SCAN)


def for_view(process, slide_view):
    """Change only the final observer. Keep the film's calibrated offsets."""
    if slide_view == LAB_SCAN:
        return process
    if slide_view != LIGHTBOX or process.paper is not None:
        raise ValueError('Select a slide viewing mode for a transparency')
    # Adapt to the uncovered D50 lamp. The base then attenuates the
    # spectrum once, in addition to the image dyes in material._transmit.
    observer = spectra.observer(spectra._cie()[2], spectra.SRGB_TO_XYZ)
    return replace(process, view=observer * 10.**(-process.film.base[:, None]))


def matrix(process):
    """Project existing linear XYZ lookup results into Lightbox RGB before gamut mapping.

    Both observers integrate the same three matching functions through the
    same base. Only their 3x3 white adaptation differs. Solve for that change
    of basis over all 81 bands, independent of the image or its dye amounts.
    """
    xyz = process.view @ spectra.SRGB_TO_XYZ.T
    rgb = for_view(process, LIGHTBOX).view
    return np.linalg.lstsq(xyz, rgb, rcond=None)[0]


@lru_cache(maxsize=1)
def implementation():
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def model(base, slide_view):
    if slide_view == LAB_SCAN:
        return base
    if slide_view != LIGHTBOX:
        raise ValueError('Unknown slide view')
    return hashlib.sha256((base + implementation() + slide_view).encode()).hexdigest()


def fingerprint(stock, accelerated=False):
    from . import grain_sampling
    return model(grain_sampling.fingerprint(stock, accelerated), LIGHTBOX)
