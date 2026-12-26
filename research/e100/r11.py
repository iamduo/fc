"""Independent E100 R11. Register slow/fast development rates, before inhibition.

Use R7's monotone input measurements, never its fitted change of odds. Calibrate
one rate multiplier per record using the *individual* E-4000 dye spectra, with
unit geometric mean. Keep R8's historical coating and inhibition strength, and
R10A's exposure conversion, camera reconstruction, optics and noise field.
"""
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from research import e100_spatial as spatial
from research.e100 import film, r3, r6, r7, r8, r10a, r10_grain, reversal
from research.e100 import render as r2

REVISION = "ektachrome100-independent-r11"
daylight = r10a.daylight
predictor = r10a.predictor
meter = r10a.meter
margin = r8.margin


def identity():
    parent = r10a.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def _steps():
    return r7.formation().steps


def unscaled(h):
    """Effective dye amounts before registration on an equal-H ladder."""
    values = np.asarray(h, float)
    return _steps().develop(np.repeat(values[..., None], 3, axis=-1))


def infer_rates(amounts):
    """Invert the six-coat R8 process at a prescribed C/M/Y triplet.

    The Jacobian approximation freezes the inhibitor history for one update.
    Each iteration recomputes the inhibitor transport with the updated rates.
    """
    clear, span = reversal.limits()
    wanted = (np.asarray(amounts, float) - clear) / span
    if (wanted.ndim < 1 or wanted.shape[-1] != 3 or not wanted.size
            or not np.all((wanted >= -1.e-12) & (wanted <= 1. + 1.e-12))):
        raise ValueError("Outside the measured dye bounds")
    wanted = np.clip(wanted, 0., 1.)
    rate = -np.log(np.maximum(wanted, 1.e-14)) / reversal.records(reversal.SPEED)
    for _ in range(64):
        rate = np.where(wanted <= 1.e-14, reversal.SATURATED, rate)
        remaining = reversal.process(rate, reversal.inhibition()).remaining
        error = reversal.records(remaining) - wanted
        if abs(error).max() < 2.e-11:
            return rate
        slope = reversal.records(-remaining * np.log(np.maximum(remaining, 1.e-100)))
        rate *= np.exp(np.clip(error/np.maximum(slope, 1.e-14), -1.5, 1.5))
    raise ArithmeticError("Failed to invert the neutral development rates")


@lru_cache(maxsize=1)
def registration():
    """The unit dye mixture has no specified H. Use relative rates only.

    Solve for one H such that the three rate ratios multiply to one. This
    removes a common gain from the new parameters. It does not establish that
    an actual gray card makes the published unit mixture at this exposure.
    """
    unit = infer_rates(np.ones(3))
    steps = _steps()
    # Locate the interval where all three observed reactions reach unit dye.
    roots = np.array([np.interp(1., a[::-1], steps.log_h[::-1]) for a in steps.amounts.T])

    def gain(x):
        return unit / infer_rates(unscaled(10.**x))

    anchor = brentq(lambda x: np.log(gain(x)).sum(), roots.min(), roots.max())
    ratios = gain(anchor)
    ratios.setflags(write=False)
    return anchor, ratios


def chemistry():
    x, gains = registration()
    return dict(r8.chemistry(), neutral=REVISION, unit_h=float(10.**x),
                rate_ratios=gains.tolist())


def rates(h):
    return infer_rates(unscaled(h)) * registration()[1]


def direct_neutral(h):
    """Reference integration. This takes common scalar H values, one per ray."""
    return reversal.process(rates(h), reversal.inhibition()).amounts


@lru_cache(maxsize=1)
def neutral_curve():
    """Resolve the response between knots, especially near clear film."""
    x = r8.grid()
    fine = np.linspace(x[:-1], x[1:], 16, endpoint=False, axis=1).ravel()
    x = np.unique(np.r_[fine, x[-1], registration()[0]])
    amounts = direct_neutral(10.**x)
    amounts[[0, -1]] = _steps().amounts[[0, -1]]
    if np.max(np.diff(amounts, axis=0)) > 1.e-8:
        raise ArithmeticError("Development reversed on the neutral ladder")
    x.setflags(write=False)
    amounts.setflags(write=False)
    return film.Transparency(x, amounts, _steps().basis)


@lru_cache(maxsize=1)
def response():
    """Build the rate-coupled residual on R8's grid. Preserve its diagonal."""
    h = 10.**r8.grid()
    drives = rates(h)
    neutral = reversal.process(drives, reversal.inhibition()).amounts
    n = len(h)
    delta = np.empty((n, n, n, 3))
    j, k = np.indices((n, n))
    for start in range(0, n, 4):
        part = delta[start:start+4]
        i = np.arange(start, start+len(part))[:, None, None]
        for c, index in enumerate((i, j, k)):
            part[..., c] = drives[index, c]
        sim = reversal.process(part.reshape(-1, 3), reversal.inhibition())
        part[:] = sim.amounts.reshape(part.shape)
        for c, index in enumerate((i, j, k)):
            part[..., c] -= neutral[index, c]
    d = np.arange(n)
    if not np.isfinite(delta).all() or abs(delta[d, d, d]).max() > 1.e-8:
        raise ArithmeticError("Invalid coupled development table")
    delta[d, d, d] = 0.
    delta.setflags(write=False)
    return delta.reshape(-1, 3)


def develop(h, *, coupled=True):
    """Effective layer doses in lux seconds to developed dye amounts."""
    values = np.asarray(h, dtype=float)
    a = neutral_curve().develop(values)
    if coupled:
        out = a.reshape(-1, 3)
        flat = values.reshape(-1, 3)
        for i in range(0, len(flat), 131072):
            s = slice(i, i+131072)
            out[s] += r8._difference(flat[s], response())
        dark, clear = _steps().amounts[[0, -1]]
        np.clip(out, clear, dark, out=out)
    return a


def _render(rgb, project, *, view, gate_mm, full_width, origin, grain, diffusion, seed, ev):
    """Develop the calibrated input and project with the frozen R10A finish."""
    h, w, _ = r3._shape(rgb)
    edge = max(h, w) if full_width is None else full_width
    if (len(origin) != 2 or not all(isinstance(i, (int, np.integer)) and i >= 0 for i in origin)
            or max(origin[0]+h, origin[1]+w) > edge or diffusion not in (0, 1)
            or not 0 <= grain <= 2 or not isinstance(seed, (int, np.integer))
            or not 0 <= seed < 2**64):
        raise ValueError("Invalid crop or finish")
    pitch = spatial.pitch_um(edge, gate_mm)
    margin(edge, gate_mm)
    weights = r6.slide().observer(view)
    reference = meter()
    gray_h = reference["h_m"] * film.GRAY / reference["meter_level"]
    out = np.empty((h, w, 3), np.float32)
    for y, layers in r2._strips(rgb, project, pitch, diffusion):
        amounts = develop(film.exposures(layers, ev, gray_h))
        if grain:
            z = r10_grain.fields(amounts.shape, pitch, seed=seed,
                                  origin=(origin[0]+y, origin[1])).reshape(-1, 3)
        flat = amounts.reshape(-1, 3)
        dst = out[y:y+len(amounts)].reshape(-1, 3)
        for i in range(0, len(flat), 4096):
            part = slice(i, i+4096)
            t = r10_grain.transmit(flat[part], pitch, z[part] if grain else None, grain)
            dst[part] = r2.screen(t @ weights)
    return out


def render(rgb, *, camera=None, light=None, view="lightbox", gate_mm=36., full_width=None,
           origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0.):
    if (camera is None) != (light is None):
        raise ValueError("Supply both camera and daylight data")
    project = (r2.exposure_function(None, None) if camera is None
               else predictor(camera, light).predict)
    return _render(rgb, project, view=view, gate_mm=gate_mm, full_width=full_width,
                   origin=origin, grain=grain, diffusion=diffusion, seed=seed, ev=ev)
