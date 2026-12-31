"""Opt-in 81-Band Spectral B&W Sheet Film, Physical Kodak Wratten Filters,
and Silver-Gelatin Multigrade Baryta Fiber Paper (Neutral / Warmtone / Selenium).

Kept strictly separate from frozen core modules (material.py, spectra.py, optics.py,
filters.py, papers.py, stocks.py, types.py) and filmcomputer/stock_versions.json
so all 39 registered color/neutral stocks and 75 prior stock revisions remain
100% bit-identical.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
import hashlib
import math
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import brentq

from . import filters, material, optics, spectra as sp

WL = sp.WAVELENGTH  # 380..780 nm, 5 nm step (81 bands)
_LOG2 = math.log10(2.0)
_MID = material._MID

BW_CODES = ('acros100', 'trix400', 'delta100', 'hp5plus', 'doublex5222', 'ortho80')
BW_NAMES = {
    'acros100': 'Acros 100 II',
    'trix400': 'Tri-X 400',
    'delta100': 'Delta 100',
    'hp5plus': 'HP5 Plus 400',
    'doublex5222': 'Double-X 5222',
    'ortho80': 'Ortho Plus 80',
}
WRATTEN_CODES = ('W8', 'W21', 'W25', 'W11')
WRATTEN_SLOT = {'W8': 8, 'W21': 9, 'W25': 10, 'W11': 11}
BW_TONES = ('neutral_fb', 'warmtone_fb', 'selenium_fb')
BW_TONE_TO_INT = {None: 0, 'neutral_fb': 0, 'warmtone_fb': 1, 'selenium_fb': 2}
DEFAULT_GRADE = 2.0
PAPER_DMAX = 2.15

# ---------------------------------------------------------------------------
# 1. Digitized 81-Band B&W Sheet Film Spectral Sensitivity & H&D Curves
# ---------------------------------------------------------------------------

_ACROS_LOG_SENS = {
    375.0: 2.56, 390.0: 2.66, 405.0: 2.71, 420.0: 2.70, 440.0: 2.65,
    460.0: 2.56, 480.0: 2.41, 495.0: 2.33, 510.0: 2.37, 525.0: 2.46,
    540.0: 2.53, 555.0: 2.56, 570.0: 2.54, 585.0: 2.47, 600.0: 2.36,
    610.0: 2.26, 620.0: 2.02, 628.0: 1.65, 635.0: 1.15, 642.0: 0.55,
    650.0: -0.25, 660.0: -1.50, 680.0: -4.00, 780.0: -6.00,
}

_TRIX_LOG_SENS = {
    300.1: 2.4887, 321.9: 2.5772, 340.1: 2.6570, 354.3: 2.6946,
    378.7: 2.7090, 399.7: 2.6975, 420.9: 2.6709, 439.4: 2.6171,
    455.0: 2.5500, 472.7: 2.4227, 485.9: 2.3157, 497.2: 2.2417,
    506.1: 2.2232, 514.0: 2.2434, 529.8: 2.3163, 548.4: 2.3944,
    564.3: 2.4424, 575.6: 2.4539, 587.9: 2.4140, 596.6: 2.3764,
    605.6: 2.3770, 613.0: 2.4030, 620.0: 2.4146, 625.3: 2.3938,
    630.4: 2.3261, 634.6: 2.2203, 643.7: 1.6766, 650.0: 1.1155,
    657.6: 0.5313, 665.0: 0.1553, 668.3: 0.0107, 680.0: -1.50,
    700.0: -4.00, 780.0: -6.00,
}

_DELTA_LOG_SENS = {
    375.0: 2.32, 390.0: 2.46, 410.0: 2.53, 430.0: 2.52, 450.0: 2.48,
    470.0: 2.40, 490.0: 2.32, 505.0: 2.32, 525.0: 2.39, 545.0: 2.44,
    565.0: 2.46, 585.0: 2.43, 605.0: 2.40, 620.0: 2.37, 632.0: 2.22,
    642.0: 1.80, 650.0: 1.20, 658.0: 0.45, 665.0: -0.45, 680.0: -2.80,
    780.0: -6.00,
}

# Ilford HP5 Plus 400 (Ilford Technical Info: classic panchromatic, smooth green response, 655 nm red cutoff)
_HP5_LOG_SENS = {
    375.0: 2.44, 395.0: 2.56, 415.0: 2.61, 435.0: 2.59, 455.0: 2.52,
    475.0: 2.42, 495.0: 2.33, 515.0: 2.34, 535.0: 2.41, 555.0: 2.46,
    575.0: 2.47, 595.0: 2.45, 615.0: 2.42, 630.0: 2.36, 642.0: 2.08,
    652.0: 1.48, 660.0: 0.72, 668.0: -0.15, 680.0: -1.90, 700.0: -4.20,
    780.0: -6.00,
}

# Kodak Eastman Double-X 5222 (Kodak Pub. H-1-5222t: strong blue/violet & cinema red peak ~625 nm)
_DOUBLEX_LOG_SENS = {
    375.0: 2.62, 395.0: 2.74, 415.0: 2.78, 435.0: 2.72, 455.0: 2.58,
    475.0: 2.40, 495.0: 2.24, 515.0: 2.25, 535.0: 2.36, 555.0: 2.43,
    575.0: 2.45, 595.0: 2.44, 615.0: 2.48, 628.0: 2.46, 640.0: 2.15,
    650.0: 1.38, 660.0: 0.45, 670.0: -0.65, 685.0: -2.60, 710.0: -4.60,
    780.0: -6.00,
}

# Ilford Ortho Plus 80 (Ilford Technical Info: true orthochromatic blue-green emulsion, sharp 570-585 nm red cutoff)
_ORTHO80_LOG_SENS = {
    375.0: 2.50, 395.0: 2.60, 415.0: 2.64, 435.0: 2.63, 455.0: 2.58,
    475.0: 2.50, 495.0: 2.45, 515.0: 2.48, 535.0: 2.52, 550.0: 2.48,
    562.0: 2.26, 572.0: 1.68, 582.0: 0.78, 592.0: -0.25, 605.0: -1.45,
    620.0: -2.65, 640.0: -3.80, 680.0: -5.20, 780.0: -6.00,
}

_ACROS_HD = {
    -2.10: 0.130, -1.80: 0.136, -1.50: 0.155, -1.20: 0.205, -0.90: 0.295,
    -0.60: 0.425, -0.30: 0.585,  0.00: 0.755,  0.30: 0.925,  0.60: 1.090,
     0.90: 1.242,  1.20: 1.375,  1.50: 1.488,  1.80: 1.580,  2.10: 1.652,
     2.40: 1.705,
}

_TRIX_HD = {
    -2.10: 0.275, -1.80: 0.285, -1.50: 0.308, -1.20: 0.365, -0.90: 0.470,
    -0.60: 0.625, -0.30: 0.820,  0.00: 1.025,  0.30: 1.230,  0.60: 1.422,
     0.90: 1.588,  1.20: 1.725,  1.50: 1.835,  1.80: 1.922,  2.10: 1.988,
     2.40: 2.035,
}

_DELTA_HD = {
    -2.10: 0.110, -1.80: 0.118, -1.50: 0.145, -1.20: 0.208, -0.90: 0.312,
    -0.60: 0.455, -0.30: 0.618,  0.00: 0.785,  0.30: 0.952,  0.60: 1.118,
     0.90: 1.280,  1.20: 1.434,  1.50: 1.572,  1.80: 1.692,  2.10: 1.790,
     2.40: 1.865,
}

# Ilford HP5 Plus 400 (ID-11 1:1): long forgiving shoulder, open shadows, gentle midtone slope (~0.58)
_HP5_HD = {
    -2.10: 0.235, -1.80: 0.244, -1.50: 0.268, -1.20: 0.324, -0.90: 0.422,
    -0.60: 0.556, -0.30: 0.718,  0.00: 0.890,  0.30: 1.062,  0.60: 1.226,
     0.90: 1.378,  1.20: 1.514,  1.50: 1.630,  1.80: 1.724,  2.10: 1.798,
     2.40: 1.852,
}

# Kodak Double-X 5222 (D-96 cinema): deep punchy midtone S-curve (~0.68), strong highlight snap
_DOUBLEX_HD = {
    -2.10: 0.205, -1.80: 0.214, -1.50: 0.238, -1.20: 0.296, -0.90: 0.408,
    -0.60: 0.568, -0.30: 0.762,  0.00: 0.968,  0.30: 1.174,  0.60: 1.368,
     0.90: 1.542,  1.20: 1.692,  1.50: 1.816,  1.80: 1.912,  2.10: 1.984,
     2.40: 2.036,
}

# Ilford Ortho Plus 80 (ID-11): crisp sheet-film curve, low base fog, tight highlight separation
_ORTHO80_HD = {
    -2.10: 0.115, -1.80: 0.123, -1.50: 0.150, -1.20: 0.215, -0.90: 0.326,
    -0.60: 0.478, -0.30: 0.654,  0.00: 0.838,  0.30: 1.022,  0.60: 1.200,
     0.90: 1.368,  1.20: 1.522,  1.50: 1.656,  1.80: 1.768,  2.10: 1.856,
     2.40: 1.922,
}

# Physical Kodak Wratten B&W optical contrast filters (Kodak Pub. B-3)
def _interp_T(pts: dict[float, float]) -> np.ndarray:
    xs = np.array(sorted(pts), dtype=float)
    ys = np.array([pts[k] for k in xs], dtype=float)
    return np.clip(PchipInterpolator(xs, ys)(WL), 1e-6, 1.0)


_WRATTEN_T: dict[str, np.ndarray] = {
    'W8': _interp_T({
        380: 1e-4, 440: 1e-4, 455: 0.002, 465: 0.035, 470: 0.120,
        475: 0.280, 480: 0.460, 485: 0.600, 490: 0.700, 500: 0.790,
        510: 0.840, 525: 0.875, 550: 0.895, 600: 0.905, 700: 0.910, 780: 0.910,
    }),
    'W21': _interp_T({
        380: 1e-4, 525: 1e-4, 535: 0.003, 540: 0.020, 545: 0.110,
        550: 0.300, 555: 0.520, 560: 0.680, 565: 0.770, 570: 0.825,
        580: 0.870, 600: 0.895, 650: 0.905, 780: 0.905,
    }),
    'W25': _interp_T({
        380: 1e-4, 575: 1e-4, 585: 0.002, 590: 0.018, 595: 0.120,
        600: 0.340, 605: 0.560, 610: 0.710, 615: 0.800, 620: 0.845,
        630: 0.875, 650: 0.895, 700: 0.905, 780: 0.905,
    }),
    'W11': _interp_T({
        380: 1e-4, 430: 0.001, 450: 0.015, 465: 0.075, 480: 0.210,
        495: 0.370, 510: 0.490, 525: 0.555, 535: 0.560, 550: 0.515,
        565: 0.435, 580: 0.345, 595: 0.250, 610: 0.175, 625: 0.115,
        640: 0.072, 660: 0.036, 680: 0.018, 700: 0.010, 740: 0.006, 780: 0.005,
    }),
}

# Digitized Kodak Polymax Fine-Art Fiber Paper curves (Grades 1..4)
_POLYMAX_G1 = {
    0.2030: 0.0392, 0.3303: 0.0403, 0.5525: 0.0425, 0.6970: 0.0500,
    0.7725: 0.0587, 0.8243: 0.0770, 0.8675: 0.1029, 0.9365: 0.1579,
    1.0325: 0.2777, 1.1587: 0.4579, 1.3129: 0.6846, 1.4521: 0.8918,
    1.5707: 1.0839, 1.6926: 1.2921, 1.7983: 1.5069, 1.9159: 1.7896,
    2.0044: 2.0012, 2.0874: 2.1641, 2.1273: 2.2191, 2.1737: 2.2569,
    2.2719: 2.2947, 2.3927: 2.2990, 2.5070: 2.2968, 2.7939: 2.2990,
}
_POLYMAX_G2 = {
    0.3074: 0.0352, 0.4312: 0.0363, 0.5849: 0.0405, 0.7001: 0.0480,
    0.7844: 0.0640, 0.8399: 0.0907, 0.9242: 0.1579, 1.0310: 0.2742,
    1.1291: 0.4203, 1.2722: 0.6656, 1.3789: 0.8555, 1.4888: 1.0646,
    1.6094: 1.2833, 1.7215: 1.5628, 1.7951: 1.7580, 1.8677: 1.9415,
    1.9242: 2.0705, 1.9851: 2.1697, 2.0416: 2.2241, 2.1270: 2.2711,
    2.2124: 2.2935, 2.3116: 2.3009, 2.4226: 2.3020, 2.5944: 2.3052,
}
_POLYMAX_G3 = {
    0.4079: 0.0371, 0.5741: 0.0382, 0.7100: 0.0414, 0.7725: 0.0479,
    0.8286: 0.0543, 0.8675: 0.0651, 0.9009: 0.0792, 0.9505: 0.1094,
    1.0098: 0.1644, 1.0659: 0.2335, 1.1587: 0.3716, 1.2978: 0.6123,
    1.4359: 0.8831, 1.5330: 1.1238, 1.6279: 1.4065, 1.7164: 1.6914,
    1.8156: 1.9763, 1.8706: 2.0983, 1.9094: 2.1598, 1.9429: 2.1986,
    2.0033: 2.2483, 2.0993: 2.2968, 2.2018: 2.3152, 2.3560: 2.3163,
    2.6926: 2.3184,
}
_POLYMAX_G4 = {
    0.6126: 0.0363, 0.7385: 0.0395, 0.8431: 0.0405, 0.9669: 0.0405,
    1.0736: 0.0448, 1.1590: 0.0565, 1.2188: 0.0789, 1.2796: 0.1205,
    1.3308: 0.1675, 1.3949: 0.2443, 1.4493: 0.3435, 1.4963: 0.4608,
    1.5688: 0.6720, 1.6446: 0.9067, 1.7503: 1.2374, 1.8762: 1.6556,
    1.9562: 1.9201, 2.0192: 2.0929, 2.0459: 2.1473, 2.0758: 2.1964,
    2.1366: 2.2583, 2.1974: 2.2892, 2.2839: 2.3063, 2.3949: 2.3127,
}

# Fixed 65-point centered Polymax paper grid shared identically between Python and C++17.
PAPER_GRID_LO = -1.60
PAPER_GRID_HI = 1.60
PAPER_GRID_N = 65
PAPER_GRID_X = np.linspace(PAPER_GRID_LO, PAPER_GRID_HI, PAPER_GRID_N)

_VIEW_D50 = sp.observer(sp._cie()[2], sp.SRGB_TO_XYZ)  # (81, 3) D50 -> linear sRGB
_BLUE_ABS = 0.5 * (1.0 - np.tanh((WL - 475.0) / 45.0))
_GREEN_ABS = np.exp(-0.5 * ((WL - 542.0) / 40.0) ** 2)
_RED_ABS = 0.5 * (1.0 + np.tanh((WL - 600.0) / 48.0))


def is_bw_stock(stock: str | None) -> bool:
    return stock in BW_CODES


def normalize_filter(code: str | None) -> str | None:
    if code is None or code == '' or code == 'bare':
        return None
    if code not in WRATTEN_CODES:
        raise ValueError(f'Unknown B&W Wratten filter {code!r}')
    return code


def normalize_tone(tone: str | None) -> str | None:
    if tone is None or tone == '' or tone == 'neutral_fb':
        return None
    if tone not in BW_TONES:
        raise ValueError(f'Unknown B&W fiber paper tone {tone!r}')
    return tone


def normalize_grade(grade: float | None) -> float | None:
    if grade is None:
        return None
    g = float(grade)
    if not math.isfinite(g) or not (0.0 <= g <= 5.0):
        raise ValueError('B&W paper grade must be between 0.0 and 5.0')
    g = round(g, 2)
    return None if abs(g - DEFAULT_GRADE) < 1e-6 else g


def normalize_split_ev(ev: float | None) -> float | None:
    if ev is None:
        return None
    v = float(ev)
    if not math.isfinite(v) or not (-2.0 <= v <= 2.0):
        raise ValueError('B&W split-grade exposure must be between -2.0 and +2.0 EV')
    return round(v, 3)


def normalize_split_pair(split_soft: float | None, split_hard: float | None) -> tuple[float | None, float | None]:
    if split_soft is None and split_hard is None:
        return (None, None)
    s = 0.0 if split_soft is None else normalize_split_ev(split_soft)
    h = 0.0 if split_hard is None else normalize_split_ev(split_hard)
    return (s, h)


@lru_cache(maxsize=1)
def implementation() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def fingerprint(stock: str, *, accelerated: bool = False) -> str:
    if stock not in BW_CODES:
        raise ValueError(f'Unknown B&W stock {stock!r}')
    tag = 'bw-fast-v1' if accelerated else 'bw-ref-v1'
    return hashlib.sha256((implementation() + stock + tag).encode()).hexdigest()


def model(base: str, *, bw_filter: str | None = None, bw_grade: float | None = None,
          bw_tone: str | None = None, bw_split_soft: float | None = None,
          bw_split_hard: float | None = None) -> str:
    flt = normalize_filter(bw_filter)
    grd = normalize_grade(bw_grade)
    ton = normalize_tone(bw_tone)
    s_soft, s_hard = normalize_split_pair(bw_split_soft, bw_split_hard)
    out = base
    tag = implementation()
    if flt is not None:
        out = hashlib.sha256((out + tag + f'bw-filter-{flt}-v1').encode()).hexdigest()
    if s_soft is not None or s_hard is not None:
        out = hashlib.sha256((out + tag + f'bw-split-{s_soft:.3f}-{s_hard:.3f}-v1').encode()).hexdigest()
    elif grd is not None:
        out = hashlib.sha256((out + tag + f'bw-grade-{grd:.2f}-v1').encode()).hexdigest()
    if ton is not None:
        out = hashlib.sha256((out + tag + f'bw-tone-{ton}-v1').encode()).hexdigest()
    return out


def wratten_transmission(code: str) -> np.ndarray:
    return _WRATTEN_T[code].copy()


@lru_cache(maxsize=8)
def emulsion_sensitivity(code: str) -> np.ndarray:
    pts = {
        'acros100': _ACROS_LOG_SENS,
        'trix400': _TRIX_LOG_SENS,
        'delta100': _DELTA_LOG_SENS,
        'hp5plus': _HP5_LOG_SENS,
        'doublex5222': _DOUBLEX_LOG_SENS,
        'ortho80': _ORTHO80_LOG_SENS,
    }[code]
    xs = np.array(sorted(pts), dtype=float)
    ys = np.array([pts[k] for k in xs], dtype=float)
    log_s = PchipInterpolator(xs, ys)(WL)
    log_s = log_s - float(np.max(log_s))
    return 10.0 ** log_s


def filter_factor_stops(emulsion_code: str, wratten_code: str) -> float:
    d55 = sp._cie()[1]
    s = emulsion_sensitivity(emulsion_code)
    t = _WRATTEN_T[wratten_code]
    return float(math.log2(float(np.sum(d55 * s)) / float(np.sum(d55 * t * s))))


@lru_cache(maxsize=4)
def _centered_polymax_tables() -> np.ndarray:
    """Return (4, 65) centered Polymax G1..G4 silver density tables on PAPER_GRID_X."""
    out = np.empty((4, PAPER_GRID_N), dtype=float)
    for idx, pts in enumerate((_POLYMAX_G1, _POLYMAX_G2, _POLYMAX_G3, _POLYMAX_G4)):
        xs = np.array(sorted(pts), dtype=float)
        ys = np.maximum.accumulate(np.array([pts[k] for k in xs], dtype=float))
        d_s = (ys - ys[0]) * (PAPER_DMAX / float(ys[-1] - ys[0]))
        f_raw = PchipInterpolator(xs, d_s)
        h_ref = brentq(lambda h: float(f_raw(h)) - 0.70, float(xs[0]), float(xs[-1]))
        xc = xs - h_ref
        out[idx] = np.clip(PchipInterpolator(xc, d_s)(np.clip(PAPER_GRID_X, xc[0], xc[-1])), 0.0, PAPER_DMAX)
    return out


def paper_grade_values(grade: float) -> np.ndarray:
    """Evaluate monotonic silver density on PAPER_GRID_X for continuous Multigrade [0.0..5.0]."""
    g = float(np.clip(grade, 0.0, 5.0))
    tabs = _centered_polymax_tables()
    if g < 1.0:
        # Softer than Grade 1 (Grade 0..1): stretch x-axis around 0
        scale = 1.0 / (1.0 + 0.35 * (1.0 - g))
        vals = np.interp(PAPER_GRID_X * scale, PAPER_GRID_X, tabs[0])
    elif g <= 4.0:
        i0 = min(2, int(math.floor(g - 1.0)))
        a = (g - 1.0) - float(i0)
        vals = (1.0 - a) * tabs[i0] + a * tabs[i0 + 1]
    else:
        # Harder than Grade 4 (Grade 4..5): compress x-axis around 0
        scale = 1.0 + 0.35 * (g - 4.0)
        vals = np.interp(PAPER_GRID_X * scale, PAPER_GRID_X, tabs[3])
    return np.maximum.accumulate(np.clip(vals, 0.0, PAPER_DMAX))


def baryta_reflectance_srgb(d_silver: np.ndarray | float, tone: str | None = None) -> np.ndarray:
    """Exact 81-band Beer-Lambert D50 baryta fiber reflection -> pre-gamut linear sRGB.

    Exact match to native/iPad/Core/Material.hpp::bwBarytaRgb.
    """
    t = 'neutral_fb' if tone is None else tone
    d = np.asarray(d_silver, dtype=float)
    scalar = d.ndim == 0
    g = np.clip(d.reshape(-1), 0.0, 2.30)

    if t == 'neutral_fb':
        base_d = 0.036 + 0.008 * _BLUE_ABS + 0.002 * _GREEN_ABS
        d_spec = base_d[None, :] + g[:, None] * (1.0 + 0.004 * _BLUE_ABS[None, :])
    elif t == 'warmtone_fb':
        base_d = 0.033 + 0.044 * _BLUE_ABS + 0.011 * _GREEN_ABS
        warm_w = np.exp(-0.5 * ((g - 0.52) / 0.52) ** 2) * np.minimum(g / 0.20, 1.0)
        d_spec = (
            base_d[None, :]
            + g[:, None] * (1.0 + 0.018 * _BLUE_ABS[None, :] + 0.006 * _GREEN_ABS[None, :] - 0.008 * _RED_ABS[None, :])
            + (0.042 * warm_w)[:, None] * (_BLUE_ABS + 0.22 * _GREEN_ABS)[None, :]
        )
    elif t == 'selenium_fb':
        base_d = 0.033 + 0.044 * _BLUE_ABS + 0.010 * _GREEN_ABS
        warm_w = np.exp(-0.5 * ((g - 0.50) / 0.44) ** 2) * np.minimum(g / 0.16, 1.0)
        sel_w = 0.5 * (1.0 + np.tanh((g - 1.24) / 0.30))
        d_boost = 0.12 * sel_w * np.clip((g - 1.05) / 1.10, 0.0, 1.0)
        d_eff = g + d_boost
        d_spec = (
            base_d[None, :]
            + d_eff[:, None]
            + (0.048 * warm_w)[:, None] * (_BLUE_ABS + 0.20 * _GREEN_ABS)[None, :]
            + (0.115 * sel_w * np.minimum(g / 1.20, 1.0))[:, None]
              * (0.98 * _GREEN_ABS + 0.92 * _RED_ABS - 0.64 * _BLUE_ABS)[None, :]
        )
        d_spec = np.maximum(d_spec, base_d[None, :])
    else:
        raise ValueError(f'Unknown B&W fiber paper tone {t!r}')

    refl = 10.0 ** (-d_spec)
    rgb = np.maximum(refl @ _VIEW_D50, 1e-6)
    return rgb[0] if scalar else rgb.reshape(d.shape + (3,))


def split_grade_silver(x: np.ndarray | float, split_soft: float = 0.0, split_hard: float = 0.0) -> np.ndarray | float:
    """Physical dual-exposure VC paper (Grade 0 soft + Grade 5 hard) sharing finite silver D-max.

    Highlights (low logH) are governed by Grade 0; shadows & midtone bite (high logH) are driven
    by Grade 5, combined via saturating Beer-Lambert silver pool: Dmax * (1 - (1 - f0)(1 - f5)).
    Matches native/iPad/Core/Material.hpp::bwPaperSilver exactly.
    """
    scalar = np.ndim(x) == 0
    xv = np.asarray(x, dtype=float)
    g0_vals = paper_grade_values(0.0)
    g5_vals = paper_grade_values(5.0)
    f0 = np.interp(xv + _LOG2 * float(split_soft), PAPER_GRID_X, g0_vals) / PAPER_DMAX
    f5 = np.interp(xv + _LOG2 * float(split_hard), PAPER_GRID_X, g5_vals) / PAPER_DMAX
    d = np.clip(PAPER_DMAX * (1.0 - (1.0 - f0) * (1.0 - f5)), 0.0, PAPER_DMAX)
    return float(d) if scalar else d


@lru_cache(maxsize=64)
def paper_enlarger_offset(grade: float, tone: str | None) -> float:
    """Solve enlarger paper logE offset so exact mid-gray negative density -> Y = 0.1800."""
    vals = paper_grade_values(grade)
    pcurve = PchipInterpolator(PAPER_GRID_X, vals)

    def print_y(h_off: float) -> float:
        ds = float(pcurve(np.clip(h_off, PAPER_GRID_LO, PAPER_GRID_HI)))
        rgb = baryta_reflectance_srgb(ds, tone)
        return float(rgb @ sp.SRGB_TO_XYZ[1])

    return float(brentq(lambda h: print_y(h) - _MID, PAPER_GRID_LO, PAPER_GRID_HI, xtol=1e-12))


@lru_cache(maxsize=16)
def paper_split_enlarger_offset(tone: str | None) -> float:
    """Solve neutral split-grade (soft=0, hard=0) logE offset so Zone V hits exact Y = 0.1800."""
    def print_y(h_off: float) -> float:
        ds = float(split_grade_silver(h_off, 0.0, 0.0))
        rgb = baryta_reflectance_srgb(ds, tone)
        return float(rgb @ sp.SRGB_TO_XYZ[1])

    return float(brentq(lambda h: print_y(h) - _MID, PAPER_GRID_LO, PAPER_GRID_HI, xtol=1e-12))


def optic(code: str) -> optics.Optics:
    """Physical B&W sheet film optics: pure achromatic silver grain (correlation=1.0)."""
    specs = {
        # scatter, tail, fraction, inhib, ret_frac, ret_um, inhib_um, grain_um, rms_conc, corr
        'acros100':    (2.2,  7.5, 0.12, 0.08, 0.020, 55.0, 26.0, 3.8, 0.024, 1.0),
        'trix400':     (3.6, 12.0, 0.18, 0.12, 0.040, 65.0, 32.0, 6.8, 0.058, 1.0),
        'delta100':    (2.5,  8.2, 0.13, 0.09, 0.025, 58.0, 28.0, 4.4, 0.031, 1.0),
        'hp5plus':     (3.4, 11.4, 0.17, 0.11, 0.036, 62.0, 30.0, 6.4, 0.054, 1.0),
        'doublex5222': (3.2, 11.8, 0.19, 0.12, 0.068, 72.0, 30.0, 6.0, 0.050, 1.0),
        'ortho80':     (2.1,  7.2, 0.11, 0.08, 0.018, 52.0, 25.0, 3.9, 0.026, 1.0),
    }
    sc, tl, fr, inh, rf, ru, iu, gu, rms, corr = specs[code]
    return optics.Optics(
        scatter_um=(sc, sc, sc),
        tail_um=(tl, tl, tl),
        tail_fraction=(fr, fr, fr),
        inhibition=(inh, inh, inh),
        return_fraction=(rf, rf, rf),
        return_um=ru,
        inhibition_um=iu,
        grain_um=gu,
        concentration_rms=rms,
        correlation=corr,
    )


def film_layer(code: str) -> material.Layer:
    s1 = emulsion_sensitivity(code)
    sens = np.repeat(s1[:, None], 3, axis=1)
    pts = {
        'acros100': _ACROS_HD,
        'trix400': _TRIX_HD,
        'delta100': _DELTA_HD,
        'hp5plus': _HP5_HD,
        'doublex5222': _DOUBLEX_HD,
        'ortho80': _ORTHO80_HD,
    }[code]
    hx = np.array(sorted(pts), dtype=float)
    hy = np.array([pts[k] for k in hx], dtype=float)
    curve = PchipInterpolator(hx, hy)
    # Neutral metallic silver dye: sum_c d_c * dye_c == d_silver across all 81 wavelengths
    dye = np.full((3, len(WL)), 1.0 / 3.0, dtype=float)
    base = np.zeros(len(WL), dtype=float)
    return material.Layer(sens, dye, base, (curve, curve, curve), float(hx[0]), float(hx[-1]))


def paper_layer(grade: float = DEFAULT_GRADE, split_soft: float | None = None,
                split_hard: float | None = None) -> material.Layer:
    if split_soft is not None or split_hard is not None:
        xs = np.linspace(-3.0, 4.0, 281)
        vals = split_grade_silver(xs, 0.0 if split_soft is None else split_soft,
                                  0.0 if split_hard is None else split_hard)
        curve = PchipInterpolator(xs, vals)
        lo, hi = -3.0, 4.0
    else:
        vals = paper_grade_values(grade)
        curve = PchipInterpolator(PAPER_GRID_X, vals)
        lo, hi = PAPER_GRID_LO, PAPER_GRID_HI
    sens = np.full((len(WL), 3), 1.0 / len(WL), dtype=float)
    dye = np.full((3, len(WL)), 1.0 / 3.0, dtype=float)
    base = np.zeros(len(WL), dtype=float)
    return material.Layer(sens, dye, base, (curve, curve, curve), lo, hi)


@lru_cache(maxsize=128)
def process(code: str, grade: float = DEFAULT_GRADE, tone: str | None = None,
            split_soft: float | None = None, split_hard: float | None = None) -> material.Process:
    """Build a standard material.Process representing 81-band B&W sheet film + fiber paper.

    The enlarger lamp is normalized so that at neutral Zone V negative density D_mid,
    log10(T_neg @ lamp) == paper_enlarger_offset(grade, tone) (or split-grade 0/0 neutral
    anchor), yielding exact Y = 0.1800 (L* = 49.50).
    """
    s_soft, s_hard = normalize_split_pair(split_soft, split_hard)
    film = film_layer(code)
    paper = paper_layer(grade, split_soft=s_soft, split_hard=s_hard)
    d_mid = float(film.develop(np.zeros((1, 3)))[0, 0])
    h_off = paper_split_enlarger_offset(tone) if (s_soft is not None or s_hard is not None) else paper_enlarger_offset(grade, tone)
    # With neutral silver film.dye = 1/3 per channel, transmit(d, dye, lamp) = 10^(-d_avg) * sum(lamp).
    # Choose uniform lamp summing to 10^(d_mid + h_off) so log10(transmit) = -(d_avg - d_mid) + h_off!
    lamp_scale = 10.0 ** (d_mid + h_off)
    lamp = np.full((len(WL), 3), lamp_scale / len(WL), dtype=float)
    filters_p = np.zeros((len(WL), 2), dtype=float)
    correction = np.zeros((3, 2), dtype=float)
    view = sp.observer(sp._cie()[2], sp.SRGB_TO_XYZ)
    return material.Process(film, paper, view, np.zeros(3), lamp, filters_p, 0.0, correction)


@lru_cache(maxsize=64)
def exposure_table(code: str, filter_code: str | None = None, light_prior: str | None = None) -> np.ndarray:
    """81-band exposure table for B&W sheet film + optional Wratten or color lens filter."""
    sens = emulsion_sensitivity(code)
    if light_prior is not None:
        from . import optical_lab
        mesh, spd = optical_lab.illuminant_mesh(light_prior)
    else:
        i, j, _, basis = sp.reconstruction(0)
        mesh = None
        spd = sp._cie()[1]

    if filter_code is None:
        t_flt = np.ones_like(WL)
    elif filter_code in _WRATTEN_T:
        t_flt = _WRATTEN_T[filter_code]
    else:
        t_flt = filters.transmission(filter_code)

    w = spd * t_flt * sens
    w = w / float(np.sum(w))
    tbl = np.zeros((sp.N + 2, sp.N + 2, 3), dtype=float)
    if mesh is not None:
        vals = np.einsum('ijk,k->ij', mesh, w)
        tbl[:, :, 0] = vals
        tbl[:, :, 1] = vals
        tbl[:, :, 2] = vals
    else:
        vals = basis @ w
        tbl[i, j, 0] = vals
        tbl[i, j, 1] = vals
        tbl[i, j, 2] = vals
    return tbl


def add_noise(region: np.ndarray, origin: tuple[int, int], shape: tuple[int, int],
              optic: optics.Optics, seed: int, amount: float, pitch: float,
              maximum: np.ndarray) -> None:
    """Area-sampled achromatic silver grain matching C++17 Material.hpp and Metal."""
    from scipy.ndimage import convolve1d
    from . import grain_v2

    weights = grain_v2.kernel(optic.grain_um, pitch)
    pad = len(weights) // 2
    y, x = origin
    height, width = shape
    amplitude = amount * optic.concentration_rms
    step = max(1, 262144 // max(1, width))
    for start in range(0, len(region), step):
        end = min(start + step, len(region))
        y0, y1 = max(0, y + start - pad), min(height, y + end + pad)
        noise = optics._random_field(seed, width, y0, y1 - y0, 0.0)
        for axis in (0, 1):
            convolve1d(noise, weights, axis=axis, mode='reflect', output=noise)
        noise = noise[y + start - y0:y + end - y0, x:x + region.shape[1]]
        shared = math.sqrt(optic.correlation) * noise[:, :, 3]
        indep_scale = math.sqrt(max(0.0, 1.0 - optic.correlation))
        for c in range(3):
            layer = region[start:end, :, c]
            combined = shared + indep_scale * noise[:, :, c]
            p = np.clip(layer / maximum[c], 0.0, 1.0)
            layer += amplitude * np.sqrt(4.0 * p * (1.0 - p)) * combined


def finish_bw(d_neg: np.ndarray, p: material.Process, print_ev: float,
              tone: str | None = None, burn_ev_map: np.ndarray | None = None,
              output_space: str | None = None) -> np.ndarray:
    """Finish developed B&W negative density through Multigrade fiber paper + 81-band baryta reflectance."""
    paper_x = material._transmit(d_neg, p.film.dye, p.lamp)
    log_h = np.log10(np.maximum(paper_x, 1e-15)) + _LOG2 * float(print_ev)
    if burn_ev_map is not None:
        log_h = log_h + _LOG2 * burn_ev_map[:, None]
    d_paper = p.paper.develop(log_h)
    d_silver = d_paper.mean(axis=1)
    rgb = baryta_reflectance_srgb(d_silver, tone)
    if output_space is None:
        return material._gamut(rgb)
    from . import display_output
    rgb_p3 = rgb @ display_output.P3_FROM_SRGB.T
    return display_output.gamut_p3(rgb_p3) if output_space == 'display_p3' else display_output.gamut_p3_edr(rgb_p3, 1.0)
