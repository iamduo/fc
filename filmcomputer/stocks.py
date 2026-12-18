"""Additional film stocks built on the frozen material, optics and kernel primitives.

Existing stocks delegate directly to the frozen modules so their hashes and
replays never drift. CineStill 800T pairs Kodak Vision3 500T spectral
sensitivities, dyes and orange mask base with Cs41 characteristic curves,
Kodak 5219 MTF diffusion/adjacency, remjet-free red-dominant halation,
pixel-area grain and a 4600 K photo-lab Portra Endura print balance.
"""
from __future__ import annotations

from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import least_squares

from . import grain_v2, halation, material, optics, spectra as sp
from .types import Controls, MATERIALS, NEGATIVES, STOCKS

CUSTOM = frozenset(('cinestill800t',))

_PROFILES = {
    'cinestill800t': ('kodak_vision3_500t', 'kodak_portra_endura'),
}

# CineStill 800T Cs41 21-step sensitometric curves (3200 K, 1/50 s), inverted
# through Beer-Lambert Status M densitometry against kodak_vision3_500t base
# and dyes. Chart SHA-256: 5685fdb78240c8b8e3a25d2a9f182d472b1c1b45d4dc99634e7d70d7d1d15e12.
# See research/CineStill-800T.md.
_CS41_ORIGIN = -1.3853 - np.log10(800. / 500.)  # EI 800 relative to 5219 EI 500 origin
_CS41_KNOTS = (
    (-3.50, (0.00000, 0.00000, 0.00000)),
    (-3.25, (0.00274, 0.01061, 0.01946)),
    (-3.00, (0.04407, 0.07050, 0.07297)),
    (-2.75, (0.12446, 0.17404, 0.16693)),
    (-2.50, (0.22719, 0.31037, 0.31352)),
    (-2.25, (0.36321, 0.42824, 0.46787)),
    (-2.00, (0.49274, 0.54158, 0.61567)),
    (-1.75, (0.61927, 0.65049, 0.75053)),
    (-1.50, (0.77054, 0.76452, 0.89949)),
    (-1.25, (0.92299, 0.86734, 1.04218)),
    (-1.00, (1.05012, 0.97818, 1.19066)),
    (-0.75, (1.14952, 1.07994, 1.31864)),
    (-0.50, (1.26195, 1.20018, 1.46689)),
    (-0.25, (1.35784, 1.30423, 1.59838)),
    (+0.00, (1.45784, 1.40330, 1.71690)),
    (+0.25, (1.55139, 1.49439, 1.82542)),
    (+0.50, (1.63507, 1.57507, 1.90702)),
)

# Emulsion spread & inhibition fitted to Kodak 5219 MTF; remjet-free red-heavy
# backing return; grain scaled to 5219 48 um RMS granularity ratio vs Portra 400.
_OPTICS = {
    'cinestill800t': optics.Optics(
        (3.41, 2.84, 2.49), (11.03, 7.27, 7.23), (.506, .352, .430),
        (.345, .166, .245), (.48, .045, .003), 105., 22.1, 4.2, .052, .68,
    ),
}

# Emulsion is 3200 K tungsten. For RAWs in Balanced mode, balance.py applies
# per-frame Lab Color Timing (40%) on a daylight-gate decode; for non-RAW inputs
# without daylight WB metadata, the fallback enlarger sits at 4050 K (the
# perceptual mired midpoint between 3200 K and D55, +65 mired from D55).
_TUNGSTEN_K = 3200.
_LAB_BALANCE_K = 4050.


def is_custom(stock):
    return stock in CUSTOM


def is_negative(stock):
    return stock in NEGATIVES.values()


def profile_names(stock):
    return _PROFILES[stock] if stock in _PROFILES else material._PROFILES[stock]


def optic(stock):
    return _OPTICS[stock] if stock in _OPTICS else optics.PROPERTIES[stock]


def _planck(kelvin):
    wl = sp.WAVELENGTH
    power = (550. / wl) ** 5 / np.expm1(1.438776877e7 / (kelvin * wl))
    return power / power.sum()


@lru_cache(maxsize=4)
def _normalized_illuminant(kelvin):
    """Blackbody spectrum scaled to unit Y under the D55-adapted Rec.2020 observer."""
    d55 = sp._cie()[1]
    obs = sp.observer(d55, sp.RGB_TO_XYZ)
    refl = _planck(kelvin) / d55
    refl /= float((refl @ obs) @ sp.RGB_TO_XYZ[1])
    return d55 * refl


def reference_white(stock):
    if stock == 'cinestill800t':
        return _normalized_illuminant(_TUNGSTEN_K)
    return sp._cie()[1]


def _cinestill800t_layer():
    v500 = material._profile('kodak_vision3_500t')
    x_chart = np.array([h - _CS41_ORIGIN for h, _ in _CS41_KNOTS], dtype=float)
    dyes_chart = np.array([d for _, d in _CS41_KNOTS], dtype=float)
    v500_end = v500.develop(np.full((1, 3), x_chart[-1]))[0]
    v500_max = v500.develop(np.full((1, 3), 4.0))[0]
    slope_end = (dyes_chart[-1] - dyes_chart[-2]) / (x_chart[-1] - x_chart[-2])
    v500_slope = (v500_end - v500.develop(np.full((1, 3), x_chart[-2]))[0]) / (x_chart[-1] - x_chart[-2])
    headroom = np.maximum((v500_max - v500_end) * (slope_end / np.maximum(v500_slope, 1e-4)), .15)
    x_full = np.linspace(-3.0, 4.0, 256)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    interp = [PchipInterpolator(x_chart, dyes_chart[:, c]) for c in range(3)]
    for c in range(3):
        lo_mask = x_full <= x_chart[0]
        mid_mask = (x_full > x_chart[0]) & (x_full <= x_chart[-1])
        hi_mask = x_full > x_chart[-1]
        d_full[lo_mask, c] = 0.0
        d_full[mid_mask, c] = np.maximum(interp[c](x_full[mid_mask]), 0.0)
        dx = x_full[hi_mask] - x_chart[-1]
        d_full[hi_mask, c] = dyes_chart[-1, c] + headroom[c] * (1.0 - np.exp(-slope_end[c] * dx / headroom[c]))
    return material._layer(v500.sensitivity, v500.dye, v500.base, x_full, d_full, False)


@lru_cache(maxsize=8)
def process(stock):
    if stock not in CUSTOM:
        return material._process(stock)
    film = _cinestill800t_layer()
    paper = material._profile(_PROFILES[stock][1])
    view = sp.viewing(paper.base)

    def see(x):
        return material._transmit(paper.develop(x[None, :]), paper.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)
    strength = .34
    denom = (_normalized_illuminant(_TUNGSTEN_K)[:, None] * film.sensitivity).sum(axis=0)
    lab_x = (_normalized_illuminant(_LAB_BALANCE_K)[:, None] * film.sensitivity).sum(axis=0) / denom
    lab_h = np.log10(np.maximum(lab_x, 1e-12))
    lab_h = lab_h + strength * .7 * np.tanh((lab_h - lab_h.mean()) / .7)

    source = _planck(3200.)
    basis = np.stack([sp.gauss(656, 47), sp.gauss(547, 43), sp.gauss(445, 42)], axis=1)
    basis /= basis.sum(axis=1, keepdims=True)
    base_t = 10. ** (-film.base)
    light = (source * base_t)[:, None] * paper.sensitivity
    central = film.develop(lab_h[None, :])[0]
    central_t = 10. ** (-central @ film.dye)

    def expose(bias):
        return np.log10((central_t * 10. ** (basis @ bias)) @ light)

    adjust = least_squares(lambda bias: expose(bias) - grey, np.zeros(3), gtol=1e-12)
    if np.max(np.abs(adjust.fun)) > 1e-7:
        raise RuntimeError('Could not balance enlarger filtration')
    lamp = light * 10. ** (basis @ adjust.x)[:, None]

    def view_at(x):
        return np.log2(see(expose(adjust.x + x)))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
    filters_p = basis @ np.linalg.solve(tangent, material._BIAS)

    def paper_at(x):
        return np.log2(see(grey + x))

    ptangent = np.column_stack([(paper_at(v) - paper_at(-v)) / .002 for v in .001 * np.eye(3)])
    correction = np.linalg.solve(ptangent, material._BIAS)
    return material.Process(film, paper, view, np.zeros(3), lamp, filters_p, strength, correction)


def exposure_table(stock, sensitivity, spectrum=0, filter_81c=False):
    if stock not in CUSTOM:
        return sp.exposure_table(sensitivity, spectrum, filter_81c)
    if filter_81c:
        raise ValueError('Select slide film for the 81C warming filter')
    i, j, _, s = sp.reconstruction(spectrum)
    weights = sp._cie()[1][:, None] * sensitivity
    denom = (reference_white(stock)[:, None] * sensitivity).sum(axis=0)
    out = np.zeros((sp.N + 2, sp.N + 2, 3))
    out[i, j] = s @ weights / denom
    return out


@lru_cache(maxsize=32)
def table(stock, spectrum=0, filter_81c=False):
    if stock not in CUSTOM:
        return material._table(stock, spectrum, filter_81c)
    return exposure_table(stock, process(stock).film.sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=None)
def fingerprint(stock, *, accelerated=False):
    """Exact process identity for custom stocks; existing stocks stay untouched."""
    if stock not in CUSTOM:
        if accelerated:
            from . import fast
            return fast.fingerprint(stock)
        return material.fingerprint(stock)
    h = hashlib.sha256(stock.encode())
    for f in (Path(__file__), Path(material.__file__), Path(sp.__file__),
              Path(optics.__file__), Path(grain_v2.__file__)):
        h.update(f.read_bytes())
    if halation.has_spectral(stock):
        h.update(Path(halation.__file__).read_bytes())
    for name in _PROFILES[stock]:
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
    if stock not in CUSTOM:
        return material.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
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
    if stock not in CUSTOM:
        return fast._prepared(stock, view_grid) if view_grid != fast._GRID_VIEW else fast._prepared(stock)
    p = process(stock)
    fcurve, fmax = fast._curves(p.film)
    pcurve, pmax = fast._curves(p.paper) if p.paper else (fcurve, fmax)
    support = p.paper or p.film
    if p.paper:
        transmission = np.empty((fast._GRID_LIGHT ** 3, len(sp.WAVELENGTH)), float)
        for offset, slab in fast._transmission(p.film, fast._GRID_LIGHT, fmax):
            transmission[offset:offset + len(slab)] = slab
    else:
        transmission = None
    view = np.empty((view_grid ** 3, 3), float)
    observer = p.view @ sp.SRGB_TO_XYZ.T
    for offset, slab in fast._transmission(support, view_grid, pmax):
        view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return (p, fast._quad(table(stock, 0)), fcurve, fast._f(1. / fmax), fmax, transmission,
            pcurve, fast._f(1. / pmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=8)
def print_lut(stock, warmth, tint):
    from . import fast
    if stock not in CUSTOM:
        return fast._print_lut(stock, warmth, tint)
    p, _, _, _, _, transmission, *_ = prepared(stock, 81)
    bias = np.array([warmth, tint])
    lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
    return fast._quad(np.log10(np.maximum(transmission @ lamp, 1e-15)))


def add_noise(region, origin, shape, stock, seed, amount, pitch, maximum):
    """Pixel-area covariance grain for custom stocks, matching grain_v2.add_noise."""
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
    """Compiled C++ renderer for custom stocks using pixel-area grain."""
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
    native.fc_expose(n, x.ctypes.data, out, sp.N, tbl.ctypes.data)
    pitch = finish.gate_mm * 1000. / max(h, w)
    opt = optic(stock)
    if finish.diffusion or finish.halation:
        plane = np.empty((h, w), np.float32)
        temp = np.empty_like(plane)
        if finish.halation and halation.has_spectral(stock):
            if finish.diffusion:
                fast._scatter(field, plane, temp, pitch, opt, 0., finish.diffusion, inhibit=False)
            ht, hp = halation.exposure_tables(stock)
            halation.apply_fast(field, x, fast._quad(ht), fast._quad(hp), pitch,
                                finish.halation, halation.reference_ratios(stock), plane, temp)
        else:
            fast._scatter(field, plane, temp, pitch, opt, finish.halation, finish.diffusion, inhibit=False)
    bias = np.array([controls.warmth, controls.tint])
    correction = 0. if p.paper else p.correction @ bias
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev + correction)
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
    light = print_lut(stock, *bias) if p.paper else None
    native.fc_finish(n, out, inverse.ctypes.data, fast._GRID_LIGHT if p.paper else 0,
                     light.ctypes.data if p.paper else None, material._LOG2 * controls.print_ev,
                     paper.ctypes.data, paper_inv.ctypes.data, grid, view.ctypes.data, matrix.ctypes.data)
    return field
