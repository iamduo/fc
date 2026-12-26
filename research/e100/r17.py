"""R17. Infer one stop of highlight development beyond E-4000.

Across the observed interval retain the R11 neutral ladder used in R16.
Estimate a common residual fraction and three rates on the final nine
*unregistered* observations. Treat the inferred residual as a kinetic
asymptote. Stop extrapolating exposure after one stop. Neither boundary
constitutes a measurement of the substrate or the minimum density.
"""
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import brentq, least_squares

from research.e100 import film, r6, r8, r11, r16, reversal as rev, spectral as spec

REVISION = "ektachrome100-independent-r17"
daylight = r16.daylight
meter = r16.meter
margin = r16.margin


def identity():
    parent = r16.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def continuation(h, amounts, law="power", window=8):
    """Endpoint-anchored survival curves. Only the power law enters R17.

    A gamma distribution of rates among grains surviving at H0, shape
    k and scale 1/H0, gives E[exp(-rate*(H-H0))] = (H/H0)^(-k).
    The effective dye proxy and the rate distribution are hypotheses.
    """
    if law not in ("hold", "first", "power", "gamma", "hill"):
        raise ValueError("Unknown survival model")
    h, amounts = np.asarray(h, float), np.asarray(amounts, float)
    if (h.ndim != 1 or amounts.shape != (len(h), 3) or not 2 <= window < len(h)
            or not np.all(np.diff(h) > 0.) or not np.all(np.isfinite(h) & (h > 0.))
            or not np.all(np.isfinite(amounts) & (amounts > 0.))):
        raise ValueError("Expected positive dye amounts in ascending exposure order")

    def curve(params, dose):
        x = np.asarray(dose, float)[..., None]/h[-1]
        f, k = params[0], params[1:]
        if law == "first":
            survival = np.exp(-k*(x-1.))
        elif law == "gamma":
            survival = 1./(1. + k*(x-1.))
        elif law == "hill":
            survival = (2./(1.+x))**(2.*k)
        else:
            survival = x**(-k)
        return amounts[-1] * (f + (1.-f)*survival)

    if law == "hold":
        fit = np.array([1., 0., 0., 0.])
    else:
        tail = slice(-window-1, None)
        maximum = 1. if law == "gamma" else 8.
        result = least_squares(lambda v: (curve(v, h[tail])-amounts[tail]).ravel(),
                               [.5, .87, .87, .87], bounds=(np.zeros(4), [.999]+[maximum]*3),
                               ftol=1.e-13, gtol=1.e-13, xtol=1.e-13)
        if not result.success:
            raise ArithmeticError("Cannot fit the highlight continuation")
        fit = result.x
    fit.setflags(write=False)
    return fit, lambda dose: curve(fit, dose)


@lru_cache(maxsize=1)
def fit():
    slide = r6.slide()
    return continuation(10.**slide.log_h, slide.amounts)


@lru_cache(maxsize=1)
def neutral_curve():
    observed = r11.neutral_curve()
    tail = observed.log_h[-1] + np.log10(2.)*np.arange(1, 257)/256.
    x = np.r_[observed.log_h, tail]
    values = np.vstack([observed.amounts, fit()[1](10.**tail)])
    if np.max(np.diff(values, axis=0)) > 1.e-8:
        raise ArithmeticError("Nonmonotonic highlight dye formation")
    x.setflags(write=False)
    values.setflags(write=False)
    return film.Transparency(x, values, observed.basis)


@lru_cache(maxsize=1)
def limits():
    dark, last = r11.neutral_curve().amounts[[0, -1]]
    base = last*fit()[0][0]
    span = dark-base
    base.setflags(write=False)
    span.setflags(write=False)
    return base, span


class Development(rev.Development):
    @property
    def amounts(self):
        base, span = limits()
        return base + span*rev.records(self.remaining)


def process(rate, gain, *, steps=rev.STEPS, reach=1.):
    state = r16.process(rate, gain, steps=steps, reach=reach)
    return Development(state.remaining, state.mobile, state.escaped)


def invert(amounts, gain, *, steps=rev.STEPS, reach=1.):
    # R16's solver uses only the requested *fraction* of silver remaining.
    base, span = limits()
    fraction = np.clip((amounts-base)/span, 0., 1.)
    return r16.invert(rev.dye(fraction), gain, steps=steps, reach=reach)


@lru_cache(maxsize=1)
def gain():
    blue = spec.table(spec.charts.PATH.name)[:, 3]
    h = .683 / (spec.lamp("D55") @ blue)
    ref = neutral_curve().develop(np.full(3, h))

    def error(g):
        rate = invert(ref, g)
        rate[:2] = 0.
        return process(rate, g).amounts[2] - 1.
    return brentq(error, 1., 50., xtol=1.e-9)


@lru_cache(maxsize=1)
def grid():
    tail = neutral_curve().log_h[len(r11.neutral_curve().log_h):]
    x = np.r_[r8.grid(), tail[15::16]]
    x.setflags(write=False)
    return x


def _difference(h, table):
    """R8 tetrahedra on the extended grid, with the diagonal as an edge."""
    x = grid()
    n = len(x)
    pos = np.interp(np.log10(np.maximum(h, 1.e-30)), x, np.arange(n))
    left = np.minimum(pos.astype(np.int32), n-2)
    step = np.array([n*n, n, 1], np.int32)
    index = left @ step
    f = pos - left
    order = np.argsort(-f, axis=1)
    a, b, c = np.take_along_axis(f, order, axis=1).T
    end = index + step.sum()
    return ((1.-a[:, None])*table[index] +
            (a-b)[:, None]*table[index + step[order[:, 0]]] +
            (b-c)[:, None]*table[end - step[order[:, 2]]] +
            c[:, None]*table[end])


class Coating(r16.Coating):
    """Use the same camera, meter, D50 and fixed scan white as R16."""

    def rates(self, h):
        values = np.repeat(np.asarray(h)[..., None], 3, axis=-1)
        return invert(neutral_curve().develop(values), self.multiplier)

    def exact(self, h, *, steps=rev.STEPS):
        target = neutral_curve().develop(np.repeat(np.asarray(h)[..., None], 3, axis=-1))
        drive = invert(target, self.multiplier, steps=steps).diagonal(axis1=-2, axis2=-1)
        return process(drive, self.multiplier, steps=steps).amounts

    @lru_cache(maxsize=2)
    def response(self):
        h = 10.**grid()
        drives = self.rates(h)
        neutral = process(drives, self.multiplier).amounts
        n = len(h)
        delta = np.empty((n, n, n, 3))
        j, k = np.indices((n, n))
        for start in range(0, n, 4):
            part = delta[start:start+4]
            i = np.arange(start, start+len(part))[:, None, None]
            for c, index in enumerate((i, j, k)):
                part[..., c] = drives[index, c]
            sim = process(part.reshape(-1, 3), self.multiplier)
            part[:] = sim.amounts.reshape(part.shape)
            for c, index in enumerate((i, j, k)):
                part[..., c] -= neutral[index, c]
        d = np.arange(n)
        if not np.isfinite(delta).all() or abs(delta[d, d, d]).max() > 1.e-8:
            raise ArithmeticError("Invalid coupled development table")
        delta[d, d, d] = 0.
        delta.setflags(write=False)
        return delta.reshape(-1, 3)

    def develop(self, h):
        values = np.asarray(h, float)
        a = neutral_curve().develop(values)
        out = a.reshape(-1, 3)
        flat = values.reshape(-1, 3)
        for i in range(0, len(flat), 131072):
            s = slice(i, i+131072)
            out[s] += _difference(flat[s], self.response())
        base, span = limits()
        np.clip(out, base, base+span, out=out)
        return a


def coating():
    return Coating(gain())


def chemistry():
    return dict(r11.chemistry(), neutral=REVISION, sensitivity=REVISION,
                continuation="power", floor_fraction_rates=fit()[0].tolist(),
                extra_ev=1., remote_blue_activity=gain(), half_rate_per_bath=1.,
                unnormalized_d55_gain=coating().calibration()[1].tolist())


def film_weights():
    return coating().calibration()[2]


def develop(h):
    return coating().develop(h)


def predictor(key, light):
    return coating().predictor(key, light)


def render(rgb, **options):
    return coating().render(rgb, **options)
