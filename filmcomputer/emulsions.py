"""Unified stock dispatch and additional color emulsions on frozen primitives.

Existing stocks (Portra 400, CineStill 800T, Ektachrome 100, Provia 100F,
Velvia 100, Kodachrome 64, Original 01, Neutral) delegate directly to the
frozen stocks.py / material.py modules so their fingerprints and replays never
drift. New stocks built here:
  - pro400h:      Fujifilm Pro 400H (C-41 negative, default Crystal Archive II)
  - ektar100:     Kodak Ektar 100 (C-41 negative, default Portra Endura)
  - vision3_250d: Kodak Vision3 250D 5207 (ECN-2 negative, default Kodak 2383)
  - aerocolor125: Kodak Aerocolor IV 125 / 2460 (clear-base C-41, default Lab Scan M)
  - fp100c:       Fujifilm FP-100C (instant peel-apart dye-diffusion positive print)
"""
from __future__ import annotations

import ast
from functools import lru_cache
import hashlib
import os
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import gaussian_filter1d
from scipy.optimize import least_squares

from . import grain_v2, halation, material, optics, spectra as sp, stocks
from .types import Controls, INSTANTS, NEGATIVES

NEW_CUSTOM = frozenset(('pro400h', 'ektar100', 'vision3_250d', 'aerocolor125', 'fp100c'))
CUSTOM = stocks.CUSTOM.union(NEW_CUSTOM)

_SPEK_PROFILES = {
    'pro400h': ('fujifilm_pro_400h', 'fujifilm_crystal_archive_typeii'),
    'ektar100': ('kodak_ektar_100', 'kodak_portra_endura'),
    'vision3_250d': ('kodak_vision3_250d', 'kodak_2383'),
}

_JAN_SUBDIR = 'spectral_film_lut-9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut/data'
_JAN_FILES = {
    'aerocolor125': ('kodak_aerocolor_iv_2460', f'{_JAN_SUBDIR}/negative_film/kodak_aerocolor.py'),
    'fp100c': ('fujifilm_fp100c', f'{_JAN_SUBDIR}/reversal_film/fuji_fp100c.py'),
}

# ISO 5-3 Status A tabulated log10 spectral responsivity for positive print/slide
# densitometry (nm -> log10 weight). Verified against research/check_material.py.
_STATUS_A = (
    {599: 2.298, 600: 2.568, 610: 4.638, 620: 5.000, 630: 4.871, 640: 4.604,
     650: 4.286, 660: 3.900, 670: 3.551, 680: 3.165, 690: 2.776, 700: 2.383,
     710: 1.970, 720: 1.551, 730: 1.141, 740: 0.741, 750: 0.341, 751: 0.301},
    {499: 1.430, 500: 1.650, 510: 3.822, 520: 4.782, 530: 5.000, 540: 4.906,
     550: 4.644, 560: 4.221, 570: 3.609, 580: 2.766, 590: 1.579, 591: 1.409},
    {419: 3.222, 420: 3.602, 430: 4.819, 440: 5.000, 450: 4.912, 460: 4.620,
     470: 4.040, 480: 2.989, 490: 1.566, 500: 0.165, 501: 0.015},
)

# Emulsion spread & adjacency fitted to each stock's published MTF curves;
# grain scaled to published 48 um RMS granularity relative to Portra 400 / 5219.
_OPTICS = {
    'pro400h': optics.Optics(
        (3.15, 3.14, 3.14), (9.70, 9.68, 9.67), (.393, .394, .394),
        (.204, .186, .181), (.020, .005, .0015), 70., 65.0, 3.6, .043, .72,
    ),
    'ektar100': optics.Optics(
        (2.41, 2.81, 2.01), (7.03, 6.84, 7.46), (.761, .442, .467),
        (.312, .315, .170), (.018, .004, .0015), 66., 36.9, 2.6, .026, .74,
    ),
    'vision3_250d': optics.Optics(
        (3.21, 1.74, 2.53), (8.78, 6.82, 7.29), (.549, .517, .304),
        (.160, .147, .194), (.012, .003, .0010), 60., 19.7, 3.3, .037, .70,
    ),
    'aerocolor125': optics.Optics(
        (0.80, 0.80, 1.79), (5.48, 3.62, 6.23), (.844, .829, .509),
        (.370, .296, .113), (.085, .016, .0040), 82., 40.1, 3.1, .038, .70,
    ),
    'fp100c': optics.Optics(
        (1.92, 1.88, 1.87), (5.97, 5.97, 5.97), (.707, .711, .712),
        (.305, .297, .296), (.008, .002, .0010), 48., 45.2, 3.0, .030, .72,
    ),
}


def _data_root() -> Path:
    return Path(os.environ.get('FC_DATA', material._ROOT.parent / 'pocketlab/.pocketlab-local/Proof-Map/stock-data'))


def is_custom(stock: str) -> bool:
    return stock in CUSTOM


def is_new_custom(stock: str) -> bool:
    return stock in NEW_CUSTOM


def is_negative(stock: str) -> bool:
    return stock in NEGATIVES.values()


def is_instant(stock: str) -> bool:
    return stock in INSTANTS.values()


def profile_paths(stock: str) -> dict[str, Path]:
    """Return {profile_key: Path} inside FC_DATA for hashing and snapshotting."""
    if stock in _SPEK_PROFILES:
        return {name: material._path(name) for name in _SPEK_PROFILES[stock]}
    if stock in _JAN_FILES:
        key, rel = _JAN_FILES[stock]
        return {key: _data_root() / rel}
    return {name: material._path(name) for name in stocks.profile_names(stock)}


def profile_names(stock: str) -> tuple[str, ...]:
    if stock in _SPEK_PROFILES:
        return _SPEK_PROFILES[stock]
    if stock in _JAN_FILES:
        return (_JAN_FILES[stock][0],)
    return stocks.profile_names(stock)


def optic(stock: str) -> optics.Optics:
    return _OPTICS[stock] if stock in _OPTICS else stocks.optic(stock)


def reference_white(stock: str) -> np.ndarray:
    if stock in NEW_CUSTOM:
        return sp._cie()[1]
    return stocks.reference_white(stock)


@lru_cache(maxsize=1)
def _status_a_weights() -> np.ndarray:
    v = np.column_stack([
        10.0 ** np.interp(sp.WAVELENGTH, list(c), list(c.values()), left=-np.inf, right=-np.inf)
        for c in _STATUS_A
    ])
    return v / v.sum(axis=0, keepdims=True)


def _read_jan_literals(path: Path) -> dict:
    """Parse numerical dictionary literals from a datasheet file without executing code."""
    tree = ast.parse(path.read_text(encoding='utf-8'))
    for node in tree.body:
        if isinstance(node, ast.Assign) and isinstance(node.value, ast.Call):
            if getattr(node.value.func, 'id', None) == 'FilmData':
                out = {}
                for kw in node.value.keywords:
                    try:
                        out[kw.arg] = ast.literal_eval(kw.value)
                    except Exception:
                        pass
                return out
    raise ValueError(f'Missing FilmData definition in {path}')


def _interp_log_sensitivity(dicts) -> np.ndarray:
    wl = sp.WAVELENGTH
    cols = []
    for d in dicts:
        ks = np.array(sorted(d), dtype=float)
        vs = np.array([d[k] for k in ks], dtype=float)
        y = np.interp(wl, ks, vs)
        sl_lo = max(0.08, (vs[min(3, len(vs) - 1)] - vs[0]) / max(ks[min(3, len(ks) - 1)] - ks[0], 1.0))
        sl_hi = max(0.08, (vs[-1] - vs[max(0, len(vs) - 4)]) / max(ks[-1] - ks[max(0, len(ks) - 4)], 1.0))
        lo_m = wl < ks[0]
        hi_m = wl > ks[-1]
        y[lo_m] = vs[0] - sl_lo * (ks[0] - wl[lo_m])
        y[hi_m] = vs[-1] - sl_hi * (wl[hi_m] - ks[-1])
        cols.append(10.0 ** y)
    return np.column_stack(cols)


def _interp_dye_band(d) -> np.ndarray:
    wl = sp.WAVELENGTH
    ks = np.array(sorted(d), dtype=float)
    vs = np.array([d[k] for k in ks], dtype=float)
    y = np.interp(wl, ks, vs)
    lo_m = wl < ks[0]
    hi_m = wl > ks[-1]
    y[lo_m] = vs[0] * np.exp(-((ks[0] - wl[lo_m]) / 25.0) ** 2)
    y[hi_m] = vs[-1] * np.exp(-((wl[hi_m] - ks[-1]) / 25.0) ** 2)
    return np.maximum(y, 0.0)


@lru_cache(maxsize=2)
def _aerocolor125_layer() -> material.Layer:
    from . import papers
    wl = sp.WAVELENGTH
    sm = papers.status_m_weights()
    data = _read_jan_literals(_data_root() / _JAN_FILES['aerocolor125'][1])
    sens = _interp_log_sensitivity(data['log_sensitivity'])

    d_min_ks = np.array(sorted(data['d_min_sd']), dtype=float)
    base = np.interp(wl, d_min_ks, [data['d_min_sd'][k] for k in d_min_ks])
    d_ref_ks = np.array(sorted(data['d_ref_sd']), dtype=float)
    ref_sd = np.interp(wl, d_ref_ks, [data['d_ref_sd'][k] for k in d_ref_ks])
    net_ref = np.maximum(ref_sd - base, 0.0)

    r_pk = wl[(wl >= 600) & (wl <= 750)][np.argmax(net_ref[(wl >= 600) & (wl <= 750)])]
    g_pk = wl[(wl >= 500) & (wl <= 600)][np.argmax(net_ref[(wl >= 500) & (wl <= 600)])]
    b_pk = wl[(wl >= 400) & (wl <= 500)][np.argmax(net_ref[(wl >= 400) & (wl <= 500)])]
    bg_m = (wl >= b_pk) & (wl <= g_pk)
    gr_m = (wl >= g_pk) & (wl <= r_pk)
    bg_cut = wl[bg_m][np.argmin(net_ref[bg_m])]
    gr_cut = wl[gr_m][np.argmin(net_ref[gr_m])]
    fac = np.stack([
        (wl >= gr_cut).astype(float),
        ((wl > bg_cut) & (wl < gr_cut)).astype(float),
        (wl <= bg_cut).astype(float),
    ])
    fac = gaussian_filter1d(fac, sigma=20.0 / 5.0, axis=1)
    dyes = fac * net_ref[None, :]
    dyes /= np.maximum((dyes @ sm).diagonal()[:, None], 1e-8)

    base_sm = -np.log10(np.maximum((10.0 ** (-base)) @ sm, 1e-12))
    curves_raw = data['sensiometric_curve']
    cmin = np.array([min(c.values()) for c in curves_raw], dtype=float)
    x_lo = max(min(c) for c in curves_raw)
    x_hi = min(max(c) for c in curves_raw)
    origin = float(np.log10(12.5 / data['iso']))
    x_knots = np.linspace(x_lo, x_hi, 31)
    target_d = np.column_stack([
        PchipInterpolator(sorted(c), [c[k] for k in sorted(c)])(x_knots) - d0
        for c, d0 in zip(curves_raw, cmin)
    ])
    conc = np.zeros_like(target_d)
    for i in range(len(x_knots)):
        tgt = np.maximum(target_d[i], 0.0)
        def res(c):
            d_tot = -np.log10(np.maximum(10.0 ** (-(base + c @ dyes)) @ sm, 1e-12))
            return (d_tot - base_sm) - tgt
        conc[i] = least_squares(res, np.maximum(tgt, 0.0), bounds=(0.0, 5.0), gtol=1e-12).x

    x_rel = x_knots - origin
    x_full = np.linspace(-3.0, 4.0, 256)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    for c in range(3):
        interp = PchipInterpolator(x_rel, conc[:, c])
        lo_m = x_full <= x_rel[0]
        mid_m = (x_full > x_rel[0]) & (x_full <= x_rel[-1])
        hi_m = x_full > x_rel[-1]
        d_full[lo_m, c] = 0.0
        d_full[mid_m, c] = np.maximum(interp(x_full[mid_m]), 0.0)
        slope = max((conc[-1, c] - conc[-2, c]) / (x_rel[-1] - x_rel[-2]), 1e-4)
        headroom = 0.35
        d_full[hi_m, c] = conc[-1, c] + headroom * (1.0 - np.exp(-slope * (x_full[hi_m] - x_rel[-1]) / headroom))
    return material._layer(sens, dyes, base, x_full, d_full, False)


@lru_cache(maxsize=2)
def _fp100c_layer() -> material.Layer:
    wl = sp.WAVELENGTH
    sa = _status_a_weights()
    data = _read_jan_literals(_data_root() / _JAN_FILES['fp100c'][1])
    sens = _interp_log_sensitivity(data['log_sensitivity'])

    dyes_raw = np.stack([_interp_dye_band(d) for d in data['spectral_density']])
    dyes = dyes_raw / np.maximum((dyes_raw @ sa).diagonal()[:, None], 1e-8)
    base = np.zeros_like(wl)

    curves_raw = data['sensiometric_curve']
    cmin = np.array([min(c.values()) for c in curves_raw], dtype=float)
    x_lo = max(min(c) for c in curves_raw)
    x_hi = min(max(c) for c in curves_raw)
    origin = float(np.log10(12.5 / data['iso']))
    x_knots = np.linspace(x_lo, x_hi, 41)
    target_d = np.column_stack([
        PchipInterpolator(sorted(c), [c[k] for k in sorted(c)])(x_knots) - d0
        for c, d0 in zip(curves_raw, cmin)
    ])
    conc = np.zeros_like(target_d)
    for i in range(len(x_knots)):
        tgt = np.maximum(target_d[i], 0.0)
        def res(c):
            return -np.log10(np.maximum(10.0 ** (-(c @ dyes)) @ sa, 1e-12)) - tgt
        conc[i] = least_squares(res, np.maximum(tgt, 0.0), bounds=(0.0, 5.0), gtol=1e-12).x

    x_rel = x_knots - origin
    x_full = np.linspace(-3.0, 4.0, 256)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    for c in range(3):
        interp = PchipInterpolator(x_rel, conc[:, c])
        lo_m = x_full <= x_rel[0]
        mid_m = (x_full > x_rel[0]) & (x_full <= x_rel[-1])
        hi_m = x_full > x_rel[-1]
        d_full[mid_m, c] = np.maximum(interp(x_full[mid_m]), 0.0)
        slope_lo = min((conc[1, c] - conc[0, c]) / (x_rel[1] - x_rel[0]), -1e-4)
        headroom = 0.08
        d_full[lo_m, c] = conc[0, c] + headroom * (1.0 - np.exp(slope_lo * (x_rel[0] - x_full[lo_m]) / headroom))
        slope_hi = min((conc[-1, c] - conc[-2, c]) / (x_rel[-1] - x_rel[-2]), -1e-4)
        tail = max(conc[-1, c], 1e-4)
        d_full[hi_m, c] = conc[-1, c] * np.exp(slope_hi * (x_full[hi_m] - x_rel[-1]) / tail)
    return material._layer(sens, dyes, base, x_full, d_full, True)


def film_layer(stock: str) -> tuple[material.Layer, float]:
    """Return the developed film Layer and DIR interlayer strength without output stage."""
    if stock in _SPEK_PROFILES:
        return material._profile(_SPEK_PROFILES[stock][0]), 0.34
    if stock == 'aerocolor125':
        return _aerocolor125_layer(), 0.34
    if stock == 'fp100c':
        return _fp100c_layer(), 0.20
    p = stocks.process(stock)
    return p.film, float(p.strength)


def _solve_paper_process(film: material.Layer, paper: material.Layer, strength: float) -> material.Process:
    view = sp.viewing(paper.base)

    def see(x):
        return material._transmit(paper.develop(x[None, :]), paper.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)
    source = stocks._planck(3200.)
    basis = np.stack([sp.gauss(656, 47), sp.gauss(547, 43), sp.gauss(445, 42)], axis=1)
    basis /= basis.sum(axis=1, keepdims=True)
    light = (source * 10. ** (-film.base))[:, None] * paper.sensitivity
    central = film.develop(np.zeros((1, 3)))[0]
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


@lru_cache(maxsize=16)
def process(stock: str) -> material.Process:
    if stock not in NEW_CUSTOM:
        return stocks.process(stock)
    if stock in _SPEK_PROFILES:
        film = material._profile(_SPEK_PROFILES[stock][0])
        paper = material._profile(_SPEK_PROFILES[stock][1])
        return _solve_paper_process(film, paper, 0.34)
    if stock == 'aerocolor125':
        from . import balance, papers
        film, strength = film_layer('aerocolor125')
        paper = papers._scanner_layer()
        view = np.zeros((len(sp.WAVELENGTH), 3), dtype=float)
        dummy = material.Process(film, paper, view, np.zeros(3), None, None, strength, np.zeros((3, 2)))
        solved = balance._solve_enlarger(dummy, np.zeros(3), stock='aerocolor125', paper_code='lab_scan_m')
        spec = papers.scan_spec('aerocolor125', 'lab_scan_m')

        def scan_at(x):
            return np.log2(np.maximum(papers.scan_eval(x, spec), 1e-12))

        ptangent = np.column_stack([(scan_at(v) - scan_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
        correction = np.linalg.solve(ptangent, material._BIAS)
        return material.Process(solved.film, solved.paper, solved.view, solved.offsets,
                                solved.lamp, solved.filters, solved.strength, correction)
    if stock == 'fp100c':
        film, strength = film_layer('fp100c')
        view = sp.viewing(film.base)

        def see(x):
            return material._transmit(film.develop(x[None, :]), film.dye, view)[0]

        grey = material._solve(lambda x: see(x) - material._MID)

        def view_at(x):
            return np.log2(see(grey + x))

        tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
        correction = np.linalg.solve(tangent, material._BIAS)
        return material.Process(film, None, view, grey, None, None, strength, correction)
    raise ValueError(f'Unknown stock {stock!r}')


def exposure_table(stock: str, sensitivity: np.ndarray, spectrum: int = 0, filter_81c: bool = False) -> np.ndarray:
    if stock not in NEW_CUSTOM:
        return stocks.exposure_table(stock, sensitivity, spectrum, filter_81c)
    if filter_81c:
        raise ValueError('Select slide film for the 81C warming filter')
    return sp.exposure_table(sensitivity, spectrum, False)


@lru_cache(maxsize=64)
def table(stock: str, spectrum: int = 0, filter_81c: bool = False) -> np.ndarray:
    if stock not in NEW_CUSTOM:
        return stocks.table(stock, spectrum, filter_81c)
    return exposure_table(stock, process(stock).film.sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=None)
def fingerprint(stock: str, *, accelerated: bool = False) -> str:
    """Exact process identity; existing stocks delegate verbatim to stocks.fingerprint."""
    if stock not in NEW_CUSTOM:
        return stocks.fingerprint(stock, accelerated=accelerated)
    h = hashlib.sha256(stock.encode())
    deps = [Path(__file__), Path(material.__file__), Path(sp.__file__),
            Path(optics.__file__), Path(grain_v2.__file__)]
    if stock == 'aerocolor125':
        from . import papers
        deps.append(Path(papers.__file__))
    for f in deps:
        h.update(f.read_bytes())
    for p in profile_paths(stock).values():
        h.update(p.read_bytes())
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
    if stock not in NEW_CUSTOM:
        return stocks.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    from . import papers
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    p = process(stock)
    tbl = table(stock, spectrum, filter_81c)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.), tbl)
        return papers.finish(material._density(exposed, p, controls, bias), p, controls, bias, stock, None)

    if len(a) <= material._TILE:
        return run(a).reshape(x.shape)
    out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
    for start in range(0, len(a), material._TILE):
        v = a[start:start + material._TILE]
        out[start:start + len(v)] = run(v)
    return out.reshape(x.shape)


@lru_cache(maxsize=16)
def prepared(stock: str, view_grid: int = 81):
    from . import fast, papers
    if stock not in NEW_CUSTOM:
        return stocks.prepared(stock, view_grid)
    p = process(stock)
    fcurve, fmax = fast._curves(p.film)
    pcurve, pmax = fast._curves(p.paper) if p.paper else (fcurve, fmax)
    if p.paper:
        transmission = np.empty((fast._GRID_LIGHT ** 3, len(sp.WAVELENGTH)), float)
        for offset, slab in fast._transmission(p.film, fast._GRID_LIGHT, fmax):
            transmission[offset:offset + len(slab)] = slab
    else:
        transmission = None
    if papers.uses_scanner(stock, None):
        spec = papers.scan_spec(stock, 'lab_scan_m')
        grid_1d = np.linspace(papers.SCAN_E_MIN, papers.SCAN_E_MAX, view_grid)
        pts = np.stack(np.meshgrid(grid_1d, grid_1d, grid_1d, indexing='ij'), axis=-1).reshape(-1, 3)
        view = np.empty((view_grid ** 3, 3), dtype=float)
        to_xyz = sp.SRGB_TO_XYZ.T
        for offset in range(0, len(pts), 16384):
            rgb = papers.scan_eval(pts[offset:offset + 16384], spec)
            view[offset:offset + len(rgb)] = np.log2(np.maximum(rgb @ to_xyz, 1e-12))
    else:
        support = p.paper or p.film
        view = np.empty((view_grid ** 3, 3), float)
        observer = p.view @ sp.SRGB_TO_XYZ.T
        for offset, slab in fast._transmission(support, view_grid, pmax):
            view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return (p, fast._quad(table(stock, 0)), fcurve, fast._f(1. / fmax), fmax, transmission,
            pcurve, fast._f(1. / pmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=16)
def print_lut(stock: str, warmth: float, tint: float):
    from . import fast
    if stock not in NEW_CUSTOM:
        return stocks.print_lut(stock, warmth, tint)
    p, _, _, _, _, transmission, *_ = prepared(stock, 81)
    bias = np.array([warmth, tint])
    lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
    return fast._quad(np.log10(np.maximum(transmission @ lamp, 1e-15)))


def add_noise(region, origin, shape, stock: str, seed, amount, pitch, maximum):
    """Pixel-area covariance grain matching grain_v2.add_noise."""
    if stock not in NEW_CUSTOM:
        return stocks.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum)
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
    if recipe.settings.stock not in NEW_CUSTOM:
        return stocks.accelerated(rgb, recipe)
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
