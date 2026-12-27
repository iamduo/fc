"""Bounded-memory reference render for independent E100 R2.

Camera input is linear, balanced against the specified illuminant. The shared
control uses the application's D55 Rec.2020 input. Neither path reads any
released film profiles. Keep the spectral slide separate from display mapping.
"""
from functools import lru_cache
import hashlib
import json
from pathlib import Path

import colour
import numpy as np

from filmcomputer import photo, spectra as sp
from research import e100_spatial as spatial
from research.e100 import camera as cameras, detail, film, grain as texture, spectral as spec

REVISION = "ektachrome100-independent-r2"


def identity():
    """Bind the numerical reference, decoder, source arrays and color standards."""
    here = Path(__file__).parent
    code = [here / f"{name}.py" for name in (
        "charts", "natural", "spectral", "camera", "film", "grain", "detail", "render", "proof")]
    code += [here.parent / f"{name}.py" for name in (
        "e100_chart", "e100_density_chart", "e100_status", "e100_spatial",
        "camera_raw", "camera_fidelity", "e100_proof")]
    code += [Path(sp.__file__), Path(photo.__file__)]
    profiles = {name: hashlib.sha256(spec.checked(name)).hexdigest() for name in spec.INPUTS}
    h = hashlib.sha256(json.dumps(profiles, sort_keys=True).encode())
    for path in code:
        h.update(hashlib.sha256(path.read_bytes()).digest())
    basis = colour.colorimetry.SDS_BASIS_FUNCTIONS_CIE_ILLUMINANT_D_SERIES
    data = colour.temperature.robertson1968.DATA_ISOTEMPERATURE_LINES_ROBERTSON1968
    for array in (*sp._cie(), spec.observer_xyz(), spec.lamp("D50"), spec.lamp("D55"),
                  cameras.patches(), *(b.values for b in basis.values()), data):
        h.update(np.asarray(array, "<f8").tobytes())
    return dict(revision=REVISION, renderer_sha256=h.hexdigest(), profiles=profiles)


@lru_cache(maxsize=1)
def shared_model():
    """Fold 1 nm exposure weights into the shared reconstruction's 5 nm samples."""
    interp = np.stack([np.interp(spec.NM, sp.WAVELENGTH, row) for row in np.eye(len(sp.WAVELENGTH))])
    weights = interp @ (spec.lamp("D55")[:, None] * spec.film_weights())
    return sp.exposure_table(weights / sp._cie()[1][:, None], 0)


def exposure_function(camera, illuminant):
    if camera is None:
        if illuminant is not None:
            raise ValueError("Shared Rec.2020 input is already referred to D55")
        table = shared_model()
        return lambda values: sp.expose(np.maximum(values, 0.).astype(float), table)
    lamp = spec.lamp("D55") if illuminant is None else spec.light(illuminant)
    return cameras.fit(spec.sensor_weights(camera), lamp).predict


def screen(rgb):
    """Same luminance-preserving chroma shoulder as the released sRGB display.

    The explicit display formula keeps this experiment independent of the
    stock loader. The physical model itself returns unclipped transmission.
    """
    y = np.clip(rgb @ sp.SRGB_TO_XYZ[1], 0., 1.)
    color = rgb - y[:, None]
    reach = np.maximum(color.max(1) / np.maximum(1 - y, 1.e-12),
                       -color.min(1) / np.maximum(y, 1.e-12))
    shoulder = np.maximum(reach - .85, 0.)
    scale = 1 - shoulder**2 / np.maximum((.15 + shoulder) * reach, 1.e-24)
    return np.clip(y[:, None] + scale[:, None] * color, 0., 1.)


def margin(full_width, gate_mm=36):
    return detail.margin(spatial.pitch_um(full_width, gate_mm))


def _strips(rgb, project, pitch, diffusion):
    """Keep exact optical neighbors at every strip boundary, reusing the overlap."""
    h, w = rgb.shape[:2]
    pad = detail.margin(pitch) if diffusion else 0
    stripe = max(64, 1800000 // w)
    overlap = np.empty((0, w, 3), np.float32)
    for y in range(0, h, stripe):
        end = min(h, y + stripe)
        top, bottom = max(0, y - pad), min(h, end + pad)
        field = np.empty((bottom - top, w, 3), dtype=np.float32)
        field[:len(overlap)] = overlap
        source = rgb[top+len(overlap):bottom].reshape(-1, 3)
        output = field[len(overlap):].reshape(-1, 3)
        for i in range(0, len(source), 32768):
            index = slice(i, i+32768)
            if not np.isfinite(source[index]).all():
                raise ValueError("Nonfinite input")
            output[index] = project(source[index])
        overlap = field[max(0, end-pad)-top:].copy()
        if diffusion:
            field = detail.spread(field, pitch)
        yield y, field[y-top:end-top]


def render(rgb, *, view="lightbox", gate_mm=36, full_width=None, origin=(0, 0),
           grain=1., diffusion=1., seed=137, ev=0., camera=None, illuminant=None,
           backlight=None, gray_h=film.GRAY_H, master=None):
    """Develop into display-linear sRGB. Crop origin is (y,x) in native pixels."""
    rgb = np.asarray(rgb)
    if rgb.ndim != 3 or rgb.shape[2] != 3 or min(rgb.shape) < 1:
        raise ValueError("Expected nonempty H × W × 3 input")
    h, w = rgb.shape[:2]
    width = max(h, w) if full_width is None else full_width
    if (len(origin) != 2 or not all(isinstance(v, (int, np.integer)) and v >= 0 for v in origin)
            or max(origin[0]+h, origin[1]+w) > width):
        raise ValueError("Expected crop within the full image long edge")
    if diffusion not in (0, 1) or not 0 <= grain <= 2:
        raise ValueError("Invalid E100 finish")
    pitch = spatial.pitch_um(width, gate_mm)
    detail.margin(pitch)
    project = exposure_function(camera, illuminant)
    if master is not None and (master.shape != rgb.shape or master.dtype != np.float64):
        raise ValueError("Expected an H × W × 3 double precision dye master")
    slide = film.slide()
    weights = slide.observer(view, backlight)
    out = np.empty(rgb.shape, dtype=np.float32)
    for y, layers in _strips(rgb, project, pitch, diffusion):
        amount = slide.develop(film.exposures(layers, ev, gray_h))
        if master is not None:
            master[y:y+len(amount)] = amount
        _illuminate(amount, weights, out[y:y+len(amount)], pitch, seed, grain, (origin[0]+y, origin[1]))
    return out


def _illuminate(amount, weights, out, pitch, seed, grain, origin):
    if grain:
        noise = texture.fields(amount.shape, pitch, seed=seed, origin=origin).reshape(-1, 3)
    dst = out.reshape(-1, 3)
    flat = amount.reshape(-1, 3)
    for i in range(0, len(flat), 4096):
        index = slice(i, i + 4096)
        transmission = texture.transmit(flat[index], pitch, noise[index] if grain else None, grain)
        dst[index] = screen(transmission @ weights)


def relight(master, *, backlight=None, view="lightbox", gate_mm=36, grain=1., seed=137):
    """Project a full-frame master through another lamp without developing again."""
    if (master.ndim != 3 or master.shape[-1] != 3 or min(master.shape) < 1
            or master.dtype != np.float64 or not 0 <= grain <= 2):
        raise ValueError("Invalid E100 master or viewing settings")
    pitch = spatial.pitch_um(max(master.shape[:2]), gate_mm)
    weights = film.slide().observer(view, backlight)
    out = np.empty(master.shape, dtype=np.float32)
    step = max(64, 1800000 // master.shape[1])
    for y in range(0, len(master), step):
        amount = master[y:y+step]
        if not np.isfinite(amount).all() or np.any(amount < 0):
            raise ValueError("Invalid dye quantities")
        _illuminate(amount, weights, out[y:y+step], pitch, seed, grain, (y, 0))
    return out
