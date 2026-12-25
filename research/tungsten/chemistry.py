"""A 1 nm reference negative, densitometer, additive enlarger and reflective print.

Use the *total* densities on the Cs41 chart. A channel reading through a
broad filter is a log of integrated transmission, not a dye concentration.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache

import colour
import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import isotonic_regression, least_squares

from filmcomputer import spectra
from .source import records, wedge

NM = np.arange(380, 781)
QUAD = np.array([1., *([4., 2.] * 199), 4., 1.]) / 3
MID = .18
# Reference printed on the Cs41 chart. Locating our metered 18% card here
# is an explicit convention. The chart gives no incident meter calibration.
REFERENCE = -1.535
POSITIONS = np.linspace(-4, 1, 21)
LOG10 = np.log(10.)


@lru_cache(maxsize=1)
def observer():
    grid = colour.SpectralShape(380, 780, 1)
    return colour.MSDS_CMFS["CIE 1931 2 Degree Standard Observer"].copy().align(grid).values * QUAD[:, None]


def illuminant(power):
    power = np.asarray(power, dtype=float)
    if (power.shape != NM.shape or not np.all(np.isfinite(power) & (power >= 0))
            or power @ observer()[:, 1] <= 0):
        raise ValueError("Expected a nonnegative visible light spectrum, 380–780 nm")
    return power / (power @ observer()[:, 1])


@lru_cache(maxsize=64)
def lamp(name):
    """T3200 is Planckian. D55, D65, FL11, LED-B1 etc. use CIE tables."""
    if name.startswith("T") and name[1:].isdigit():
        kelvin = int(name[1:])
        if not 1500 <= kelvin <= 20000:
            raise ValueError("Planckian light is outside the working range")
        return illuminant((550 / NM)**5 / np.expm1(1.438776877e7 / (NM * kelvin)))
    if name.startswith("D") and name[1:].isdigit() and len(name) > 3:
        t = int(name[1:])
        if not 4000 <= t <= 25000:
            raise ValueError("Daylight temperature must be between 4000 K and 25000 K")
        source = colour.sd_CIE_illuminant_D_series(colour.temperature.CCT_to_xy_CIE_D(t))
    else:
        if name not in colour.SDS_ILLUMINANTS:
            raise ValueError(f"Unknown light {name}")
        source = colour.SDS_ILLUMINANTS[name]
    return illuminant(np.interp(NM, source.wavelengths, source.values))


def trace(points, at=NM, *, log=False, tail=0.):
    x, y = np.asarray(sorted(points.items())).T
    sampled = PchipInterpolator(x, y)(np.clip(at, x[0], x[-1]))
    if not log:
        return sampled
    distance = np.maximum(np.maximum(x[0]-at, at-x[-1]), 0.)
    # Short unmeasured ends on sensitivity plots. Readers have finite support.
    end = np.exp(-distance / tail) if tail else (distance == 0)
    return 10.**sampled * end


def response(curves, tail):
    result = QUAD[:, None] * np.column_stack([trace(c, log=True, tail=tail) for c in curves])
    return result / result.sum(0)


@lru_cache(maxsize=2)
def reader(status):
    return response(records("readers.txt")["STATUS_" + status], 0.)


def view_weights(light):
    """XYZ of a diffuse reflector, Bradford adapted from the booth to sRGB white."""
    power = observer() * light[:, None]
    b = spectra.CONE
    white = spectra.SRGB_TO_XYZ.sum(1)
    adapt = np.linalg.solve(b, np.diag((b @ white) / (b @ power.sum(0))) @ b)
    return power @ np.linalg.solve(spectra.SRGB_TO_XYZ, adapt).T


def solve3(residual):
    fit = least_squares(residual, np.zeros(3), gtol=1.e-13, xtol=1.e-13, ftol=1.e-13)
    if np.max(np.abs(fit.fun)) > 1.e-8:
        raise RuntimeError(f"Unresolved balance {fit.fun}")
    return fit.x


def density(loads, dye, weighted):
    return -np.log10(np.exp(-LOG10 * (loads @ dye)) @ weighted)


def jacobian(transmission, dye, weighted):
    """Derivative of each log-density reading with respect to the three loads."""
    partial = transmission @ (weighted[:, :, None] * dye.T[:, None, :]).reshape(len(NM), 9)
    return partial.reshape(-1, 3, 3) / (transmission @ weighted)[..., None]


def unmix(target, dye, weighted):
    """Simultaneous Newton inverse at all wavelengths for each neutral exposure."""
    load = target + np.log10(weighted.sum(0))
    for _ in range(10):
        t = np.exp(-LOG10 * (load @ dye))
        error = -np.log10(t @ weighted) - target
        if np.max(np.abs(error)) < 1.e-11:
            return load
        load -= np.linalg.solve(jacobian(t, dye, weighted), error[..., None])[..., 0]
    raise RuntimeError("Density inversion did not converge")


@dataclass(frozen=True)
class Material:
    sensitivity: np.ndarray
    minimum: np.ndarray
    dye: np.ndarray
    weighted: np.ndarray
    h: np.ndarray
    loads: np.ndarray
    lut: np.ndarray

    def develop(self, log_h):
        values = np.clip(log_h, self.h[0], self.h[-1])
        pos = (values - self.h[0]) * ((len(self.lut) - 1) / (self.h[-1] - self.h[0]))
        i = np.minimum(pos.astype(np.int32), len(self.lut)-2)
        cols = np.arange(3)
        low = self.lut[i, cols]
        return low + (self.lut[i+1, cols] - low) * (pos - i)

    def read(self, loads):
        return density(loads, self.dye, self.weighted)


def fit_material(h, target, source, status):
    data = records(source)
    sensor = response(data["log_sensitivity"], 7.)
    dye = np.stack([trace(x) for x in data["spectral_density"]])
    device = reader(status)
    base = trace(data["d_min_sd"]) if "d_min_sd" in data else np.full(len(NM), target[0].mean())
    # Preserve the spectral features of the minimum-density trace. Correct
    # its level with three broad overlapping bands to match the first step.
    delta = solve3(lambda x: -np.log10(10.**(-base - x @ bands()) @ device) - target[0])
    minimum = base + delta @ bands()
    weighted = device * 10.**-minimum[:, None]
    raw = unmix(target, dye, weighted)
    # Remove small reversals due to reading line centers and dye cross-talk.
    loads = np.stack([isotonic_regression(v.clip(0.)).x for v in raw.T], axis=1)
    if np.min(minimum + loads[-1] @ np.minimum(dye, 0.)) < 0:
        raise ValueError("Negative optical density")
    lut = PchipInterpolator(h, loads)(np.linspace(h[0], h[-1], 16385))
    return Material(sensor, minimum, dye, weighted, h, loads, lut)


@lru_cache(maxsize=1)
def film():
    return fit_material(POSITIONS, wedge(POSITIONS), "5219.txt", "M")


def paper_curve(log_h):
    curves = records("paper.txt")["sensiometric_curve"]
    return np.column_stack([trace(x, at=log_h) for x in curves])


@lru_cache(maxsize=1)
def paper():
    curves = records("paper.txt")["sensiometric_curve"]
    h = np.unique([x for c in curves for x in c])
    return fit_material(h, paper_curve(h), "paper.txt", "A")


@lru_cache(maxsize=1)
def bands():
    areas = np.exp(-.5*((NM - np.array([[650.], [540.], [445.]])) / 46.)**2)
    return areas / areas.sum(axis=0)


@lru_cache(maxsize=1)
def booth():
    # View relative to unexposed paper white under D50.
    return view_weights(lamp("D50") * 10.**-paper().minimum)


def see(loads):
    return np.exp(-LOG10 * (loads @ paper().dye)) @ booth()


@lru_cache(maxsize=1)
def print_gray():
    return -1.5 + solve3(lambda x: see(paper().develop(-1.5 + x)) - MID)


def enlarger(reference):
    """Filter one lamp at the negative. Hold it fixed for the whole image."""
    active = film().develop(np.asarray(reference, float))
    base = lamp("T3200") * 10.**-film().minimum
    lamp_paper = paper().sensitivity * base[:, None]
    gray = 10.**(-active @ film().dye)
    target = print_gray()
    filters = solve3(lambda x: np.log10((gray * 10.**(x @ bands())) @ lamp_paper) - target)
    return lamp_paper * 10.**(filters @ bands())[:, None]


def print_exact(loads, lamp_paper):
    h = np.log10(np.exp(-LOG10 * (loads @ film().dye)) @ lamp_paper)
    return see(paper().develop(h))
