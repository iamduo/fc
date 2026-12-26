"""Reduced model of first development, mobile iodide and reversal dye formation.

Film 201 of Kodak US5399466A, Example 2, is a historical reference coating.
Silver load, iodide content, grain diameters, gelatin and gap masses below
are from that coating. The inferred rates, geometry and inhibition law are
model assumptions. No commercial E100 formulation is implied.
"""
from dataclasses import dataclass
from functools import lru_cache

import numpy as np
from scipy.linalg import expm
from scipy.optimize import brentq, least_squares

from research.e100 import r6, r7, spectral as spec

# Support to bath. Slow then fast in each of R, G and B. g/m² as Ag and
# mole fractions of iodide. Normalized Ag equivalents suffice for balances.
AG = np.array([.41, .83, .42, .79, .57, 1.07])
IODIDE = np.array([.048, .034, .048, .02, .034, .02])
GEL = np.array([1.52, 1.44, 2.21, 1.73, 1.35, 2.69])
GAPS = np.array([0., .61, 0., 1.22, 0.])
# Cross section proxy for latent sensitivity. Equal weight within each
# two-size slow emulsion. The patent does not specify their mixture ratio.
AREA = np.array([(.25**2 + .16**2)/2, .65**2, (.25**2 + .16**2)/2,
                 .60**2, (.50**2 + .33**2)/2, .98**2])
SPEED = AREA / np.repeat(AREA[::2], 2)
WEIGHT = AG.reshape(3, 2) / AG.reshape(3, 2).sum(axis=1, keepdims=True)
# The coarse cells share intervening gelatin. Exterior overcoats are
# represented by resistance to escape to a well-stirred bath.
WIDTH = GEL + .5*(np.r_[GAPS, 0.] + np.r_[0., GAPS])
CENTER = np.cumsum(WIDTH) - .5*WIDTH
DISTANCE = WIDTH.sum()
STEPS = 48
SATURATED = 256.
for _x in (AG, IODIDE, GEL, GAPS, AREA, SPEED, WEIGHT, WIDTH, CENTER):
    _x.setflags(write=False)


def records(values):
    """Ag-weighted amounts in each slow/fast pair, retaining leading axes."""
    return (values.reshape(*values.shape[:-1], 3, 2) * WEIGHT).sum(axis=-1)


def limits():
    dark, clear = r7.formation().steps.amounts[[0, -1]]
    return clear, dark-clear


def dye(fraction):
    clear, span = limits()
    return clear + span*fraction


@dataclass(frozen=True)
class Development:
    remaining: np.ndarray
    mobile: np.ndarray
    escaped: np.ndarray

    @property
    def first_silver(self):
        return (1. - self.remaining)*AG

    @property
    def color_silver(self):
        # Ideal complete reversal and color development of the remainder.
        return self.remaining*AG

    @property
    def amounts(self):
        # Stoichiometric limit, constant effective yield within each record.
        # Bleach and fix remove the silver. Only dye and the clear floor remain.
        return dye(records(self.remaining))


@lru_cache(maxsize=12)
def transport(steps=STEPS, reach=1.):
    """Conservative nearest-neighbor transport of mobile inventory.

    Distances are gelatin mass coordinates. Assume free RMS travel across
    the six-coat stack in six minutes at reach=1. Reflect at the support and
    lose ions into the bath at the surface. No dimensional D is claimed.
    """
    if not isinstance(steps, int) or steps < 1 or not 0. <= reach <= 4.:
        raise ValueError("Invalid diffusion or step count")
    lap = np.zeros((6, 6))
    for i, distance in enumerate(np.diff(CENTER)):
        lap[i:i+2, i:i+2] += np.array([[-1., 1.], [1., -1.]])/distance
    lap[-1, -1] -= 1./(.5*WIDTH[-1] + 1.40 + .97)
    generator = .5*(reach*DISTANCE)**2 * lap / WIDTH[:, None]
    # Refine the start of first development for rapid inhibitor release.
    dt = np.diff(np.linspace(0., 1., steps+1)**2)
    matrices = np.stack([expm(generator*(.5*t)) for t in dt])
    dt.setflags(write=False)
    matrices.setflags(write=False)
    return dt, matrices


def process(rate, strength, *, steps=STEPS, reach=1.):
    """Solve six linked AgX depletion and iodide transport balances.

    'rate' is the integrated, uninhibited slow-population hazard over the
    first developer. Each reaction releases inhibitor in proportion to
    reduced silver and its iodide content. Midpoint reaction, split between
    exact half-steps of linear diffusion. All state is local to one film ray.
    """
    rate = np.asarray(rate, dtype=float)
    if (rate.ndim < 1 or rate.shape[-1] != 3 or not np.isfinite(rate).all()
            or np.any(rate < 0.) or not np.isfinite(strength) or strength < 0.):
        raise ValueError("Expected finite, nonnegative development rates and inhibition")
    hazard = np.repeat(rate, 2, axis=-1)*SPEED
    remaining = np.ones_like(hazard)
    mobile = np.zeros_like(hazard)
    inventory = AG*IODIDE
    activity = strength/WIDTH
    for dt, half in zip(*transport(steps, reach), strict=True):
        incoming = mobile @ half
        dose = hazard*dt
        loss = -remaining*np.expm1(-.5*dose/(1. + activity*incoming))
        mid = incoming + loss*inventory
        reacted = -remaining*np.expm1(-dose/(1. + activity*mid))
        remaining -= reacted
        mobile = (incoming + reacted*inventory) @ half
    escaped = ((1.-remaining)*inventory-mobile).sum(axis=-1)
    return Development(remaining, mobile, escaped)


def record_density(amounts, channel):
    """Analytical receiver approximation using only its own dye and filter."""
    spectrum = r6.slide().basis[channel]
    return -np.log10(10.**(-amounts[..., channel, None]*spectrum) @ spec.status_a()[:, channel])


def flash(rate, strength, donor=0, receiver=1, **kwargs):
    """Hold receiver flash fixed. Change the donor from no to full exposure."""
    if donor == receiver or {donor, receiver} - {0, 1, 2}:
        raise ValueError("Expected two different records")
    rates = np.zeros((2, 3))
    rates[:, receiver] = rate
    rates[1, donor] = SATURATED
    return process(rates, strength, **kwargs).amounts


@lru_cache(maxsize=1)
def inhibition():
    """Fit only Film 201's D=1 red-on-green flash pair (Table 3)."""
    def error(x):
        a = flash(*np.exp(x))
        return record_density(a, 1) - [1., 1.31]

    result = least_squares(error, np.log([1., 100.]), gtol=1.e-11)
    if not result.success or np.max(abs(result.fun)) > 1.e-8:
        raise ArithmeticError("Could not match historical red-on-green reference")
    return float(np.exp(result.x[1]))


def probe(target, donor=0, receiver=1, *, strength=None, **kwargs):
    """Infer a receiver flash from its baseline density alone."""
    if strength is None:
        strength = inhibition()

    def amounts(rate):
        return flash(rate, strength, donor, receiver, **kwargs)

    def f(rate):
        return record_density(amounts(rate), receiver)[0] - target

    rate = brentq(f, 0., SATURATED)
    a = amounts(rate)
    return dict(receiver_rate=rate, analytical=record_density(a, receiver).tolist(),
                composite=r6.slide().measure(a)[:, receiver].tolist())


def neutral_rates(h, *, strength=None, steps=STEPS, reach=1.):
    """Infer one effective latent drive per record from R7 daylight steps.

    A neutral exposure has the same H for all three records. Each is already
    influenced by its neighbors. Back out that inhibition before evaluating
    a colored exposure, to avoid applying it twice.
    """
    if strength is None:
        strength = inhibition()
    h = np.asarray(h, float)
    clear, span = limits()
    wanted = (r7.develop(np.repeat(h[..., None], 3, axis=-1))-clear)/span
    rate = -np.log(np.clip(wanted, 1.e-14, 1.))/records(SPEED)
    for _ in range(55):
        rate = np.where(wanted <= 1.e-14, SATURATED, rate)
        s = process(rate, strength, steps=steps, reach=reach).remaining
        diff = records(s) - wanted
        if np.max(abs(diff)) < 2.e-11:
            return rate
        # Newton iteration in log rate, holding the latest inhibitor history
        # fixed for the derivative, then recomputing the whole bath.
        slope = records(-s*np.log(np.maximum(s, 1.e-100)))
        rate *= np.exp(np.clip(diff/np.maximum(slope, 1.e-14), -1.5, 1.5))
    raise ArithmeticError("Incomplete inversion of neutral development")
