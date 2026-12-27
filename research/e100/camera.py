"""Exposure-homogeneous camera-to-E100 model conditioned on the light.

The demosaic has already applied the file's white balance. Model that step in
the calibration, then restore the film's response to the specified illuminant.
No neutral balance is applied to the finished slide.
"""
from dataclasses import dataclass
from functools import lru_cache

import colour
import numpy as np
from scipy.spatial import ConvexHull

from research.e100 import natural, spectral as spec


@lru_cache(maxsize=1)
def patches():
    bank = colour.SDS_COLOURCHECKERS["BabelColor Average"]
    samples = np.stack([np.interp(spec.NM, patch.wavelengths, patch.values) for patch in bank.values()])
    samples.setflags(write=False)
    return samples


@lru_cache(maxsize=1)
def materials():
    """Balance each training collection equally regardless of its size."""
    westland = spec.table("westland.csv")
    if westland.shape != (sum(natural.COUNTS), 31) or not np.all((westland > 0) & (westland <= 1)):
        raise ValueError("Unexpected natural spectrum")
    spectra = np.stack([np.interp(spec.NM, np.arange(400, 701, 10), row) for row in westland])
    groups = (patches(), *np.split(spectra, [natural.COUNTS[0]]))
    values = np.vstack(groups)
    weights = np.concatenate([np.full(len(g), 1. / (len(g) * len(groups))) for g in groups])
    values.setflags(write=False)
    weights.setflags(write=False)
    return values, weights


def log_ratios(samples):
    return np.log2(samples[:, (0, 2)] / samples[:, 1:2])


def terms(uv, centers):
    u, v = uv.T
    columns = np.column_stack((u, v, u * u, u * v, v * v))
    if centers is None:
        return columns
    # Smooth local errors around the 24 chart colors. Subtract the response
    # at the origin so a flat reflector reproduces the light exactly.
    scale = -.5 / .40**2
    norm = (centers**2).sum(axis=1)
    sq = (u*u + v*v)[:, None] + norm - 2 * (uv @ centers.T)
    return np.column_stack((columns, np.exp(scale * sq) - np.exp(scale * norm)))


@dataclass(frozen=True)
class Fit:
    coefficients: np.ndarray
    boundary: np.ndarray
    film_white: np.ndarray
    centers: np.ndarray | None

    def predict(self, rgb):
        rgb = np.asarray(rgb, dtype=np.float64)
        if rgb.ndim != 2 or rgb.shape[1] != 3 or not np.all(np.isfinite(rgb)):
            raise ValueError("Expected finite camera triples")
        rgb = np.maximum(rgb, 0.)
        total = rgb.sum(1, keepdims=True)
        safe = np.maximum(rgb, np.maximum(total * 1.e-12, np.finfo(float).tiny))
        uv = log_ratios(safe)
        # Extrapolate smoothly past the convex hull of chart chromaticities.
        # Retain the original intensity and limit log-chroma to 1.5x that hull.
        radius = np.maximum(1., (uv @ self.boundary.T).max(axis=1, keepdims=True))
        uv *= (1. + (radius - 1.) / (2. * radius - 1.)) / radius
        green = total / (1. + np.exp2(uv).sum(axis=1, keepdims=True))
        return green * np.exp2(terms(uv, self.centers) @ self.coefficients) * self.film_white


def fit(sensor, illuminant, *, chart_only=False):
    """Sensor columns already carry integration weights. Keep the chart-only ablation."""
    illum = spec.light(illuminant)
    sensor = np.asarray(sensor, dtype=np.float64)
    if sensor.shape != (len(spec.NM), 3) or not np.isfinite(sensor).all() or np.any(sensor < 0):
        raise ValueError("Invalid camera response")
    c = sensor * illum[:, None]
    f = spec.film_weights() * illum[:, None]
    white = f.sum(axis=0)
    if np.any(c.sum(0) <= 0) or np.any(white <= 0):
        raise ValueError("Light does not excite all six channels")
    if chart_only:
        train, weight = patches(), np.full(len(patches()), 1. / len(patches()))
    else:
        train, weight = materials()
    measured = train @ (c / c.sum(0))
    target = train @ (f / white)
    ratios = log_ratios(measured)
    centers = None if chart_only else ratios[:len(patches())]
    x = terms(ratios, centers)
    y = np.log2(target / measured[:, 1:2])
    xt = x.T * weight[None, :]
    w = np.linalg.solve(xt @ x + .001 * np.eye(x.shape[1]), xt @ y)
    if np.linalg.matrix_rank(ratios) < 2:
        raise ValueError("Sensor and light cannot distinguish the chart")
    hull = ConvexHull(ratios).equations
    if np.any(hull[:, 2] >= 0):
        raise ValueError("Expected training colors on all sides of the neutral")
    return Fit(w, hull[:, :2] / -hull[:, 2:], white, centers)


def daylight(neutral, matrices):
    """Estimate daylight CCT, explicitly conditional on a daylight source.

    For the original Q, interpolate its A and D50 matrices in reciprocal
    temperature. X2D 3FR supplies one matrix with no calibration light tag.
    Return an estimate and distance to daylight, never a measured spectrum.
    """
    neutral = np.asarray(neutral, dtype=np.float64)
    if neutral.shape != (3,) or not np.all(np.isfinite(neutral) & (neutral > 0)):
        raise ValueError("Invalid as-shot neutral")
    m = dict(matrices)
    if len(m) == 1:
        primary = secondary = next(iter(m.values()))
    elif set(m) == {"A", "D50"}:
        primary, secondary = m["A"], m["D50"]
    else:
        raise ValueError("Unsupported daylight calibration")
    temp = 5500.
    for _ in range(16):
        a = np.clip((1 / temp - 1 / 5003.) / (1 / 2856. - 1 / 5003.), 0, 1)
        xyz = np.linalg.solve(a * primary + (1 - a) * secondary, neutral)
        if not np.all(np.isfinite(xyz) & (xyz > 0)):
            raise ValueError("Unusable white from camera matrix")
        uv = colour.UCS_to_uv(colour.XYZ_to_UCS(xyz))
        estimate = float(colour.temperature.uv_to_CCT_Robertson1968(uv)[0])
        if not np.isfinite(estimate) or estimate <= 0:
            raise ValueError("Invalid white temperature")
        if abs(estimate - temp) < .1:
            break
        temp = estimate
    else:
        raise ValueError("Unstable camera white estimate")
    if not 4000 <= estimate <= 25000:
        raise ValueError("Estimated white lies outside the daylight model")
    daylight_xy = colour.temperature.CCT_to_xy_CIE_D(estimate)
    expected = colour.UCS_to_uv(colour.XYZ_to_UCS(colour.xy_to_XYZ(daylight_xy)))
    distance = float(np.linalg.norm(expected - uv))
    if distance > .015:
        raise ValueError("Camera white too far from daylight. Choose the source explicitly.")
    return round(estimate), distance
