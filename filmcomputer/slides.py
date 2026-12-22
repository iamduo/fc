"""Calibrated slide films built on the frozen material, optics and kernel primitives.

Existing stocks and earlier slide revisions delegate directly to the frozen
modules so their hashes and replays never drift. Revision 3 upgrades:

- Kodak Ektachrome E100 (`reversal`): physical D50 lightbox viewing preserving
  the clear E-6 base transmission, Kodak E100D/E-4000 optical spread MTF with
  zero artificial edge boost, AHU backing halation, and calibrated 48 um RMS
  granularity 8 at Grain 1.0.
- Kodak Kodachrome 64 (`kodachrome64`): Beer-Lambert Status A inversion of
  Kodak E-55 characteristic curves, smooth dye-tail decay and <415 nm UV blue
  rolloff, shared D50 lightbox viewing preserving Kodachrome's warmer denser
  acetate base, Kodak E-55 MTF with its ~121% K-14 adjacency edge peak,
  remjet-suppressed backing halation, and calibrated 48 um RMS granularity 10
  at Grain 1.0.
"""
from __future__ import annotations

from functools import lru_cache
import hashlib
import json
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator

from . import grain_v2, material, optics, spectra as sp, stocks
from .types import Controls

UPGRADED = frozenset(('reversal', 'kodachrome64'))

# Shared D50 lightbox gain = 1 / Y_clear(kodak_ektachrome_100) under D50.
# Places both E-6 and K-14 transparencies on the same physical light table so
# clear E-6 base reaches Y = 1.0 while Kodachrome 64 retains its physically
# denser, warmer acetate base (~0.07 D denser than E-6) instead of normalizing
# the base out per stock.
_LIGHTBOX_GAIN = 1.2678473748558554

# Kodak Kodachrome 64 (Publication E-55) 21-knot Beer-Lambert Status A curve
# inversion against kodak_kodachrome_64 dyes and base, centered on green
# Status A density 1.0 (_K64_ORIGIN = -0.738143).
# Source chart SHA-256 (kodachrome_64.py):
# 554d399d69ec6a619dc7dcaebc4678a6758a85c2f1a1f9add6fef179965b422f.
# Held-out midpoint Status A RMSE: [0.0015, 0.0016, 0.0023] D.
_K64_ORIGIN = -0.738143
_K64_KNOTS = (
    (-1.61906, (3.09738, 2.93653, 1.98464)),
    (-1.48338, (3.06277, 2.91190, 1.93404)),
    (-1.34770, (2.99450, 2.86550, 1.87473)),
    (-1.21202, (2.88286, 2.77315, 1.79838)),
    (-1.07634, (2.74343, 2.62802, 1.69939)),
    (-0.94066, (2.56352, 2.43981, 1.55083)),
    (-0.80498, (2.33433, 2.19971, 1.37964)),
    (-0.66930, (2.06010, 1.91848, 1.19718)),
    (-0.53362, (1.77114, 1.65122, 1.00795)),
    (-0.39794, (1.48747, 1.38772, 0.84445)),
    (-0.26226, (1.23415, 1.15219, 0.68380)),
    (-0.12658, (1.01410, 0.92629, 0.54478)),
    (+0.00910, (0.81214, 0.72675, 0.42454)),
    (+0.14478, (0.62803, 0.55127, 0.32635)),
    (+0.28046, (0.46310, 0.39119, 0.24972)),
    (+0.41614, (0.32812, 0.28194, 0.17515)),
    (+0.55182, (0.22943, 0.19146, 0.10993)),
    (+0.68750, (0.15249, 0.12589, 0.06370)),
    (+0.82318, (0.10194, 0.07426, 0.02887)),
    (+0.95886, (0.05148, 0.03867, 0.00476)),
    (+1.09454, (0.02136, 0.01680, 0.00000)),
)

# Kodak E-55 blue-layer UV sensitivity rolloff below 415 nm (380..410 nm,
# log10 delta relative to 415 nm), replacing the profile's unphysical flat UV tail.
_K64_UV_OFFSETS = (-2.3594, -2.3594, -2.3594, -2.3594, -2.3594, -1.3594, -0.3502)

# Stock-specific optical spread, adjacency, halation and calibrated 48 um RMS
# granularity (8 for Ektachrome E100, 10 for Kodachrome 64 at Grain = 1.0).
# E100 MTF fitted to Kodak E100D/E-4000 (SHA-256: 5dac697787eb...);
# K64 MTF fitted to Kodak E-55 (SHA-256: 554d399d69ec...), with remjet backing.
_OPTICS = {
    'reversal': optics.Optics(
        (4.89, 3.04, 2.59), (25.00, 8.45, 7.01), (0.255, 0.430, 0.394),
        (0.0, 0.0, 0.0), (0.01, 0.002, 0.001), 58.0, 50.0, 3.6, 0.02993, 0.65,
    ),
    'kodachrome64': optics.Optics(
        (3.73, 3.73, 3.73), (7.60, 7.60, 7.60), (0.551, 0.551, 0.551),
        (0.318, 0.318, 0.318), (0.0012, 0.0003, 0.0001), 58.0, 43.6, 3.6, 0.04427, 0.65,
    ),
}


def is_upgraded(stock):
    return stock in UPGRADED


def optic(stock):
    return _OPTICS[stock] if stock in _OPTICS else stocks.optic(stock)


def _clean_k64_dye(column):
    """Interpolate interior points and apply smooth exponential decay outside endpoints."""
    wl = sp.WAVELENGTH
    v = np.asarray(column, float).copy()
    idx = np.flatnonzero(np.isfinite(v))
    lo, hi = idx[0], idx[-1]
    v[lo:hi + 1] = np.interp(np.arange(lo, hi + 1), idx, v[idx])
    if lo > 0:
        v[:lo] = v[lo] * np.exp(-0.04 * (wl[lo] - wl[:lo]))
    if hi < len(v) - 1:
        y0, y1 = max(v[hi], 1e-4), max(v[max(lo, hi - 2)], 1e-4)
        k = max(0.03, np.log(y1 / y0) / max(wl[hi] - wl[max(lo, hi - 2)], 5.0))
        v[hi + 1:] = v[hi] * np.exp(-k * (wl[hi + 1:] - wl[hi]))
    return np.clip(v, 0.0, None)


def _kodachrome64_layer():
    raw = json.loads(material._path('kodak_kodachrome_64').read_text())
    d = raw['data']
    if raw['info']['stock'] != 'kodak_kodachrome_64' or not np.array_equal(sp.WAVELENGTH, d['wavelengths']):
        raise ValueError('Unexpected spectral calibration in kodak_kodachrome_64')
    dyes = np.array([_clean_k64_dye(col) for col in np.asarray(d['channel_density'], float).T])
    base = material._clean(d['base_density'])
    log_s = np.asarray(d['log_sensitivity'], float).copy()
    log_s[:7, 2] = log_s[7, 2] + np.asarray(_K64_UV_OFFSETS, float)

    knots = np.array([h for h, _ in _K64_KNOTS], dtype=float)
    conc = np.array([c for _, c in _K64_KNOTS], dtype=float)
    x_full = np.linspace(-3.5, 2.5, 241)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    for c in range(3):
        pchip = PchipInterpolator(knots, conc[:, c])
        lo_m = x_full <= knots[0]
        mid_m = (x_full > knots[0]) & (x_full < knots[-1])
        hi_m = x_full >= knots[-1]
        d_full[lo_m, c] = conc[0, c]
        d_full[mid_m, c] = np.clip(pchip(x_full[mid_m]), 0.0, conc[0, c])
        end_v = conc[-1, c]
        if end_v > 1e-4:
            slope = max((conc[-2, c] - conc[-1, c]) / (knots[-1] - knots[-2]), 0.05)
            d_full[hi_m, c] = end_v * np.exp(-slope * (x_full[hi_m] - knots[-1]) / end_v)
    return material._layer(10.0 ** log_s, dyes, base, x_full, d_full, True)


@lru_cache(maxsize=8)
def process(stock):
    if stock not in UPGRADED:
        return stocks.process(stock)
    film = _kodachrome64_layer() if stock == 'kodachrome64' else material._profile('kodak_ektachrome_100')
    view_d50 = sp.viewing(np.zeros(len(sp.WAVELENGTH)))
    view = (_LIGHTBOX_GAIN * (10.0 ** (-film.base)))[:, None] * view_d50

    def see(x):
        return material._transmit(film.develop(x[None, :]), film.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)

    def view_at(x):
        return np.log2(see(grey + x))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
    correction = np.linalg.solve(tangent, material._BIAS)
    return material.Process(film, None, view, grey, None, None, 0.28, correction)


def exposure_table(stock, sensitivity, spectrum=0, filter_81c=False):
    if stock not in UPGRADED:
        return stocks.exposure_table(stock, sensitivity, spectrum, filter_81c)
    return sp.exposure_table(sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=32)
def table(stock, spectrum=0, filter_81c=False):
    if stock not in UPGRADED:
        return stocks.table(stock, spectrum, filter_81c)
    return sp.exposure_table(process(stock).film.sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=8)
def filtered_table(stock):
    from . import fast
    if stock not in UPGRADED:
        return fast._filtered_table(stock)
    return fast._quad(table(stock, 0, True))


@lru_cache(maxsize=None)
def fingerprint(stock, *, accelerated=False):
    """Exact process identity for upgraded slide revisions."""
    if stock not in UPGRADED:
        return stocks.fingerprint(stock, accelerated=accelerated)
    h = hashlib.sha256(stock.encode())
    for f in (Path(__file__), Path(material.__file__), Path(sp.__file__),
              Path(optics.__file__), Path(grain_v2.__file__)):
        h.update(f.read_bytes())
    for name in material._PROFILES[stock]:
        h.update(material._path(name).read_bytes())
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


def forward(rgb, stock, controls=Controls(), *, spectrum=0, filter_81c=False):
    if stock not in UPGRADED:
        return stocks.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    p = process(stock)
    tbl = table(stock, spectrum, filter_81c)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.), tbl)
        return material._finish(material._density(exposed, p, controls, bias), p, controls, bias)

    if len(a) <= material._TILE:
        return run(a).reshape(x.shape)
    out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
    for start in range(0, len(a), material._TILE):
        v = a[start:start + material._TILE]
        out[start:start + len(v)] = run(v)
    return out.reshape(x.shape)


@lru_cache(maxsize=8)
def prepared(stock, view_grid=81):
    from . import fast
    if stock not in UPGRADED:
        return stocks.prepared(stock, view_grid)
    p = process(stock)
    fcurve, fmax = fast._curves(p.film)
    view = np.empty((view_grid ** 3, 3), float)
    observer = p.view @ sp.SRGB_TO_XYZ.T
    for offset, slab in fast._transmission(p.film, view_grid, fmax):
        view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return (p, fast._quad(table(stock, 0)), fcurve, fast._f(1. / fmax), fmax, None,
            fcurve, fast._f(1. / fmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


def add_noise(region, origin, shape, stock, seed, amount, pitch, maximum):
    """Pixel-area covariance grain for upgraded slides, matching grain_v2.add_noise."""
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
        noise = optics._random_field(seed, width, y0, y1 - y0, 0.)
        for axis in (0, 1):
            convolve1d(noise, weights, axis=axis, mode='reflect', output=noise)
        noise = noise[y + start - y0:y + end - y0, x:x + region.shape[1]]
        shared = np.sqrt(opt.correlation) * noise[:, :, 3]
        for c in range(3):
            layer = region[start:end, :, c]
            combined = shared + np.sqrt(1. - opt.correlation) * noise[:, :, c]
            p = np.clip(layer / maximum[c], 0., 1.)
            layer += amplitude * np.sqrt(4 * p * (1 - p)) * combined


def accelerated(rgb, recipe):
    """Compiled C++ renderer for upgraded slides using calibrated optics and pixel-area grain."""
    from . import fast
    cfg, controls = recipe.settings, recipe.final
    stock, finish = cfg.stock, cfg.finish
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
        tbl = filtered_table(stock)
    native.fc_expose(n, x.ctypes.data, out, sp.N, tbl.ctypes.data)
    pitch = finish.gate_mm * 1000. / max(h, w)
    opt = optic(stock)
    if finish.diffusion or finish.halation:
        plane = np.empty((h, w), np.float32)
        temp = np.empty_like(plane)
        fast._scatter(field, plane, temp, pitch, opt, finish.halation, finish.diffusion, inhibit=False)
    bias = np.array([controls.warmth, controls.tint])
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev + p.correction @ bias)
    native.fc_develop(n, out, shift.ctypes.data, p.strength, curve.ctypes.data)
    if finish.diffusion:
        fast._scatter(field, plane, temp, pitch, opt, 0., finish.diffusion, inhibit=True)
    if finish.diffusion or finish.halation:
        del plane, temp
    if finish.grain:
        weights = grain_v2.kernel(opt.grain_um, pitch)
        radius = len(weights) // 2
        taps = fast._f(weights[radius:])
        keys = np.random.Philox(seed=finish.seed).state['state']['key']
        gain = finish.grain * opt.concentration_rms
        native.fc_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                        gain, opt.correlation, inverse.ctypes.data)
    native.fc_finish(n, out, inverse.ctypes.data, 0, None, 0.,
                     paper.ctypes.data, paper_inv.ctypes.data, grid, view.ctypes.data, matrix.ctypes.data)
    return field
