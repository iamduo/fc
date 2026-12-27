"""Archival vector-PDF Under Review slide stocks built on frozen primitives.

Kept separate from material.py, stocks.py, emulsions.py, papers.py, balance.py,
and review.py so all 13 released stocks and all 20 prior Under Review stocks
keep bit-identical hashes.

Stocks built here (from official Fujifilm AF3-xxxE and Kodak E-163 / E-88
native vector PDFs + Wolf Faust IT8.7/1 clear-base spectra):
  - astia100f:     Fujichrome Astia 100F Professional [RAP100F] (E-6, ISO 100, RMS 7)
  - provia400x:    Fujichrome Provia 400X Professional [RXP] (E-6, ISO 400, RMS 11)
  - t64:           Fujichrome T64 Professional [RTP] (E-6, ISO 64, 3200 K Tungsten, RMS 7)
  - e100vs:        Kodak Professional Ektachrome E100VS (E-6, ISO 100, RMS 11)
  - kodachrome25:  Kodak Kodachrome 25 (K-14, ISO 25, RMS 9)
  - kodachrome200: Kodak Kodachrome 200 (K-14, ISO 200, RMS 16)
"""
from __future__ import annotations

from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator

from . import grain_v2, material, optics, spectra as sp, stocks
from .slide_stocks_data import SLIDE_DATA
from .types import Controls

ARCHIVE_SLIDES = tuple(SLIDE_DATA.keys())
ARCHIVE_SLIDE_SET = frozenset(ARCHIVE_SLIDES)
TUNGSTEN_SLIDES = frozenset(k for k, v in SLIDE_DATA.items() if v['tungsten'])


def is_archive_slide(stock: str) -> bool:
    return stock in ARCHIVE_SLIDE_SET


def is_tungsten(stock: str) -> bool:
    return stock in TUNGSTEN_SLIDES


def has_one_light_enlarger(stock: str) -> bool:
    return False


def uses_lab_timing(stock: str) -> bool:
    return False


def default_paper(stock: str) -> str | None:
    return None


def profile_paths(stock: str) -> dict[str, Path]:
    # Self-contained numerical tables live inside slide_stocks_data.py (hashed
    # directly into fingerprint), matching original01 / neutral snapshot behavior.
    if stock not in ARCHIVE_SLIDE_SET:
        raise ValueError(f'Unknown archival slide stock {stock!r}')
    return {}


def profile_names(stock: str) -> tuple[str, ...]:
    if stock not in ARCHIVE_SLIDE_SET:
        raise ValueError(f'Unknown archival slide stock {stock!r}')
    return ()


@lru_cache(maxsize=16)
def optic(stock: str) -> optics.Optics:
    o = SLIDE_DATA[stock]['optics']
    return optics.Optics(
        tuple(o[0]), tuple(o[1]), tuple(o[2]), tuple(o[3]), tuple(o[4]),
        float(o[5]), float(o[6]), float(o[7]), float(o[8]), float(o[9]),
    )


def reference_white(stock: str) -> np.ndarray:
    if stock in TUNGSTEN_SLIDES:
        return stocks._normalized_illuminant(stocks._TUNGSTEN_K)
    return sp._cie()[1]


@lru_cache(maxsize=16)
def film_layer(stock: str) -> tuple[material.Layer, float]:
    d = SLIDE_DATA[stock]
    sens = 10.0 ** np.asarray(d['sens_log'], dtype=float)
    dyes = np.asarray(d['dyes'], dtype=float)
    base = np.asarray(d['base'], dtype=float)
    x_rel = np.asarray(d['x_rel'], dtype=float)
    conc = np.asarray(d['conc'], dtype=float)

    x_full = np.linspace(-3.0, 4.0, 256)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    for c in range(3):
        y_c = conc[:, c]
        interp = PchipInterpolator(x_rel, y_c)
        lo_m = x_full <= x_rel[0]
        mid_m = (x_full > x_rel[0]) & (x_full <= x_rel[-1])
        hi_m = x_full > x_rel[-1]
        d_full[mid_m, c] = np.maximum(interp(x_full[mid_m]), 0.0)
        sl_lo = min((y_c[3] - y_c[0]) / (x_rel[3] - x_rel[0]), -1e-4)
        headroom = float(np.clip(-sl_lo * 0.45, 0.04, 0.30))
        d_full[lo_m, c] = y_c[0] + headroom * (1.0 - np.exp(sl_lo * (x_rel[0] - x_full[lo_m]) / headroom))
        sl_hi = min((y_c[-1] - y_c[-4]) / (x_rel[-1] - x_rel[-4]), -1e-4)
        tail = max(float(y_c[-1]), 1e-4)
        d_full[hi_m, c] = y_c[-1] * np.exp(sl_hi * (x_full[hi_m] - x_rel[-1]) / tail)
        d_full[:, c] = np.minimum.accumulate(d_full[:, c])

    return material._layer(sens, dyes, base, x_full, d_full, True), float(d['strength'])


@lru_cache(maxsize=16)
def process(stock: str) -> material.Process:
    film, strength = film_layer(stock)
    view = sp.viewing(film.base)

    def see(x):
        return material._transmit(film.develop(x[None, :]), film.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)

    def view_at(x):
        return np.log2(see(grey + x))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    correction = np.linalg.solve(tangent, material._BIAS)
    return material.Process(film, None, view, grey, None, None, strength, correction)


def exposure_table(stock: str, sensitivity: np.ndarray, spectrum: int = 0, filter_81c: bool = False) -> np.ndarray:
    if stock in TUNGSTEN_SLIDES:
        i, j, _, s = sp.reconstruction(spectrum)
        weights = sp._cie()[1][:, None] * sensitivity
        if filter_81c:
            weights = weights * (sp.wratten_81c() * np.exp2(1.0 / 3.0))[:, None]
        denom = (reference_white(stock)[:, None] * sensitivity).sum(axis=0)
        out = np.zeros((sp.N + 2, sp.N + 2, 3))
        out[i, j] = s @ weights / denom
        return out
    return sp.exposure_table(sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=48)
def table(stock: str, spectrum: int = 0, filter_81c: bool = False) -> np.ndarray:
    return exposure_table(stock, process(stock).film.sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=None)
def fingerprint(stock: str, *, accelerated: bool = False) -> str:
    h = hashlib.sha256(stock.encode())
    deps = (
        Path(__file__),
        Path(__file__).with_name('slide_stocks_data.py'),
        Path(material.__file__),
        Path(sp.__file__),
        Path(optics.__file__),
        Path(grain_v2.__file__),
    )
    for f in deps:
        h.update(f.read_bytes())
    for spectrum in sp._cie():
        h.update(np.asarray(spectrum, '<f8').tobytes())
    ref_digest = h.hexdigest()
    if not accelerated:
        return ref_digest
    from . import fast
    ah = hashlib.sha256(ref_digest.encode())
    ah.update(fast._SOURCE.read_bytes())
    ah.update(Path(fast.__file__).read_bytes())
    return ah.hexdigest()


def forward(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False):
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    p = process(stock)
    tbl = table(stock, spectrum, filter_81c)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.0), tbl)
        return material._finish(material._density(exposed, p, controls, bias), p, controls, bias)

    if len(a) <= material._TILE:
        return run(a).reshape(x.shape)
    out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
    for start in range(0, len(a), material._TILE):
        v = a[start:start + material._TILE]
        out[start:start + len(v)] = run(v)
    return out.reshape(x.shape)


@lru_cache(maxsize=16)
def prepared(stock: str, view_grid: int = 81):
    from . import fast
    p = process(stock)
    fcurve, fmax = fast._curves(p.film)
    pinv = fast._f(1.0 / fmax)
    view = np.empty((view_grid ** 3, 3), float)
    observer = p.view @ sp.SRGB_TO_XYZ.T
    for offset, slab in fast._transmission(p.film, view_grid, fmax):
        view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return (p, fast._quad(table(stock, 0)), fcurve, pinv, fmax, None,
            fcurve, pinv, fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


def add_noise(region, origin, shape, stock: str, seed, amount, pitch, maximum):
    from scipy.ndimage import convolve1d
    opt = optic(stock)
    weights = grain_v2.kernel(opt.grain_um, pitch)
    pad = len(weights) // 2
    y, x = origin
    height, width = shape
    amplitude = amount * opt.concentration_rms
    step = max(1, 262144 // width)
    for start in range(0, len(region), step):
        end = min(start + step, len(region))
        y0, y1 = max(0, y + start - pad), min(height, y + end + pad)
        noise = optics._random_field(seed, width, y0, y1 - y0, 0.0)
        for axis in (0, 1):
            convolve1d(noise, weights, axis=axis, mode='reflect', output=noise)
        noise = noise[y + start - y0:y + end - y0, x:x + region.shape[1]]
        shared = np.sqrt(opt.correlation) * noise[:, :, 3]
        for c in range(3):
            layer = region[start:end, :, c]
            combined = shared + np.sqrt(1.0 - opt.correlation) * noise[:, :, c]
            p = np.clip(layer / maximum[c], 0.0, 1.0)
            layer += amplitude * np.sqrt(4.0 * p * (1.0 - p)) * combined


def accelerated(rgb, recipe):
    from . import fast
    cfg, controls = recipe.settings, recipe.final
    stock, finish_cfg = cfg.stock, cfg.finish
    x = fast._f(material._inputs(rgb, stock, controls, 0))
    h, w, _ = x.shape
    n = h * w
    if n > 2 ** 31 - 1:
        raise ValueError('Preview exceeds kernel dimensions')
    field = np.empty_like(x)
    if not n:
        return field
    out = field.ctypes.data
    native = fast._library()
    grid = 81
    p, tbl, curve, inverse, _, _, paper, paper_inv, view, matrix = prepared(stock, grid)
    if cfg.filtered:
        tbl = fast._quad(table(stock, 0, True))
    native.fc_expose(n, x.ctypes.data, out, sp.N, tbl.ctypes.data)
    pitch = finish_cfg.gate_mm * 1000.0 / max(h, w)
    opt = optic(stock)
    if finish_cfg.diffusion or finish_cfg.halation:
        plane = np.empty((h, w), np.float32)
        temp = np.empty_like(plane)
        fast._scatter(field, plane, temp, pitch, opt, finish_cfg.halation, finish_cfg.diffusion, inhibit=False)
    bias = np.array([controls.warmth, controls.tint])
    correction = p.correction @ bias
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev + correction)
    native.fc_develop(n, out, shift.ctypes.data, p.strength, curve.ctypes.data)
    if finish_cfg.diffusion:
        fast._scatter(field, plane, temp, pitch, opt, 0.0, finish_cfg.diffusion, inhibit=True)
    if finish_cfg.diffusion or finish_cfg.halation:
        del plane, temp
    if finish_cfg.grain:
        weights = grain_v2.kernel(opt.grain_um, pitch)
        radius = len(weights) // 2
        taps = fast._f(weights[radius:])
        keys = np.random.Philox(seed=finish_cfg.seed).state['state']['key']
        gain = finish_cfg.grain * opt.concentration_rms
        native.fc_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                        gain, opt.correlation, inverse.ctypes.data)
    native.fc_finish(n, out, inverse.ctypes.data, 0, None, material._LOG2 * controls.print_ev,
                     paper.ctypes.data, paper_inv.ctypes.data, grid, view.ctypes.data, matrix.ctypes.data)
    return field
