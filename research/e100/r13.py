"""Independent E100 R13. Let color ambiguity limit the weight given to sky.

Keep R12's material and light estimates, using only the same 922 training
spectra and CIE daylights. There is no segmentation, intensity threshold,
or sample from a photograph. Work in log ratios so scaling commutes.
"""
from dataclasses import dataclass, replace
import hashlib
from pathlib import Path

import numpy as np
from scipy.special import ndtr

from research.e100 import camera as capture, r11, r12, skylight, spectral as spec
from research.e100 import render as r2

REVISION = "ektachrome100-independent-r13"
daylight = r12.daylight
chemistry = r11.chemistry
meter = r11.meter
margin = r11.margin
develop = r11.develop


def identity():
    parent = r12.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def support(sensor, reference, sky):
    """Local mass at each knot of the camera daylight locus.

    Give one vote each to the chart, Derby, Keele and a uniform line of
    cooler daylights. Use an isotropic kernel half the width of the R3
    material basis. For the sky integrate a tangent-line approximation
    over the finite length. This is a prior, not a learned frequency.
    """
    if not len(sky.locus):
        return np.empty(0)
    surfaces, weights = capture.materials()
    rgb = (surfaces * reference) @ sensor / (reference @ sensor)
    points = capture.log_ratios(rgb) @ sky.axes
    distance = ((sky.locus[:, None, :] - points[None, :, :])**2).sum(axis=2)
    width = .20
    material = np.exp(-.5*distance/width**2) @ weights / (2*np.pi*width**2)
    x = sky.locus[:, 0]
    along = (ndtr(x/width) - ndtr((x-x[-1])/width)) / x[-1]
    light = along / (np.sqrt(2*np.pi)*width)
    return light / (light + 3*material)


@dataclass(frozen=True)
class Mixture(skylight.Daylight):
    confidence: np.ndarray
    gain: float

    def correction(self, uv):
        if not len(self.locus):
            return np.zeros((len(uv), 3))
        along, across = (uv @ self.axes).T
        x, y = self.locus.T
        transverse = across - np.interp(along, x, y)
        beyond = np.maximum(along - x[-1], 0.)
        # Tighter than R4 to protect blue objects just outside the sky band.
        variance = .025**2 + (.10 * np.clip(along, 0., x[-1]))**2
        likelihood = np.exp(-.5*(transverse**2/variance + (beyond/.30)**2))
        weight = self.gain * likelihood * np.interp(along, x, self.confidence)
        delta = np.column_stack([np.interp(along, x, c) for c in self.bias.T])
        return weight[:, None] * delta


def safe_gain(model):
    """Bound a single coefficient for the whole sensor and illuminant.

    Probe the locus, the spaces between its knots and the tapered wings
    inside the training hull. Keep a margin in the color Jacobian and
    increasing same-channel responses. These sampled checks are not a
    proof for all camera colors. Check a separate full grid in the audit.
    """
    if not len(model.locus):
        return 1.
    x, y = model.locus.T
    a = np.r_[np.linspace(x[:-1], x[1:], 4, endpoint=False, axis=1).ravel(),
              x[-1] + np.linspace(0., 1.2, 81), x[1:]-2.e-5]
    b = np.sqrt(.025**2 + (.10*np.clip(a, 0., x[-1]))**2)
    aa = np.broadcast_to(a, (49, len(a)))
    bb = np.interp(a, x, y) + np.linspace(-4., 4., 49)[:, None]*b
    uv = np.column_stack((aa.ravel(), bb.ravel())) @ model.axes.T
    uv = uv[(uv @ model.material.boundary.T).max(1) < 1.]

    def gradient(fn):
        z = fn(uv)
        return np.stack([(fn(uv+u*1.e-5)-z)*1.e5 for u in np.eye(2)])

    material = gradient(lambda v: capture.terms(v, model.material.centers)
                        @ model.material.coefficients)
    delta = gradient(model.correction)

    def slopes(pair):
        dx, dy = pair
        jac = ((dx[:, 0]-dx[:, 1])*(dy[:, 2]-dy[:, 1])
               - (dy[:, 0]-dy[:, 1])*(dx[:, 2]-dx[:, 1]))
        return np.stack([jac, dx[:, 0], 1.-dx[:, 1]-dy[:, 1], dy[:, 2]])

    lower = .20 * slopes(material)
    if (lower <= 0.).any():
        raise ValueError("Unstable camera model before the sky term")
    if np.all(slopes(material + delta) >= lower):
        return 1.
    # Keep a tested feasible endpoint. The other endpoint always fails.
    low, high = 0., 1.
    for _ in range(14):
        mid = (low + high) / 2
        if np.all(slopes(material + mid*delta) >= lower):
            low = mid
        else:
            high = mid
    return low


def fit(sensor, reference, sky):
    """Supply R4's relative daylight sequence as in R12, with its material fit."""
    confidence = support(sensor, spec.light(reference), sky)
    confidence.setflags(write=False)
    full = Mixture(sky.material, sky.axes, sky.locus, sky.bias, confidence, 1.)
    return replace(full, gain=safe_gain(full))


def predictor(key, light):
    return fit(spec.sensor_weights(key), light["spectrum"], r12.predictor(key, light))


def render(rgb, *, camera=None, light=None, view="lightbox", gate_mm=36., full_width=None,
           origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0.):
    if (camera is None) != (light is None):
        raise ValueError("Supply both camera and daylight data")
    project = (r2.exposure_function(None, None) if camera is None
               else predictor(camera, light).predict)
    return r11._render(rgb, project, view=view, gate_mm=gate_mm, full_width=full_width,
                       origin=origin, grain=grain, diffusion=diffusion, seed=seed, ev=ev)
