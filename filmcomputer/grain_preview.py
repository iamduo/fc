"""Predict proof-window grain contrast during a reduced-size interactive render."""
from dataclasses import replace
from functools import lru_cache
import math

import numpy as np

from . import grain_v2, optics, slides, stocks


@lru_cache(maxsize=128)
def _gain(sigma, gate_mm, source, display):
    # A settled preview downsamples the native render with photo.resize's
    # Lanczos3 filter. Its variance differs from a square pixel's area average.
    # Estimate that variance from the known noise covariance, without decoding
    # the original or altering the resizer used for image detail.
    pitch = gate_mm*1000 / source
    ratio = source/display
    native = grain_v2.kernel(sigma, pitch)
    radius = math.ceil(3*ratio)
    offsets = np.arange(-radius, radius+1)
    period = display // math.gcd(source, display)
    if period <= 24:
        phases = ((np.arange(period)+.5)*ratio-.5) % 1.
    else:
        phases = (np.arange(24)+.5)/24
    energy = 0.
    for phase in phases:
        d = (offsets-phase)/ratio
        taps = np.where(np.abs(d) < 3, np.sinc(d)*np.sinc(d/3), 0.)
        response = np.convolve(native, taps/taps.sum())
        energy += response @ response
    # Each axis contributes the square root of its filter energy to RMS.
    return energy / len(phases) / optics._integrated_rms(sigma, pitch*ratio)


def for_display(recipe, photo):
    """Adjust only the temporary preview. Never save or export this copy."""
    cfg = recipe.settings
    f = cfg.finish
    if not cfg.use_area_grain or not f.grain:
        return recipe
    source = max(photo.info.get('native_width', 0), photo.info.get('native_height', 0))
    display = max(photo.rgb.shape[:2])
    if source <= display:
        return recipe
    sigma = (slides.optic(cfg.stock) if cfg.use_slide_v3 else stocks.optic(cfg.stock)).grain_um
    amount = min(2., f.grain*_gain(sigma, f.gate_mm, source, display))
    return replace(recipe, settings=replace(cfg, finish=replace(f, grain=amount)))
