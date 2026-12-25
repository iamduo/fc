"""R3 optical density basis, constrained by measured Ektachrome-family slides.

Only the shapes of the absorbing spectra and a common reference density are
estimated from K3 targets. All scene exposure and sensitometric information
comes from E100 E-4000. The K3 reference conditions cannot determine those.
"""
from dataclasses import dataclass
from functools import lru_cache

import numpy as np
from scipy.interpolate import CubicSpline
from scipy.optimize import nnls

from research.e100 import film, spectral as spec, targets

CALIBRATION = ("E180301", "E201020", "E240220")


def reserved_ids():
    # Keep every third patch position out of all calibration batches. Compare
    # by ID to avoid accidental inclusion if the rows are ordered differently.
    return frozenset(targets.batch(CALIBRATION[0]).ids[2::3])


def interpolate(transmission):
    """Interpolate the measured 10 nm opal transmission in density space."""
    return -CubicSpline(targets.WAVE, np.log10(transmission), axis=1)(spec.NM)


def invert(status, basis, fixed=0.):
    """Simultaneous Newton inversion of three Status A readings, one row per patch.

    Used only to infer coordinates for the calibration and evaluation targets.
    The film's own characteristic steps use a separate bounded least-squares fit.
    """
    weights = spec.status_a()
    if status.ndim != 2 or status.shape[1] != 3 or not np.isfinite(status).all():
        raise ValueError("Invalid density readings")
    amount = status.copy().astype(float)
    for _ in range(10):
        transmitted = 10.**(-fixed - amount @ basis)
        signal = transmitted @ weights
        residual = -np.log10(signal) - status
        if abs(residual).max() < 1.e-9:
            if np.min(amount) < 0 or np.max(transmitted) > 1:
                raise ValueError("Patch outside the positive dye model")
            return amount
        jac = np.stack([((transmitted * dye) @ weights) / signal for dye in basis], axis=-1)
        amount -= np.linalg.solve(jac, residual[..., None])[..., 0]
    raise ArithmeticError("Status A inversion failed")


@lru_cache(maxsize=1)
def fit():
    """Estimate a common absorbing reference and three nonnegative dye spectra.

    Use the chart-only film's concentrations as coordinates, so the mixture
    axes still mean cyan, magenta and yellow. A change of origin leaves room
    for a nonnegative reference. It is not a measurement of bare support.
    """
    rows = []
    held = reserved_ids()
    for name in CALIBRATION:
        target = targets.batch(name)
        indices = [i for i, key in enumerate(target.ids) if key not in held]
        if len(indices) != 192:
            raise ValueError("The training and reserved patch sets overlap")
        rows.append(target.transmission[indices])
    optical_density = interpolate(np.vstack(rows))
    # Recover instrument readings from the spectra. The supplied IT8
    # densitometer labels are rounded to hundredths, so reserve them for audit.
    status = -np.log10(10.**(-optical_density) @ spec.status_a())
    reference = film.slide()
    amounts = invert(status, reference.basis)
    origin = .5 * np.minimum(amounts.min(axis=0), reference.amounts.min(axis=0))
    design = np.column_stack((np.ones(len(amounts)), amounts - origin))
    # A fixed inverse-density weight limits the effect of noisy dark patches.
    root = 1. / np.sqrt(.5 + status.mean(axis=1, keepdims=True))
    x = design * root
    model = np.stack([nnls(x, y)[0] for y in (optical_density * root).T], axis=1)
    model.setflags(write=False)
    return model[0], model[1:]


@dataclass(frozen=True)
class Slide(film.Transparency):
    fixed: np.ndarray

    def transmittance(self, amounts):
        return np.exp(-np.log(10.) * (self.fixed + np.asarray(amounts) @ self.basis))


@lru_cache(maxsize=1)
def slide():
    fixed, dyes = fit()
    # Attenuate the instrument by the fixed spectrum once, keeping the open
    # gate as density zero. Renormalizing here would count the base incorrectly.
    weights = (10.**-fixed)[:, None] * spec.status_a()
    chart = spec.table("e100_status_a.csv")
    amounts = film.solve_steps(chart[:, 1:], dyes, weights)
    amounts.setflags(write=False)
    return Slide(chart[:, 0], amounts, dyes, fixed)
