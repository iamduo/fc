"""R9 first development. Directly exposed silver seeds later physical growth.

US4082553A describes inhibition of later physical development on existing
silver nuclei. The kinetic form and timing below are hypotheses. Keep the
six-coat Film 201 proxy, geometry, diffusion and optical units from R8.
"""
from functools import lru_cache

import numpy as np
from scipy.optimize import brentq, least_squares

from research.e100 import r6, r7, reversal as bath


def process(rate, growth, *, strength=None, steps=bath.STEPS, reach=1.):
    """Return the final bath state for the effective R/G/B latent drives.

    Prompt chemical reduction consumes an exposed fraction 1-exp(-drive).
    Released iodide travels between coats. It inhibits only the subsequent
    conversion of residual AgX on metallic silver, ds/dt = -g*s*(1-s)/(1+kI).
    Here s is the halide fraction, so a completely unseeded coat stays intact.
    """
    if strength is None:
        strength = bath.inhibition()
    rate = np.asarray(rate, float)
    if (rate.ndim < 1 or rate.shape[-1] != 3 or not np.isfinite(rate).all()
            or np.any(rate < 0.) or not np.isfinite(strength) or strength < 0.
            or not 0. <= growth <= 100.):
        raise ValueError("Invalid latent drives, inhibition or growth")
    remaining = np.exp(-np.repeat(rate, 2, axis=-1)*bath.SPEED)
    inventory = bath.AG*bath.IODIDE
    mobile = (1.-remaining)*inventory
    activity = strength/bath.WIDTH
    for dt, half in zip(*bath.transport(steps, reach), strict=True):
        incoming = mobile @ half
        # Exact logistic substep with the local inhibitor held constant.
        # Predict the midpoint concentration before the full step.
        dose = growth*dt
        metal = 1.-remaining
        ratio = metal*np.expm1(.5*dose/(1.+activity*incoming))
        mid = incoming + (remaining*ratio/(1.+ratio))*inventory
        ratio = metal*np.expm1(dose/(1.+activity*mid))
        reacted = remaining*ratio/(1.+ratio)
        remaining -= reacted
        mobile = (incoming+reacted*inventory) @ half
    escaped = ((1.-remaining)*inventory-mobile).sum(axis=-1)
    return bath.Development(remaining, mobile, escaped)


def flash(rate, growth, donor=0, receiver=1, **kwargs):
    """Isolated record intervention. No change in incident receiver dose."""
    if donor == receiver or {donor, receiver} - {0, 1, 2}:
        raise ValueError("Expected two different records")
    rates = np.zeros((2, 3))
    rates[:, receiver] = rate
    rates[1, donor] = bath.SATURATED
    return process(rates, growth, **kwargs).amounts


@lru_cache(maxsize=1)
def growth():
    """Keep R8 inhibition and reuse its single Film 201 density-one constraint.

    Flash and growth are jointly solved. The inhibition prior was itself
    estimated by R8 on this pair, so this is a conditional calibration.
    """
    def error(x):
        a = flash(*np.exp(x))
        return bath.record_density(a, 1) - [1., 1.31]

    fit = least_squares(error, np.log([.1, 4.]), bounds=([-40., -15.], [5., 4.5]), gtol=1.e-12)
    if not fit.success or np.max(abs(fit.fun)) > 1.e-8:
        raise ArithmeticError("Infeasible Film 201 baseline and change")
    return float(np.exp(fit.x[1]))


def probe(target, donor=0, receiver=1, **kwargs):
    """Return both optical readings for the same developed flash pair."""
    def amounts(rate):
        return flash(rate, growth(), donor, receiver, **kwargs)

    def error(rate):
        return bath.record_density(amounts(rate), receiver)[0]-target

    rate = brentq(error, 0., bath.SATURATED)
    a = amounts(rate)
    return dict(receiver_rate=rate, analytical=bath.record_density(a, receiver).tolist(),
                composite=r6.slide().measure(a)[:, receiver].tolist())


def neutral_rates(h):
    """Infer the prompt drives along the R7 daylight scale with growth on."""
    h = np.asarray(h, float)
    low, span = bath.limits()
    target = (r7.develop(np.repeat(h[..., None], 3, axis=-1))-low)/span
    drive = -np.log(np.clip(target, 1.e-14, 1.))/bath.records(bath.SPEED)
    for _ in range(64):
        drive = np.where(target <= 1.e-14, bath.SATURATED, drive)
        s = process(drive, growth()).remaining
        diff = bath.records(s)-target
        if np.max(abs(diff)) < 2.e-11:
            return drive
        # At fixed inhibition the logistic odds multiply by a constant.
        # Differentiate w.r.t. log prompt drive and update the bath next pass.
        dose = np.repeat(drive, 2, axis=-1)*bath.SPEED
        slope = bath.records(s*(1.-s)*dose/np.maximum(-np.expm1(-dose), 1.e-16))
        drive *= np.exp(np.clip(diff/np.maximum(slope, 1.e-14), -1.5, 1.5))
    raise ArithmeticError("Did not converge to the neutral calibration")
