"""Independent E100 R14. Undo development in the sensitivity measurement.

E-4000 specifies reciprocal energy for a *developed* layer at END 1.0.
Superposing those sensitivities before coupled development can count
cross-record effects twice. Infer a pre-development spectrum up to each
record's D55 scale. Report the discrepancy that normalization leaves.
"""
from dataclasses import replace
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np

from filmcomputer import spectra as sp
from research.e100 import camera as capture, r11, r13, skylight, spectral as spec

REVISION = "ektachrome100-independent-r14"
daylight = r13.daylight
meter = r11.meter
margin = r11.margin
develop = r11.develop


def identity():
    parent = r13.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def inverse_thresholds(response, sensitivities, initial):
    """Solve simultaneous single-wavelength threshold equations, in effective H.

    If j is active, incident energy 1/S[j] should bring dye j to one unit.
    The adjacent record k simultaneously receives H[k]*S[k]/S[j].
    Ratios cancel any common quadrature factor at each wavelength. Missing
    sensitivity is taken as zero, matching the original chart extraction.
    """
    s = np.asarray(sensitivities, float)
    if (s.ndim != 2 or s.shape[1] != 3 or not np.all(np.isfinite(s) & (s >= 0.))
            or np.any(s.max(axis=0) <= 0)):
        raise ValueError("Expected three sampled sensitivity curves")
    rows, channels = np.where(s > 0.)
    ratios = s[rows] / s[rows, channels, None]
    target = np.broadcast_to(initial, s.shape).copy().astype(float)
    target[s == 0.] = 0.
    if not np.all(np.isfinite(target)) or (target[s > 0.] <= 0.).any():
        raise ValueError("Expected finite positive initial doses")
    for _ in range(80):
        amounts = response(target[rows] * ratios)
        error = amounts[np.arange(len(rows)), channels] - 1.
        if abs(error).max() < 1.e-9:
            return target
        # Damped diagonal update in log dose, recomputing all interactions.
        target[rows, channels] *= np.exp(np.clip(error, -.6, .6))
    raise ArithmeticError("Coupled dye thresholds did not converge")


@lru_cache(maxsize=1)
def calibration():
    """Keep the 1 nm hats. Normalize the inferred responses on D55 as before."""
    s = spec.table(spec.charts.PATH.name)[:, 1:4]
    d55 = spec.lamp("D55")
    # 1 J/m² = 1000 erg/cm². 683 lm/W converts the unit-Y spectrum to power.
    h = inverse_thresholds(develop, s, .683 / (d55 @ s))
    latent = h * s / .683
    residual = d55 @ latent
    weights = latent / residual
    for value in (h, residual, weights):
        value.setflags(write=False)
    return h, residual, weights


def film_weights():
    return calibration()[2]


def chemistry():
    return dict(r11.chemistry(), sensitivity=REVISION,
                unnormalized_d55_gain=calibration()[1].tolist())


def material_fit(sensor, reference, weights):
    """Preserve R3 training colors, basis, regularization and hull exactly."""
    light = spec.light(reference)
    model = capture.fit(sensor, light)
    samples, mass = capture.materials()
    signals = (samples * light) @ sensor / (light @ sensor)
    white = light @ weights
    target = (samples * light) @ weights / white
    x = capture.terms(capture.log_ratios(signals), model.centers)
    xt = x.T * mass
    y = np.log2(target / signals[:, 1:2])
    coefficients = np.linalg.solve(xt @ x + .001 * np.eye(x.shape[1]), xt @ y)
    return replace(model, coefficients=coefficients, film_white=white)


def camera_fit(sensor, temperature, reference, weights):
    """Calibrate sky and materials against the same revised exposure integral."""
    white = spec.lamp(float(temperature))
    sky = skylight.fit(sensor, temperature)
    material = material_fit(sensor, reference, weights)
    bias = sky.bias
    if len(sky.locus):
        # Recreate the same mired-spaced sequence as R4. Select its retained
        # points by camera coordinates, including the neutral origin.
        count = min(32, max(1, int((1.e6 / temperature - 40.) * 10)))
        temps = 1.e6 / np.linspace(1.e6 / temperature, 40., count + 1)[1:]
        spectra = np.vstack([white, *(spec.lamp(float(t)) for t in temps)])
        signals = spectra @ sensor
        rgb = signals / signals[0]
        locus = capture.log_ratios(rgb) @ sky.axes
        keep = np.r_[True, np.diff(np.maximum.accumulate(locus[:, 0])) > 0.]
        if not np.allclose(sky.locus, locus[keep], atol=1.e-12, rtol=0.):
            raise ArithmeticError("Inconsistent sky sampling")
        base = material_fit(sensor, white, weights)
        bias = np.log2((spectra[keep] @ weights) / base.predict(rgb[keep]))
        bias[0] = 0.
    scene = replace(sky, material=material, bias=bias)
    return r13.fit(sensor, reference, scene)


def predictor(key, light):
    return camera_fit(spec.sensor_weights(key), light["kelvin"], light["spectrum"], film_weights())


def shared_table(weights):
    """The same D55 5 nm reduction used by R2 on the pinned RGB control."""
    interp = np.stack([np.interp(spec.NM, sp.WAVELENGTH, row) for row in np.eye(len(sp.WAVELENGTH))])
    bins = interp @ (spec.lamp("D55")[:, None] * weights)
    return sp.exposure_table(bins / sp._cie()[1][:, None], 0)


@lru_cache(maxsize=1)
def shared():
    return shared_table(film_weights())


def render(rgb, *, camera=None, light=None, view="lightbox", gate_mm=36., full_width=None,
           origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0.):
    if (camera is None) != (light is None):
        raise ValueError("Supply both camera and daylight data")
    if camera is None:
        def project(values):
            return sp.expose(np.maximum(values, 0.).astype(float), shared())
    else:
        project = predictor(camera, light).predict
    return r11._render(rgb, project, view=view, gate_mm=gate_mm, full_width=full_width,
                       origin=origin, grain=grain, diffusion=diffusion, seed=seed, ev=ev)
