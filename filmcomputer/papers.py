"""Alternate output stages (RA-4 papers and spectral scanner) for color negatives.

Kept separate from the frozen material, fast, optics, spectra and stocks
modules so existing stock fingerprints, defaults (Portra Endura when paper is
None) and earlier recipes never drift.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import brentq

from . import emulsions, material, spectra as sp, stocks

# All selectable negative output stages. When paper is None, each negative uses
# its native default (DEFAULTS).
CODES = ('endura', 'crystal_archive', 'kodak_2383', 'lab_scan_m')
PROFILES = {
    'endura': 'kodak_portra_endura',
    'crystal_archive': 'fujifilm_crystal_archive_typeii',
    'kodak_2383': 'kodak_2383',
}
SCANNERS = frozenset(('lab_scan_m',))
LABELS = {
    'endura': 'Portra Endura',
    'crystal_archive': 'Crystal Archive II',
    'kodak_2383': 'Kodak 2383',
    'lab_scan_m': 'Lab Scan M',
}
DEFAULTS = {
    'negative': 'endura',
    'cinestill800t': 'endura',
    'ektar100': 'endura',
    'pro400h': 'crystal_archive',
    'vision3_250d': 'kodak_2383',
    'aerocolor125': 'lab_scan_m',
}

# Scanner log10 transmittance exposure range mapped linearly to [0, 1] in the
# 3D display LUT. +/-2.2 log10 density covers roughly +/-12 stops around neutral.
SCAN_E_MIN = -2.2
SCAN_E_MAX = 2.2

# ISO 5-3 Status M tabulated log10 spectral responsivity (nm -> log10 weight).
# Verified against spectral_film_lut's STATUS_M in tests/test_papers.py.
_STATUS_M = (
    {619: 1.849, 620: 2.109, 630: 4.479, 640: 5.0, 650: 4.899, 660: 4.578,
     670: 4.252, 680: 3.875, 690: 3.491, 700: 3.099, 710: 2.687, 720: 2.269,
     730: 1.859, 740: 1.449, 750: 1.054, 760: 0.654, 770: 0.254, 771: 0.214},
    {469: 1.046, 470: 1.152, 480: 2.207, 490: 3.156, 500: 3.804, 510: 4.272,
     520: 4.626, 530: 4.872, 540: 5.0, 550: 4.995, 560: 4.818, 570: 4.458,
     580: 3.915, 590: 3.172, 600: 2.239, 610: 1.07, 611: 0.95},
    {409: 1.853, 410: 2.103, 420: 4.111, 430: 4.632, 440: 4.871, 450: 5.0,
     460: 4.955, 470: 4.743, 480: 4.343, 490: 3.743, 500: 2.99, 510: 1.852,
     511: 1.632},
)

# Datasheet-solved row-sum=1 3x3 matrices mapping each negative stock's native
# spectral-sensitivity exposures to D65 linear sRGB (24 ColorChecker N Ohta
# reflectances under each stock's reference white, Bradford-adapted to D65).
# Verified against colour-science least-squares fit in tests/test_papers.py.
_M_SENS = {
    'negative': np.array([
        [1.2035482219052338, -0.051973493306342995, -0.15157472859889098],
        [-0.028097675923096792, 1.213806527942765, -0.1857088520196681],
        [-0.05684669578555312, -0.0384283019965592, 1.0952749977821123],
    ], dtype=float),
    'cinestill800t': np.array([
        [1.225878590011219, -0.03217861467415788, -0.19369997533706113],
        [-0.057357436218535826, 1.0830522522554455, -0.02569481603690978],
        [-0.0314799773097945, -0.1152970141513997, 1.146776991461194],
    ], dtype=float),
    'pro400h': np.array([
        [1.289901877269, -0.158281423218, -0.131620454051],
        [-0.033542918648, 1.066362670112, -0.032819751464],
        [-0.037984480910, -0.078112145389, 1.116096626299],
    ], dtype=float),
    'ektar100': np.array([
        [1.097166228932, 0.097177379231, -0.194343608162],
        [-0.041412767858, 1.206968872250, -0.165556104392],
        [-0.038234158468, -0.076062567506, 1.114296725974],
    ], dtype=float),
    'vision3_250d': np.array([
        [1.036806840750, 0.162151021313, -0.198957862063],
        [-0.049604873599, 1.088223544347, -0.038618670747],
        [-0.034989390606, -0.076312892726, 1.111302283333],
    ], dtype=float),
    'aerocolor125': np.array([
        [1.051654355848, 0.200355668061, -0.252010023909],
        [-0.043352585710, 1.322336386825, -0.278983801115],
        [-0.025354432616, -0.250532528064, 1.275886960679],
    ], dtype=float),
}

# Stephen Hill's ACES RRT+ODT fit (sRGB -> AP1 inset, rational curve, AP1 -> sRGB),
# row-normalized for exact neutral invariance.
_ACES_IN = np.array([
    [0.59719, 0.35458, 0.04823],
    [0.07600, 0.90834, 0.01566],
    [0.02840, 0.13383, 0.83777],
], dtype=float)
_ACES_IN /= _ACES_IN.sum(axis=1, keepdims=True)
_ACES_OUT = np.array([
    [1.60475, -0.53108, -0.07367],
    [-0.10208, 1.10813, -0.00605],
    [-0.00327, -0.07276, 1.07602],
], dtype=float)
_ACES_OUT /= _ACES_OUT.sum(axis=1, keepdims=True)


def _rrt_odt(v):
    return (v * (v + 0.0245786) - 0.000090537) / (v * (0.983729 * v + 0.4329510) + 0.238081)


# Exposure gain pinning exact 0.18 middle gray to 0.18 after ACES RRT+ODT.
K_ACES_HILL = float(brentq(lambda k: float(_rrt_odt(0.18 * k)) - 0.18, 0.1, 10.0, xtol=1e-14))
_SRGB_Y = np.array([0.2126390059, 0.7151686788, 0.0721923154], dtype=float)


@dataclass(frozen=True)
class ScanSpec:
    unmix: np.ndarray   # (3, 3) maps -log10(T_M / T_ref) -> native-curve relative log10 H
    matrix: np.ndarray  # (3, 3) maps film-native linear exposure -> D65 linear sRGB
    strength: float     # interlayer DIR coupler strength undone prior to matrix
    k_hill: float       # ACES RRT+ODT 0.18-pinning gain


def default_paper(stock: str) -> str | None:
    return DEFAULTS.get(stock)


def effective(stock: str, code: str | None) -> str | None:
    if not emulsions.is_negative(stock):
        return None
    return code or default_paper(stock)


def override(stock: str, code: str | None) -> str | None:
    if not code or not emulsions.is_negative(stock) or code == default_paper(stock):
        return None
    return code


def alt_codes(stock: str) -> tuple[str, ...]:
    d = default_paper(stock)
    return tuple(c for c in CODES if c != d)


def is_scanner(code: str | None) -> bool:
    return bool(code) and code in SCANNERS


def uses_scanner(stock: str, code: str | None = None) -> bool:
    return is_scanner(effective(stock, code))


def profile_name(code: str) -> str:
    if code not in PROFILES:
        raise ValueError(f'Unknown print paper {code!r}')
    return PROFILES[code]


@lru_cache(maxsize=1)
def status_m_weights() -> np.ndarray:
    """Normalized ISO 5-3 Status M responsivities on sp.WAVELENGTH, shape (81, 3)."""
    v = np.column_stack([
        10.0 ** np.interp(sp.WAVELENGTH, list(c), list(c.values()), left=-np.inf, right=-np.inf)
        for c in _STATUS_M
    ])
    return v / v.sum(axis=0, keepdims=True)


def _default_h_target(stock: str, film: material.Layer, strength: float) -> np.ndarray:
    if stock == 'cinestill800t':
        denom = (stocks._normalized_illuminant(stocks._TUNGSTEN_K)[:, None] * film.sensitivity).sum(axis=0)
        lab_x = (stocks._normalized_illuminant(stocks._LAB_BALANCE_K)[:, None] * film.sensitivity).sum(axis=0) / denom
        lab_h = np.log10(np.maximum(lab_x, 1e-12))
        return lab_h + strength * 0.7 * np.tanh((lab_h - lab_h.mean()) / 0.7)
    return np.zeros(3)


@lru_cache(maxsize=8)
def scan_spec(stock: str, code: str = 'lab_scan_m') -> ScanSpec:
    """Build the fixed densitometric unmixing and display transform for a negative stock."""
    if code != 'lab_scan_m' or stock not in _M_SENS:
        raise ValueError(f'Unsupported scanner {code!r} for stock {stock!r}')
    film, strength = emulsions.film_layer(stock)
    weights = status_m_weights()

    def scan_d(d):
        t = 10.0 ** (-(film.base[None, :] + d @ film.dye))
        return -np.log10(np.maximum(t @ weights, 1e-12))

    h0 = _default_h_target(stock, film, strength)
    d0 = film.develop(h0[None, :])[0]
    eps = 1e-4
    jac = np.column_stack([
        (scan_d((d0 + np.eye(3)[c] * eps)[None, :])[0] -
         scan_d((d0 - np.eye(3)[c] * eps)[None, :])[0]) / (2.0 * eps)
        for c in range(3)
    ])
    j_inv = np.linalg.inv(jac)

    # Fit straight-line midtone slope per dye channel over +/-0.8 log10 H (~+/-2.7 EV).
    # Dividing by a single scalar per channel preserves the film's real H&D toe,
    # shoulder, and per-channel crossover instead of erasing them.
    h_grid = np.linspace(-0.8, 0.8, 161)
    d_grid = film.develop(np.repeat(h_grid[:, None], 3, axis=1))
    gamma_c = np.polyfit(h_grid, d_grid, 1)[0]
    unmix = j_inv / gamma_c[:, None]
    return ScanSpec(unmix=unmix, matrix=_M_SENS[stock], strength=float(strength), k_hill=K_ACES_HILL)


def scan_eval(e: np.ndarray, spec: ScanSpec) -> np.ndarray:
    """Map scanner log10 exposure e = log10(T_M / T_ref) to pre-gamut linear sRGB.

    Exact match to native/iPad/Core/Material.hpp::scanEval.
    """
    arr = np.asarray(e, dtype=float)
    single = arr.ndim == 1
    x = arr[None, :] if single else arr

    # dD = -e -> native-curve relative log10 exposure via Jacobian unmix / gamma_c.
    h_il = (-x) @ spec.unmix.T

    # Undo relative DIR interlayer saturation boost before M_sens so chroma stays 1.0x.
    h = h_il.copy()
    if spec.strength != 0.0:
        for _ in range(5):
            mean = h.mean(axis=1, keepdims=True)
            th = np.tanh((h - mean) / 0.7)
            h -= (h + spec.strength * 0.7 * th - h_il) / (1.0 + spec.strength * (1.0 - th * th) * (2.0 / 3.0))

    lin_srgb = (0.18 * (10.0 ** np.clip(h, -4.5, 4.5))) @ spec.matrix.T

    # Pull any negative channel smoothly toward positive luminance Y so bright
    # out-of-gamut blues never hard-clamp red to 0 and clip electric cyan.
    y = np.maximum(lin_srgb @ _SRGB_Y, 1e-12)
    low = lin_srgb.min(axis=1)
    s = np.where(low < 0.0, y / np.maximum(y - low, 1e-12), 1.0)
    rgb = (y[:, None] + (lin_srgb - y[:, None]) * s[:, None]) * spec.k_hill

    # Stephen Hill ACES RRT+ODT fit. Floor at 1e-6 so AP1 -> XYZ stays strictly
    # positive in the log2 display LUT; caller applies material._gamut once.
    v = np.maximum(_rrt_odt(np.maximum(rgb @ _ACES_IN.T, 0.0)), 1e-6)
    out = v @ _ACES_OUT.T
    return out[0] if single else out


def viewer(base: material.Process, stock: str, code: str | None):
    """Return a pointwise (3,) -> (3,) pre-gamut linear sRGB evaluator for paper/scanner."""
    if uses_scanner(stock, code):
        spec = scan_spec(stock, 'lab_scan_m')
        return lambda x: scan_eval(x, spec)
    return lambda x: material._transmit(base.paper.develop(x[None, :]), base.paper.dye, base.view)[0]


def finish(d: np.ndarray, p: material.Process, controls, bias: np.ndarray,
           stock: str, code: str | None) -> np.ndarray:
    """Reference finish stage for both RA-4/ECP papers and the Status M scanner."""
    if uses_scanner(stock, code) and p.paper is not None:
        lamp = p.lamp * 10.0 ** (p.filters @ bias)[:, None]
        paper_x = material._transmit(d, p.film.dye, lamp)
        e = np.log10(np.maximum(paper_x, 1e-15)) + material._LOG2 * controls.print_ev
        return material._gamut(scan_eval(e, scan_spec(stock, 'lab_scan_m')))
    return material._finish(d, p, controls, bias)


def _scanner_layer() -> material.Layer:
    # Divide Status M weights by the 3200 K enlarger source so that
    # (source * 10^-film.base) * sensitivity equals 10^-film.base * W_status_m.
    source = stocks._planck(3200.0)
    sens = status_m_weights() / source[:, None]
    knots = np.array([SCAN_E_MIN, SCAN_E_MAX], dtype=float)
    vals = np.array([0.0, 1.0], dtype=float)
    curves = tuple(PchipInterpolator(knots, vals) for _ in range(3))
    return material.Layer(sens, np.zeros((3, len(sp.WAVELENGTH)), dtype=float),
                          np.zeros(len(sp.WAVELENGTH), dtype=float), curves, SCAN_E_MIN, SCAN_E_MAX)


@lru_cache(maxsize=32)
def process(stock: str, code: str | None = None) -> material.Process:
    """Return the stock Process re-balanced on an alternate print paper or scanner."""
    pcode = override(stock, code)
    if not pcode:
        return emulsions.process(stock)
    from . import balance
    base = emulsions.process(stock)
    h_target = _default_h_target(stock, base.film, base.strength)

    if is_scanner(pcode):
        paper = _scanner_layer()
        view = np.zeros((len(sp.WAVELENGTH), 3), dtype=float)
        solved = balance._solve_enlarger(replace(base, paper=paper, view=view), h_target,
                                         stock=stock, paper_code=pcode)
        spec = scan_spec(stock, pcode)

        def scan_at(x):
            return np.log2(np.maximum(scan_eval(x, spec), 1e-12))

        ptangent = np.column_stack([(scan_at(v) - scan_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
        correction = np.linalg.solve(ptangent, material._BIAS)
        return replace(solved, correction=correction)

    paper = material._profile(profile_name(pcode))
    view = sp.viewing(paper.base)

    def see(x):
        return material._transmit(paper.develop(x[None, :]), paper.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)
    solved = balance._solve_enlarger(replace(base, paper=paper, view=view), h_target,
                                     stock=stock, paper_code=pcode)

    def paper_at(x):
        return np.log2(see(grey + x))

    ptangent = np.column_stack([(paper_at(v) - paper_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    correction = np.linalg.solve(ptangent, material._BIAS)
    return replace(solved, correction=correction)


@lru_cache(maxsize=32)
def prepared(stock: str, view_grid: int = 81, code: str | None = None):
    """Build accelerated preview/print tables for an alternate print paper or scanner."""
    pcode = override(stock, code)
    if not pcode:
        return emulsions.prepared(stock, view_grid)
    from . import fast
    p = process(stock, pcode)
    _, exposure, fcurve, finv, fmax, transmission, *_ = emulsions.prepared(stock, view_grid)

    if is_scanner(pcode):
        spec = scan_spec(stock, pcode)
        pcurve, pmax = fast._curves(p.paper)
        grid_1d = np.linspace(SCAN_E_MIN, SCAN_E_MAX, view_grid)
        pts = np.stack(np.meshgrid(grid_1d, grid_1d, grid_1d, indexing='ij'), axis=-1).reshape(-1, 3)
        view = np.empty((view_grid ** 3, 3), dtype=float)
        to_xyz = sp.SRGB_TO_XYZ.T
        for offset in range(0, len(pts), 16384):
            rgb = scan_eval(pts[offset:offset + 16384], spec)
            view[offset:offset + len(rgb)] = np.log2(np.maximum(rgb @ to_xyz, 1e-12))
        return (p, exposure, fcurve, finv, fmax, transmission,
                pcurve, fast._f(1.0 / pmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))

    pcurve, pmax = fast._curves(p.paper)
    view = np.empty((view_grid ** 3, 3), float)
    observer = p.view @ sp.SRGB_TO_XYZ.T
    for offset, slab in fast._transmission(p.paper, view_grid, pmax):
        view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return (p, exposure, fcurve, finv, fmax, transmission,
            pcurve, fast._f(1. / pmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=8)
def fingerprint(code: str) -> str:
    """Exact identity of an alternate output profile/scanner and implementation."""
    h = hashlib.sha256(code.encode())
    h.update(Path(__file__).read_bytes())
    if code in PROFILES:
        h.update(material._path(profile_name(code)).read_bytes())
    elif code not in SCANNERS:
        raise ValueError(f'Unknown print paper {code!r}')
    return h.hexdigest()


def model(base: str, stock: str, code: str | None = None) -> str:
    pcode = override(stock, code)
    if pcode:
        return hashlib.sha256((base + fingerprint(pcode) + pcode).encode()).hexdigest()
    return base
