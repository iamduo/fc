"""Estimate E100 exposure for daylight RAWs with a second spectral hypothesis.

An outdoor blue pixel might be a colored surface, or the radiance of a cooler
sky illuminating a neutral surface. RGB cannot distinguish them in general.
Keep the material estimate and average the two in stops near the daylight
locus. Nothing in this calculation uses the location of a pixel or a photo.
"""
from dataclasses import dataclass
from functools import lru_cache

import numpy as np

from research.e100 import camera, spectral as spec


@dataclass(frozen=True)
class Daylight:
    material: camera.Fit
    axes: np.ndarray
    locus: np.ndarray
    bias: np.ndarray

    def correction(self, uv):
        """Three corrections in stops from two camera channel ratios."""
        if not len(self.locus):
            return np.zeros((len(uv), 3))
        along, across = (uv @ self.axes).T
        x, y = self.locus.T
        # Allow modest departure from the locus. The perpendicular width
        # includes a neutral tolerance and grows with chroma. Ease out above
        # 25,000 K. On the warm side the correction is identically zero.
        perpendicular = across - np.interp(along, x, y)
        beyond = np.maximum(along - x[-1], 0.)
        variance = .05**2 + (.20 * np.clip(along, 0., x[-1]))**2
        weight = .5 * np.exp(-.5 * (perpendicular**2 / variance + (beyond / .30)**2))
        delta = np.column_stack([np.interp(along, x, z) for z in self.bias.T])
        return weight[:, None] * delta

    def predict(self, rgb):
        rgb = np.asarray(rgb, dtype=np.float64)
        result = self.material.predict(rgb)
        # A clipped or missing channel cannot establish a daylight match.
        valid = np.all(rgb > 0., axis=1)
        color = camera.log_ratios(rgb[valid])
        result[valid] *= np.exp2(self.correction(color))
        return result


def fit(sensor, kelvin, *, reference=None):
    """Test up to 32 progressively cooler CIE D spectra against the assumed white.

    Supply a named CIE daylight spectrum for a standard-white control. The
    default uses the same continuous daylight model as the RAW white estimate.
    """
    if not np.isfinite(kelvin) or not 4000 <= kelvin <= 25000:
        raise ValueError("Expected a daylight temperature from 4000 to 25000 K")
    white = spec.lamp(float(kelvin)) if reference is None else spec.light(reference)
    material = camera.fit(sensor, white)
    if kelvin == 25000:
        return Daylight(material, np.eye(2), np.empty((0, 2)), np.empty((0, 3)))
    # Avoid over-sampling quantized daylight coefficients near 25,000 K.
    count = min(32, max(1, int((1.e6 / kelvin - 40.) * 10)))
    temperatures = 1.e6 / np.linspace(1.e6 / kelvin, 40., count + 1)[1:]
    spectra = np.vstack([white, *(spec.lamp(float(t)) for t in temperatures)])
    signals = spectra @ sensor
    rgb = signals / signals[0]
    uv = camera.log_ratios(rgb)
    length = np.linalg.norm(uv[-1])
    if not np.isfinite(length):
        raise ValueError("Invalid response to the daylight sequence")
    if length < 1.e-10:
        return Daylight(material, np.eye(2), np.empty((0, 2)), np.empty((0, 3)))
    dx, dy = uv[-1] / length
    axes = np.array([[dx, -dy], [dy, dx]])
    locus = uv @ axes
    # Colour rounds the daylight basis coefficients. Near the upper endpoint
    # neighboring temperatures can yield the very same spectrum. Keep only
    # strictly advancing knots. Reject a genuinely different reference white.
    if not np.all(np.isfinite(locus)) or np.any(np.diff(locus[:, 0]) < -1.e-5):
        raise ValueError("Unusable daylight locus for this camera and white")
    keep = np.r_[True, np.diff(np.maximum.accumulate(locus[:, 0])) > 0.]
    # Exposure for a radiance spectrum uses its own power, without a second lamp.
    bias = np.log2((spectra @ spec.film_weights()) / material.predict(rgb))
    bias[0] = 0.
    return Daylight(material, axes, locus[keep], bias[keep])


@lru_cache(maxsize=12)
def calibrated(key, kelvin):
    return fit(spec.sensor_weights(key), kelvin)
