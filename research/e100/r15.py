"""R15. An upper stress case for the E100 blue-layer interaction.

Test whether all the absolute END discrepancy on the blue record could
come from additional inhibition arriving from the other two records.
Use one coefficient inferred from Kodak's blue integral. Do not interpret
that coefficient as a separately measured material property.
"""
from dataclasses import dataclass
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from filmcomputer import spectra as sp
from research import e100_spatial as spatial
from research.e100 import film, r3, r6, r8, r10_grain, r11, r14, reversal as rev
from research.e100 import render as r2, spectral as spec

REVISION = "ektachrome100-independent-r15"
daylight = r14.daylight
meter = r11.meter
margin = r11.margin


def identity():
    parent = r14.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def process(rate, gain, *, steps=rev.STEPS, reach=1.):
    """Track the part of the mobile inventory released outside the blue record.

    Each incoming ion is counted once. The second field is a tracer, not
    additional mass. Its multiplier represents unresolved activity in
    the receiver, e.g. co-released agents. Pure iodide has no memory of
    its origin. gain=1 recovers R8 exactly.
    """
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
        tracer = (remote + released*donors) @ half
    escaped = ((1.-remaining)*inventory-mobile).sum(axis=-1)
    return rev.Development(remaining, mobile, escaped)


def invert(amounts, gain, *, steps=rev.STEPS, reach=1.):
    """Keep measured neutral development fixed while changing the coupling."""
    clear, span = rev.limits()
    wanted = np.clip((amounts-clear)/span, 0., 1.)
    rate = -np.log(np.maximum(wanted, 1.e-14)) / rev.records(rev.SPEED)
    for _ in range(100):
        rate = np.where(wanted <= 1.e-14, rev.SATURATED, rate)
        left = process(rate, gain, steps=steps, reach=reach).remaining
        error = rev.records(left) - wanted
        if abs(error).max() < 2.e-11:
            return rate
        slope = rev.records(-left*np.log(np.maximum(left, 1.e-100)))
        rate *= np.exp(np.clip(error/np.maximum(slope, 1.e-14), -1.5, 1.5))
    raise ArithmeticError("Failed to invert the receiver response")


def single_blue(dose, gain, *, steps=rev.STEPS, reach=1.):
    """Expose just blue at a fixed dose relative to the R11 neutral scale."""
    ref = r11.neutral_curve().develop(np.full(3, dose))
    drive = invert(ref, gain, steps=steps, reach=reach)
    drive[:2] = 0.
    return process(drive, gain, steps=steps, reach=reach).amounts[2]


def fit_blue(dose, *, steps=rev.STEPS, reach=1.):
    def error(gain):
        return single_blue(dose, gain, steps=steps, reach=reach) - 1.
    return brentq(error, .1, 12., xtol=1.e-9)


@lru_cache(maxsize=1)
def gain():
    blue = spec.table(spec.charts.PATH.name)[:, 3]
    return fit_blue(.683 / (spec.lamp("D55") @ blue))


@dataclass(frozen=True)
class Coating:
    multiplier: float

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

    def develop(self, h):
        values = np.asarray(h, dtype=float)
        a = r11.neutral_curve().develop(values)
        out = a.reshape(-1, 3)
        flat = values.reshape(-1, 3)
        for i in range(0, len(flat), 131072):
            s = slice(i, i+131072)
            out[s] += r8._difference(flat[s], self.response())
        dark, clear = r11.neutral_curve().amounts[[0, -1]]
        np.clip(out, clear, dark, out=out)
        return a

    @lru_cache(maxsize=3)
    def calibration(self):
        s = spec.table(spec.charts.PATH.name)[:, 1:4]
        d55 = spec.lamp("D55")
        h = r14.inverse_thresholds(self.develop, s, .683 / (d55 @ s))
        latent = h * s / .683
        residual = d55 @ latent
        weights = latent / residual
        for value in (h, residual, weights):
            value.setflags(write=False)
        return h, residual, weights

    def predictor(self, key, light):
        return r14.camera_fit(spec.sensor_weights(key), light["kelvin"],
                              light["spectrum"], self.calibration()[2])

    @lru_cache(maxsize=3)
    def shared(self):
        return r14.shared_table(self.calibration()[2])

    def render(self, rgb, *, camera=None, light=None, view="lightbox", gate_mm=36., full_width=None,
               origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0.):
        if (camera is None) != (light is None):
            raise ValueError("Supply both camera and daylight data")
        if camera is None:
            def project(values):
                return sp.expose(np.maximum(values, 0.).astype(float), self.shared())
        else:
            project = self.predictor(camera, light).predict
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
            amounts = self.develop(film.exposures(layers, ev, gray_h))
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


def coating():
    return Coating(gain())


def chemistry():
    return dict(r11.chemistry(), sensitivity=REVISION, remote_blue_activity=gain(),
                unnormalized_d55_gain=coating().calibration()[1].tolist())


def film_weights():
    return coating().calibration()[2]


def develop(h):
    return coating().develop(h)


def predictor(key, light):
    return coating().predictor(key, light)


def render(rgb, **options):
    return coating().render(rgb, **options)
