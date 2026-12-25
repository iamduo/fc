"""E-4000 exposure, E-6 dye amounts and spectral transmission.

The exposure axis is physical. A D55 gray step has a single log H shared by
all records. No development parameter is fitted to the display, R1, a released
profile, or a photograph. The neutral data do not determine interimage effects.
"""
from dataclasses import dataclass
from functools import lru_cache

import numpy as np
from scipy.optimize import isotonic_regression, least_squares

from research.e100 import spectral as spec

# The EI 100 convention used here maps an 18% gray reference to 0.10 lx·s.
# Provide explicit exposure for a different meter, calibration or bracket.
GRAY_H = .1
GRAY = .18


def exposures(layers, ev=0., gray_h=GRAY_H):
    if not np.isfinite(gray_h) or gray_h <= 0 or not -16 <= ev <= 16:
        raise ValueError("Invalid exposure or gray reference")
    return np.asarray(layers, float) * (gray_h * np.exp2(ev) / GRAY)


def dye_basis():
    data = spec.table(spec.charts.PATH.name)
    dye = data[:, 4:7]
    # Small offsets separate the three individual pen traces from their plotted
    # sum. Orthogonally project onto c + m + y = neutral with equal pen errors.
    basis = dye + (data[:, 7:] - dye.sum(1, keepdims=True)) / 3
    if np.any(basis < 0):
        raise ValueError("Inconsistent spectral dye chart")
    return basis.T


def solve_steps(readings, basis, filters):
    """Invert overlapping spectral absorption using transmission, not density averages."""
    def solve(target):
        def error(amount):
            return -np.log10(10.**(-amount @ basis) @ filters) - target

        def jacobian(amount):
            trans = 10.**(-amount @ basis)
            return ((basis * trans) @ filters / (trans @ filters)).T

        fit = least_squares(error, target, jac=jacobian, bounds=(0., 10.), gtol=1.e-12)
        if not fit.success or abs(fit.fun).max() > 1.e-7:
            raise ArithmeticError("Dye inversion did not converge")
        return fit.x

    amounts = np.array([solve(row) for row in readings])
    # Pool neighboring reversals symmetrically rather than moving every later step.
    return np.column_stack([isotonic_regression(a, increasing=False).x for a in amounts.T])


@dataclass(frozen=True)
class Transparency:
    log_h: np.ndarray
    amounts: np.ndarray
    basis: np.ndarray

    def develop(self, h):
        """Effective R/G/B exposure in lux seconds, referred to neutral D55."""
        h = np.asarray(h, dtype=float)
        if h.ndim < 1 or h.shape[-1] != 3 or not np.isfinite(h).all() or np.any(h < 0):
            raise ValueError("Expected nonnegative finite H with three sensitive layers")
        log = np.log10(np.maximum(h, 1.e-30)).reshape(-1, 3)
        # Do not invent a shoulder, residual base color or toe past the last data.
        return np.column_stack([np.interp(x, self.log_h, y)
                                for x, y in zip(log.T, self.amounts.T, strict=True)]).reshape(h.shape)

    def transmittance(self, amounts):
        """Fraction transmitted per wavelength before a light, observer or scan."""
        return np.exp(np.asarray(amounts) @ (-np.log(10.) * self.basis))

    def measure(self, amounts):
        return -np.log10(self.transmittance(amounts) @ spec.status_a())

    def observer(self, view, backlight=None):
        if backlight is None:
            backlight = spec.lamp("D50")
        if view == "lightbox":
            return spec.observer(backlight)
        if view == "lab_scan":
            return spec.observer(backlight, self.transmittance(self.amounts[-1]))
        raise ValueError("Expected lightbox or lab_scan")

    def view(self, h, *, view="lightbox", backlight=None):
        """Linear display RGB before gamut mapping. Retain out-of-gamut information."""
        return self.transmittance(self.develop(h)) @ self.observer(view, backlight)


@lru_cache(maxsize=1)
def slide():
    chart = spec.table("e100_status_a.csv")
    basis = dye_basis()
    amounts = solve_steps(chart[:, 1:], basis, spec.status_a())
    basis.setflags(write=False)
    amounts.setflags(write=False)
    return Transparency(chart[:, 0], amounts, basis)
