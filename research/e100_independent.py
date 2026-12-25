"""Research E100 transparency from camera or Rec.2020 input to D50 viewing.

All optical and sensitometric arrays are drawn from Kodak E-4000. This module
never reads a released stock profile, a saved slide, or a comparison render.
"""
from dataclasses import dataclass
from functools import lru_cache
import hashlib
import io
import json
from pathlib import Path

import numpy as np
from scipy.optimize import least_squares
from scipy.spatial import ConvexHull

from filmcomputer import spectra as sp, photo
from filmcomputer.material import _gamut
from research import camera_fidelity as camera_lab, e100_spatial as spatial, e100_status
from research.e100_density_chart import HASHES as DENSITY_HASHES

REVISION = "ektachrome100-independent-r1"
PROFILES = {**DENSITY_HASHES, "status_a.json": e100_status.DIGEST,
            "e100_mtf.csv": spatial.MTF_SHA256,
            **{k: camera_lab.HASHES[k] for k in ("e100.csv", "x2d.csv", "q1.csv")}}


def data(name):
    buf = (camera_lab.LOCAL / name).read_bytes()
    if hashlib.sha256(buf).hexdigest() != PROFILES[name]:
        raise ValueError(f"Unexpected independent input {name}")
    return buf


def identity():
    # Include all production steps as well as the numerical calibration inputs.
    here = Path(__file__).parent
    code = [Path(__file__), here / "e100_proof.py", Path(sp.__file__), Path(photo.__file__),
            Path(spatial.__file__), Path(camera_lab.__file__), here / "camera_raw.py",
            Path(sp.__file__).with_name("material.py")]
    profiles = {k: hashlib.sha256(data(k)).hexdigest() for k in PROFILES}
    h = hashlib.sha256(json.dumps(profiles, sort_keys=True).encode())
    for path in code:
        h.update(hashlib.sha256(path.read_bytes()).digest())
    for array in (*sp._cie(), *camera_lab.lamps()[:1], camera_lab.patches()[0]):
        h.update(np.asarray(array, "<f8").tobytes())
    return dict(revision=REVISION, renderer_sha256=h.hexdigest(), profiles=profiles)


def status_weights():
    # The chart specifies Status A transmission densitometry. Interpolate the
    # instrument's log responses only over the tabulated wavelength range.
    channels = json.loads(data("status_a.json"))
    w = np.column_stack([10.**np.interp(sp.WAVELENGTH, list(map(int, c)), list(c.values()),
                                        left=-np.inf, right=-np.inf) for c in channels])
    return w / w.sum(axis=0)


@dataclass(frozen=True)
class Slide:
    log_h: np.ndarray
    amount: np.ndarray
    absorption: np.ndarray
    anchor: np.ndarray

    def develop(self, log_h):
        return np.column_stack([np.interp(v, self.log_h, d)
                                for v, d in zip(log_h.T, self.amount.T, strict=True)])

    def observer(self, view):
        d50 = sp._cie()[2]
        if view == "lightbox":
            return sp.observer(d50, sp.SRGB_TO_XYZ)
        if view == "lab_scan":
            # Adapt to the estimated clear support, while still counting it once.
            clear = 10.**(-self.amount[-1] @ self.absorption)
            return sp.observer(d50 * clear, sp.SRGB_TO_XYZ) / clear[:, None]
        raise ValueError("Expected lightbox or lab_scan")

    def transmit(self, amount, weights):
        return np.exp(amount @ (-np.log(10.) * self.absorption)) @ weights


@lru_cache(maxsize=1)
def slide():
    def load(name):
        return np.loadtxt(io.BytesIO(data(name)), delimiter=",", skiprows=1)
    dyes = load("e100_dyes.csv")
    response = load("e100_status_a.csv")
    # Reconcile the three separately drawn components with their measured sum.
    cm = dyes[:, 1:4].T
    cm *= dyes[:, 4] / cm.sum(axis=0)
    status = status_weights()

    def solve(target):
        def error(amount):
            trans = 10.**(-amount @ cm)
            return -np.log10(trans @ status) - target
        fit = least_squares(error, target, bounds=(0., 10.), gtol=1e-12)
        if not fit.success or abs(fit.fun).max() > 1e-6:
            raise ValueError("Dye amounts do not reproduce Status A")
        return fit.x

    # Undo cross-absorption at every neutral step. A tiny reversal in the darkest
    # part of the inferred magenta record is held to the running minimum.
    amounts = np.minimum.accumulate([solve(row) for row in response[:, 1:]], axis=0)
    s = Slide(response[:, 0], amounts, cm, np.zeros(3))
    scan = s.observer("lab_scan")

    def middle(log_h):
        return s.transmit(s.develop(log_h[None]), scan)[0] - .18
    # Fix the three log exposure origins once on achromatic 18% input. Never
    # measure the output of the released renderer or fit to a photograph.
    result = least_squares(middle, np.full(3, -.9), bounds=(s.log_h[0], s.log_h[-1]), gtol=1e-12)
    if not result.success or abs(result.fun).max() > 1e-7:
        raise ValueError("E100 gray anchor did not converge")
    return Slide(s.log_h, amounts, cm, result.x)


@lru_cache(maxsize=3)
def exposure_model(camera):
    sensitivity = camera_lab.curves("e100")
    if camera is None:
        return sp.exposure_table(sensitivity, 0)
    if camera not in camera_lab.CAMERAS:
        raise ValueError("Expected x2d, q1 or shared RGB")
    train = camera_lab.signals(camera_lab.patches()[0], camera_lab.lamps()[0])
    readings = train @ camera_lab.normalize(camera_lab.curves(camera))
    target = train @ camera_lab.normalize(sensitivity)
    fit = camera_lab.ExposureFit.train(readings, target)
    xy = camera_lab.features(readings)[0][:, :2]
    hull = ConvexHull(xy).equations
    if np.any(hull[:, 2] >= 0):
        raise ValueError("Camera training set does not enclose gray")
    return fit, hull[:, :2] / -hull[:, 2:]


def expose(rgb, camera):
    rgb = np.maximum(rgb, 0.).astype(float)
    model = exposure_model(camera)
    if camera is None:
        return sp.expose(rgb, model)
    # The file's camera WB supplies the neutral reference. Bound log-chroma
    # radially at the training hull so a missing channel cannot create a flare.
    fit, planes = model
    power = rgb.sum(axis=1, keepdims=True)
    safe = np.maximum(rgb, 1e-12)
    uv = np.log2(safe[:, [0, 2]] / safe[:, 1:2])
    uv /= np.maximum(1., (uv @ planes.T).max(axis=1, keepdims=True))
    bounded = np.ones_like(safe)
    bounded[:, [0, 2]] = np.exp2(uv)
    return fit.predict(bounded) * (power / bounded.sum(axis=1, keepdims=True))


def margin(full_width, gate_mm):
    return spatial.margin(spatial.pitch_um(full_width, gate_mm))


def render(rgb, *, view="lightbox", gate_mm=36, full_width=None, origin=(0, 0),
           grain=1., diffusion=1., seed=137, ev=0., camera=None):
    """Develop in bounded strips. The returned image is display-linear sRGB."""
    if rgb.ndim != 3 or rgb.shape[2] != 3 or min(rgb.shape) < 1:
        raise ValueError("Expected a nonempty H × W × 3 image")
    if diffusion not in (0, 1) or not 0 <= grain <= 2 or not -8 <= ev <= 8:
        raise ValueError("Invalid E100 settings")
    h, w = rgb.shape[:2]
    pitch = spatial.pitch_um(full_width or max(h, w), gate_mm)
    pad = spatial.margin(pitch) if diffusion else 0
    s = slide()
    observer = s.observer(view)
    out = np.empty(rgb.shape, dtype=np.float32)
    # Keep enough halo around each stripe for separable film spread.
    stripe = max(64, 1600000 // w)
    for y in range(0, h, stripe):
        end = min(h, y + stripe)
        top, bottom = max(0, y - pad), min(h, end + pad)
        field = np.empty((bottom - top, w, 3), dtype=np.float32)
        flat = field.reshape(-1, 3)
        source = rgb[top:bottom].reshape(-1, 3)
        for i in range(0, len(source), 32768):
            values = source[i:i+32768]
            if not np.isfinite(values).all():
                raise ValueError("Nonfinite input")
            flat[i:i+32768] = expose(values, camera)
        if diffusion:
            field = spatial.spread(field, pitch)
        exposed = field[y-top:end-top].reshape(-1, 3)
        dst = out[y:end].reshape(-1, 3)
        if grain:
            noise = spatial.granularity((end-y, w), pitch, seed=seed, origin=(origin[0]+y, origin[1]))
            transmission = 10.**(-grain * noise.reshape(-1, 1))
        for i in range(0, len(exposed), 16384):
            tile = slice(i, i + 16384)
            log_h = np.log10(np.maximum(exposed[tile].astype(float), 1e-12) / .18)
            amount = s.develop(log_h + s.anchor + ev * np.log10(2.))
            light = s.transmit(amount, observer)
            if grain:
                light *= transmission[tile]
            dst[tile] = _gamut(light)
    return out
