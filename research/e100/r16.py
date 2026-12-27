"""R16. Test finite-rate release of R15's *extra* inhibitory signal.

Keep the iodide inventory and R11 neutral scale. Postulate a second,
rate-limited signal proportional to fractional silver development per
unit time, with half-saturation at one coat-equivalent per developer
interval. The law and timescale are hypotheses, not a Kodak formula.
The overall strength is inferred only from E-4000 as for R15.
"""
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from research.e100 import r8, r11, r14, r15, reversal as rev, spectral as spec

REVISION = "ektachrome100-independent-r16"
daylight = r14.daylight
meter = r11.meter
margin = r11.margin


def identity():
    parent = r15.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def process(rate, gain, *, steps=rev.STEPS, reach=1., saturation=1.):
    """Track E-6 silver and iodide, plus a hypothetical auxiliary signal.

    If v is silver fraction developed per bath interval, the auxiliary
    signal is released in proportion to v/(1 + saturation*v) on the
    other records. It shares the transport law, but does not change the
    silver to iodide mass balance. Zero saturation parameter recovers
    R15. Unit gain disables the second signal altogether.
    """
    if not np.isfinite(saturation) or saturation < 0.:
        raise ValueError("Invalid rate-limiting parameter")
    rate = np.asarray(rate, float)
    if (rate.ndim < 1 or rate.shape[-1] != 3 or not np.all(np.isfinite(rate) & (rate >= 0.))
            or not np.isfinite(gain) or gain < 0.):
        raise ValueError("Invalid rate or blue receiver gain")
    hazard = np.repeat(rate, 2, axis=-1) * rev.SPEED
    remaining = np.ones_like(hazard)
    mobile = np.zeros_like(hazard)
    tracer = np.zeros_like(hazard)
    inventory = rev.AG * rev.IODIDE
    donors = np.array([1., 1., 1., 1., 0., 0.])
    activity = rev.inhibition() / rev.WIDTH
    for dt, half in zip(*rev.transport(steps, reach), strict=True):
        incoming = mobile @ half
        remote = tracer @ half
        effective = incoming.copy()
        effective[..., 4:] += (gain-1.)*remote[..., 4:]
        dose = hazard * dt
        loss = -remaining*np.expm1(-.5*dose/(1. + activity*effective))
        mid = effective + loss*inventory
        reacted = -remaining*np.expm1(-dose/(1. + activity*mid))
        remaining -= reacted
        released = reacted*inventory
        mobile = (incoming + released) @ half
        flux = released*donors / (1. + saturation*reacted/dt)
        tracer = (remote + flux) @ half
    escaped = ((1.-remaining)*inventory-mobile).sum(axis=-1)
    return rev.Development(remaining, mobile, escaped)


def invert(amounts, gain, *, steps=rev.STEPS, reach=1., saturation=1.):
    """Keep measured neutral development fixed while changing the coupling."""
    clear, span = rev.limits()
    wanted = np.clip((amounts-clear)/span, 0., 1.)
    rate = -np.log(np.maximum(wanted, 1.e-14)) / rev.records(rev.SPEED)
    for _ in range(100):
        rate = np.where(wanted <= 1.e-14, rev.SATURATED, rate)
        left = process(rate, gain, steps=steps, reach=reach, saturation=saturation).remaining
        error = rev.records(left) - wanted
        if abs(error).max() < 2.e-11:
            return rate
        slope = rev.records(-left*np.log(np.maximum(left, 1.e-100)))
        rate *= np.exp(np.clip(error/np.maximum(slope, 1.e-14), -1.5, 1.5))
    raise ArithmeticError("Failed to invert the receiver response")


def single_blue(dose, gain, *, steps=rev.STEPS, reach=1., saturation=1.):
    """Expose just blue at a fixed dose relative to the R11 neutral scale."""
    ref = r11.neutral_curve().develop(np.full(3, dose))
    drive = invert(ref, gain, steps=steps, reach=reach, saturation=saturation)
    drive[:2] = 0.
    return process(drive, gain, steps=steps, reach=reach, saturation=saturation).amounts[2]


def fit_blue(dose, *, steps=rev.STEPS, reach=1., saturation=1.):
    def error(gain):
        return single_blue(dose, gain, steps=steps, reach=reach, saturation=saturation) - 1.
    return brentq(error, 1., 50., xtol=1.e-9)


@lru_cache(maxsize=1)
def gain():
    blue = spec.table(spec.charts.PATH.name)[:, 3]
    return fit_blue(.683 / (spec.lamp("D55") @ blue))


class Coating(r15.Coating):
    """Retain R15's spectral inversion, projection, grain and camera path."""

    def rates(self, h):
        values = np.repeat(np.asarray(h)[..., None], 3, axis=-1)
        return invert(r11.neutral_curve().develop(values), self.multiplier)

    def exact(self, h):
        h = np.asarray(h, float)
        drive = self.rates(h).diagonal(axis1=-2, axis2=-1)
        return process(drive, self.multiplier).amounts

    @lru_cache(maxsize=3)
    def response(self):
        h = 10.**r8.grid()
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

def coating():
    return Coating(gain())


def chemistry():
    return dict(r11.chemistry(), sensitivity=REVISION, remote_blue_activity=gain(),
                half_rate_per_bath=1.,
                unnormalized_d55_gain=coating().calibration()[1].tolist())


def film_weights():
    return coating().calibration()[2]


def develop(h):
    return coating().develop(h)


def predictor(key, light):
    return coating().predictor(key, light)


def render(rgb, **options):
    return coating().render(rgb, **options)
