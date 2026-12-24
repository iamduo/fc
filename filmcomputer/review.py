"""Datasheet-proven Under Review emulsions built on frozen renderer primitives.

Kept completely separate from material.py, stocks.py, emulsions.py, papers.py,
and balance.py so all 13 released stocks, all 4 paper fingerprints, balance
fingerprints, and every earlier saved recipe keep bit-identical hashes.
"""
from __future__ import annotations

import ast
from dataclasses import replace
from functools import lru_cache
import hashlib
import os
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import gaussian_filter1d
from scipy.optimize import least_squares

from . import balance, emulsions, grain_v2, material, optics, papers, spectra as sp, stocks
from .types import Controls, UNDER_REVIEW, UNDER_REVIEW_SET

REVIEW_STOCKS = UNDER_REVIEW_SET

TUNGSTEN = frozenset((
    'vision3_200t', 'vision3_500t', 'eterna500', 'eterna_vivid500', 'exr_100t', 'eastman_5247',
))

DEFAULTS = {
    'gold200': 'endura',
    'portra160': 'endura',
    'portra800': 'endura',
    'ultramax400': 'endura',
    'superia400': 'crystal_archive',
    'fujic200': 'crystal_archive',
    'vision3_50d': 'kodak_2383',
    'vision3_200t': 'kodak_2383',
    'vision3_500t': 'kodak_2383',
    'natura1600': 'crystal_archive',
    'reala100': 'crystal_archive',
    'pro160s': 'crystal_archive',
    'pro160c': 'crystal_archive',
    'eterna500': 'kodak_2383',
    'eterna_vivid500': 'kodak_2383',
    'agfa_vista100': 'endura',
    'vericolor3': 'endura',
    'exr_100t': 'kodak_2383',
    'eastman_5247': 'kodak_2383',
}

_SPEK_PROFILES = {
    'gold200': ('kodak_gold_200', 'kodak_portra_endura'),
    'portra160': ('kodak_portra_160', 'kodak_portra_endura'),
    'portra800': ('kodak_portra_800', 'kodak_portra_endura'),
    'ultramax400': ('kodak_ultramax_400', 'kodak_portra_endura'),
    'superia400': ('fujifilm_xtra_400', 'fujifilm_crystal_archive_typeii'),
    'fujic200': ('fujifilm_c200', 'fujifilm_crystal_archive_typeii'),
    'vision3_50d': ('kodak_vision3_50d', 'kodak_2383'),
    'vision3_200t': ('kodak_vision3_200t', 'kodak_2383'),
    'vision3_500t': ('kodak_vision3_500t', 'kodak_2383'),
}

_JAN_SUBDIR = 'spectral_film_lut-9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut/data'
_JAN_SPECS = {
    'velvia50': ('fuji_velvia_50', f'{_JAN_SUBDIR}/reversal_film/fuji_velvia_50.py', None, True),
    'natura1600': ('fuji_natura_1600', f'{_JAN_SUBDIR}/negative_film/fuji_natura_1600.py', None, False),
    'reala100': ('fuji_superia_reala', f'{_JAN_SUBDIR}/negative_film/fuji_superia_reala.py', None, False),
    'pro160s': ('fuji_pro_160s', f'{_JAN_SUBDIR}/negative_film/fuji_pro_160s.py', None, False),
    'pro160c': ('fuji_pro_160c', f'{_JAN_SUBDIR}/negative_film/fuji_pro_160c.py', None, False),
    'eterna500': ('fuji_eterna_500', f'{_JAN_SUBDIR}/negative_film/fuji_eterna_500.py', None, False),
    'eterna_vivid500': ('fuji_eterna_500_vivid', f'{_JAN_SUBDIR}/negative_film/fuji_eterna_500_vivid.py', None, False),
    'agfa_vista100': ('agfa_vista_100', f'{_JAN_SUBDIR}/negative_film/agfa_vista_100.py', None, False),
    'vericolor3': ('kodak_vericolor_iii', f'{_JAN_SUBDIR}/negative_film/kodak_vericolor_iii.py', None, False),
    'exr_100t': ('kodak_exr_5248', f'{_JAN_SUBDIR}/negative_film/kodak_exr_5248.py', None, False),
    'eastman_5247': ('kodak_5247_II', f'{_JAN_SUBDIR}/negative_film/kodak_5247_II.py', 'KODAK_5247_II', False),
}

# Emulsion spread & adjacency fitted to published datasheet MTF curves;
# grain scaled to published RMS granularity / Kodak Print Grain Index.
_OPTICS = {
    'gold200': optics.Optics(
        (2.49, 2.6, 2.22), (7.28, 8.9, 8.16), (0.696, 0.337, 0.428),
        (0.189, 0.4, 0.179), (0.028, 0.007, 0.0022), 75.0, 20.7, 4.14, 0.0547, 0.72,
    ),
    'portra160': optics.Optics(
        (2.49, 2.6, 2.22), (7.28, 8.9, 8.16), (0.696, 0.337, 0.428),
        (0.189, 0.4, 0.179), (0.02, 0.005, 0.0015), 70.0, 20.7, 3.31, 0.0348, 0.72,
    ),
    'portra800': optics.Optics(
        (3.27, 0.8, 0.8), (8.92, 5.21, 4.38), (0.539, 0.738, 0.6),
        (0.122, 0.281, 0.105), (0.02, 0.005, 0.0015), 70.0, 47.3, 4.33, 0.0597, 0.72,
    ),
    'ultramax400': optics.Optics(
        (2.49, 2.6, 2.22), (7.28, 8.9, 8.16), (0.696, 0.337, 0.428),
        (0.189, 0.4, 0.179), (0.028, 0.007, 0.0022), 75.0, 20.7, 4.24, 0.0572, 0.72,
    ),
    'superia400': optics.Optics(
        (2.58, 2.58, 2.58), (8.74, 8.74, 8.74), (0.362, 0.362, 0.362),
        (0.241, 0.241, 0.241), (0.028, 0.007, 0.0022), 75.0, 70.0, 3.95, 0.0497, 0.72,
    ),
    'fujic200': optics.Optics(
        (2.53, 2.53, 2.53), (8.34, 8.34, 8.34), (0.372, 0.372, 0.372),
        (0.23, 0.23, 0.23), (0.028, 0.007, 0.0022), 75.0, 70.0, 3.95, 0.0497, 0.72,
    ),
    'vision3_50d': optics.Optics(
        (3.78, 3.51, 2.75), (8.66, 9.59, 10.84), (0.556, 0.425, 0.518),
        (0.343, 0.325, 0.171), (0.012, 0.003, 0.001), 60.0, 15.0, 3.08, 0.0279, 0.7,
    ),
    'vision3_200t': optics.Optics(
        (1.99, 1.58, 1.58), (6.45, 6.02, 6.02), (0.744, 0.611, 0.611),
        (0.171, 0.265, 0.265), (0.012, 0.003, 0.001), 60.0, 19.3, 3.78, 0.0421, 0.7,
    ),
    'vision3_500t': optics.Optics(
        (3.41, 2.84, 2.49), (11.03, 7.27, 7.23), (0.506, 0.352, 0.43),
        (0.345, 0.166, 0.245), (0.012, 0.003, 0.001), 60.0, 22.1, 4.2, 0.052, 0.68,
    ),
    'velvia50': optics.Optics(
        (1.9, 1.9, 1.9), (5.99, 5.99, 5.99), (0.715, 0.715, 0.715),
        (0.303, 0.303, 0.303), (0.01, 0.002, 0.001), 58.0, 43.2, 2.76, 0.0394, 0.64,
    ),
    'natura1600': optics.Optics(
        (2.65, 2.65, 2.65), (11.68, 11.68, 11.68), (0.345, 0.345, 0.345),
        (0.162, 0.162, 0.162), (0.028, 0.007, 0.0022), 75.0, 70.0, 5.23, 0.087, 0.72,
    ),
    'reala100': optics.Optics(
        (2.67, 2.67, 2.67), (6.96, 6.96, 6.96), (0.378, 0.378, 0.378),
        (0.217, 0.217, 0.217), (0.02, 0.005, 0.0015), 70.0, 70.0, 3.95, 0.0497, 0.72,
    ),
    'pro160s': optics.Optics(
        (2.8, 2.8, 2.8), (18.0, 18.0, 18.0), (0.157, 0.157, 0.157),
        (0.229, 0.229, 0.229), (0.02, 0.005, 0.0015), 70.0, 70.0, 3.42, 0.0373, 0.72,
    ),
    'pro160c': optics.Optics(
        (2.76, 2.76, 2.76), (18.0, 18.0, 18.0), (0.144, 0.144, 0.144),
        (0.21, 0.21, 0.21), (0.02, 0.005, 0.0015), 70.0, 70.0, 3.42, 0.0373, 0.72,
    ),
    'eterna500': optics.Optics(
        (3.81, 3.81, 3.81), (13.88, 13.88, 13.88), (0.493, 0.493, 0.493),
        (0.023, 0.023, 0.023), (0.012, 0.003, 0.001), 60.0, 70.0, 3.7, 0.0435, 0.7,
    ),
    'eterna_vivid500': optics.Optics(
        (3.64, 3.64, 3.64), (12.07, 12.07, 12.07), (0.501, 0.501, 0.501),
        (0.051, 0.051, 0.051), (0.012, 0.003, 0.001), 60.0, 53.7, 3.7, 0.0435, 0.7,
    ),
    'agfa_vista100': optics.Optics(
        (3.17, 3.17, 3.17), (10.55, 10.55, 10.55), (0.247, 0.247, 0.247),
        (0.139, 0.139, 0.139), (0.028, 0.007, 0.0022), 75.0, 70.0, 3.95, 0.0497, 0.72,
    ),
    'vericolor3': optics.Optics(
        (2.19, 2.19, 2.19), (7.03, 7.03, 7.03), (0.52, 0.52, 0.52),
        (0.197, 0.197, 0.197), (0.02, 0.005, 0.0015), 70.0, 70.0, 3.9, 0.0485, 0.72,
    ),
    'exr_100t': optics.Optics(
        (2.19, 1.99, 1.47), (5.73, 8.53, 3.5), (0.714, 0.421, 0.298),
        (0.051, 0.4, 0.274), (0.012, 0.003, 0.001), 60.0, 15.0, 3.65, 0.0392, 0.7,
    ),
    'eastman_5247': optics.Optics(
        (2.96, 2.96, 2.96), (7.75, 7.75, 7.75), (0.415, 0.415, 0.415),
        (0.106, 0.106, 0.106), (0.012, 0.003, 0.001), 60.0, 70.0, 4.42, 0.0622, 0.7,
    ),
}

# Datasheet-solved row-sum=1 3x3 ColorChecker N Ohta matrices (D55 or 3200 K -> D65 sRGB).
_M_SENS = {
    'gold200': np.array([
        [1.092618556367, 0.142077008853, -0.23469556522],
        [-0.03507791409, 1.173188082309, -0.138110168218],
        [-0.031457304743, -0.093970163686, 1.125427468429],
    ], dtype=float),
    'portra160': np.array([
        [1.332323089094, -0.220595473585, -0.11172761551],
        [-0.058269620432, 1.28036440791, -0.222094787478],
        [-0.046165397544, -0.075371048662, 1.121536446206],
    ], dtype=float),
    'portra800': np.array([
        [1.067362525854, 0.13503689116, -0.202399417015],
        [-0.049149149609, 1.128249697196, -0.079100547586],
        [-0.036821087768, -0.085018120097, 1.121839207865],
    ], dtype=float),
    'ultramax400': np.array([
        [1.066187551084, 0.136466837477, -0.202654388561],
        [-0.048827931727, 1.100103981868, -0.051276050141],
        [-0.036958437099, -0.077747331633, 1.114705768732],
    ], dtype=float),
    'superia400': np.array([
        [1.303330320797, -0.160934027317, -0.14239629348],
        [-0.062098269964, 1.070473766683, -0.008375496719],
        [-0.023674273707, -0.106548836354, 1.130223110061],
    ], dtype=float),
    'fujic200': np.array([
        [1.231149581328, -0.070901985395, -0.160247595933],
        [-0.07237280248, 1.105064392901, -0.03269159042],
        [-0.021002830412, -0.126121276497, 1.147124106909],
    ], dtype=float),
    'vision3_50d': np.array([
        [1.072646697701, 0.115176041841, -0.187822739542],
        [-0.046091177301, 1.068284400341, -0.02219322304],
        [-0.031965174266, -0.078008514636, 1.109973688902],
    ], dtype=float),
    'vision3_200t': np.array([
        [1.223988783629, -0.040766714017, -0.183222069613],
        [-0.053831965003, 1.064244419602, -0.010412454599],
        [-0.03592799592, -0.081729537923, 1.117657533843],
    ], dtype=float),
    'vision3_500t': np.array([
        [1.225878589808, -0.032178614362, -0.193699975446],
        [-0.057357436179, 1.083052252191, -0.025694816012],
        [-0.031479977987, -0.115297012575, 1.146776990562],
    ], dtype=float),
    'natura1600': np.array([
        [1.175728261345, -0.000550559969, -0.175177701376],
        [-0.110513091476, 1.117119858052, -0.006606766575],
        [-0.021858538333, -0.105195953551, 1.127054491884],
    ], dtype=float),
    'reala100': np.array([
        [1.244480045791, -0.119003427848, -0.125476617943],
        [0.019232871702, 1.108136314286, -0.127369185988],
        [-0.042457400842, -0.096446709825, 1.138904110667],
    ], dtype=float),
    'pro160s': np.array([
        [1.311987413209, -0.170129072327, -0.141858340882],
        [-0.064251967816, 1.044431883832, 0.019820083983],
        [-0.023024224737, -0.102536339238, 1.125560563975],
    ], dtype=float),
    'pro160c': np.array([
        [1.296430753174, -0.155659438062, -0.140771315113],
        [-0.05390715757, 1.039112049372, 0.014795108198],
        [-0.030511617794, -0.090149470979, 1.120661088773],
    ], dtype=float),
    'eterna500': np.array([
        [1.329607837325, -0.153760851244, -0.175846986081],
        [-0.075630346016, 1.054707358568, 0.020922987448],
        [-0.015120608449, -0.126802067509, 1.141922675958],
    ], dtype=float),
    'eterna_vivid500': np.array([
        [1.329607837325, -0.153760851244, -0.175846986081],
        [-0.075630346016, 1.054707358568, 0.020922987448],
        [-0.015120608449, -0.126802067509, 1.141922675958],
    ], dtype=float),
    'agfa_vista100': np.array([
        [1.247114061566, -0.093690518816, -0.153423542749],
        [-0.047039858277, 1.089625759348, -0.042585901071],
        [-0.039645710242, -0.07609033628, 1.115736046523],
    ], dtype=float),
    'vericolor3': np.array([
        [1.08076620656, 0.119234403702, -0.200000610263],
        [-0.086715952161, 1.054878295504, 0.031837656656],
        [-0.022741556681, -0.097561492212, 1.120303048892],
    ], dtype=float),
    'exr_100t': np.array([
        [1.291869485601, -0.109722961726, -0.182146523875],
        [-0.029209884142, 1.046044940761, -0.016835056619],
        [-0.007171972464, -0.142335359083, 1.149507331547],
    ], dtype=float),
    'eastman_5247': np.array([
        [1.195742094386, -0.008216982488, -0.187525111898],
        [-0.094263585766, 1.083803771294, 0.010459814472],
        [-0.041661795722, -0.048671004988, 1.09033280071],
    ], dtype=float),
}

def _data_root() -> Path:
    return Path(os.environ.get('FC_DATA', material._ROOT.parent / 'pocketlab/.pocketlab-local/Proof-Map/stock-data'))


def is_review(stock: str) -> bool:
    return stock in REVIEW_STOCKS


def is_tungsten(stock: str) -> bool:
    return stock in TUNGSTEN


def has_one_light_enlarger(stock: str) -> bool:
    return stock in TUNGSTEN


def uses_lab_timing(stock: str) -> bool:
    return stock in TUNGSTEN


def default_paper(stock: str) -> str | None:
    return DEFAULTS.get(stock)


def profile_paths(stock: str) -> dict[str, Path]:
    if stock in _SPEK_PROFILES:
        return {name: material._path(name) for name in _SPEK_PROFILES[stock]}
    if stock in _JAN_SPECS:
        key, rel, _, is_pos = _JAN_SPECS[stock]
        out = {key: _data_root() / rel}
        if not is_pos:
            pprof = papers.PROFILES[DEFAULTS[stock]]
            out[pprof] = material._path(pprof)
        return out
    raise ValueError(f'Unknown review stock {stock!r}')


def profile_names(stock: str) -> tuple[str, ...]:
    return tuple(profile_paths(stock).keys())


def optic(stock: str) -> optics.Optics:
    return _OPTICS[stock]


def reference_white(stock: str) -> np.ndarray:
    if stock in TUNGSTEN:
        return stocks._normalized_illuminant(stocks._TUNGSTEN_K)
    return sp._cie()[1]


def _safe_eval(node):
    """Evaluate literal constants and simple affine dict comprehensions without exec."""
    if isinstance(node, ast.Constant):
        return node.value
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, (ast.UAdd, ast.USub)):
        v = _safe_eval(node.operand)
        return +v if isinstance(node.op, ast.UAdd) else -v
    if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.Add, ast.Sub, ast.Mult, ast.Div)):
        a, b = _safe_eval(node.left), _safe_eval(node.right)
        if isinstance(node.op, ast.Add):
            return a + b
        if isinstance(node.op, ast.Sub):
            return a - b
        if isinstance(node.op, ast.Mult):
            return a * b
        return a / b
    if isinstance(node, ast.List):
        return [_safe_eval(e) for e in node.elts]
    if isinstance(node, ast.Tuple):
        return tuple(_safe_eval(e) for e in node.elts)
    if isinstance(node, ast.Dict):
        return {_safe_eval(k): _safe_eval(v) for k, v in zip(node.keys, node.values)}
    if isinstance(node, ast.DictComp) and len(node.generators) == 1:
        gen = node.generators[0]
        if (isinstance(gen.iter, ast.Call) and isinstance(gen.iter.func, ast.Attribute)
                and gen.iter.func.attr == 'items' and isinstance(gen.target, ast.Tuple)
                and len(gen.target.elts) == 2):
            base = _safe_eval(gen.iter.func.value)
            kx_name = gen.target.elts[0].id
            vy_name = gen.target.elts[1].id

            def _sub(expr, env):
                if isinstance(expr, ast.Name) and expr.id in env:
                    return env[expr.id]
                if isinstance(expr, ast.BinOp) and isinstance(expr.op, (ast.Add, ast.Sub, ast.Mult, ast.Div)):
                    a, b = _sub(expr.left, env), _sub(expr.right, env)
                    if isinstance(expr.op, ast.Add):
                        return a + b
                    if isinstance(expr.op, ast.Sub):
                        return a - b
                    if isinstance(expr.op, ast.Mult):
                        return a * b
                    return a / b
                return _safe_eval(expr)

            return {_sub(node.key, {kx_name: k, vy_name: v}): _sub(node.value, {kx_name: k, vy_name: v})
                    for k, v in base.items()}
    raise ValueError(f'Unsupported literal in datasheet: {ast.dump(node)[:80]}')


def _read_jan(path: Path, var_name: str | None = None) -> dict:
    tree = ast.parse(path.read_text(encoding='utf-8'))
    for node in tree.body:
        if isinstance(node, ast.Assign) and isinstance(node.value, ast.Call):
            if getattr(node.value.func, 'id', None) == 'FilmData':
                target = node.targets[0].id if isinstance(node.targets[0], ast.Name) else None
                if var_name is not None and target != var_name:
                    continue
                out = {}
                for kw in node.value.keywords:
                    try:
                        out[kw.arg] = _safe_eval(kw.value)
                    except Exception:
                        pass
                return out
    raise ValueError(f'Missing FilmData definition in {path}')


@lru_cache(maxsize=32)
def _jan_layer(stock: str) -> material.Layer:
    _, rel, var_name, is_pos = _JAN_SPECS[stock]
    data = _read_jan(_data_root() / rel, var_name)
    wl = sp.WAVELENGTH
    sens = emulsions._interp_log_sensitivity(data['log_sensitivity'])

    if is_pos:
        sa = emulsions._status_a_weights()
        dyes_raw = np.stack([emulsions._interp_dye_band(d) for d in data['spectral_density']])
        d_min_floor = np.min(dyes_raw, axis=0)
        if float(np.min([d.min() for d in dyes_raw])) > 0.05:
            dyes_net = np.maximum(dyes_raw - d_min_floor[None, :], 0.0)
            base = d_min_floor
        else:
            dyes_net = dyes_raw
            base = np.zeros_like(wl)
        dyes = dyes_net / np.maximum((dyes_net @ sa).diagonal()[:, None], 1e-8)

        curves_raw = data['sensiometric_curve']
        cmin = np.array([min(c.values()) for c in curves_raw], dtype=float)
        if np.max(base) < 1e-6 and np.max(cmin) > 1e-3:
            def bres(c):
                return -np.log10(np.maximum(10.0 ** (-(c @ dyes)) @ sa, 1e-12)) - cmin
            bc = least_squares(bres, np.maximum(cmin, 0.0), bounds=(0.0, 5.0), gtol=1e-12).x
            base = bc @ dyes
        origin = float(np.log10(12.5 / data['iso']))
        x_lo = max(min(c) for c in curves_raw)
        x_hi = min(max(c) for c in curves_raw)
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

    sm = papers.status_m_weights()
    if data.get('d_min_sd'):
        d_min_ks = np.array(sorted(data['d_min_sd']), dtype=float)
        base = np.interp(wl, d_min_ks, [data['d_min_sd'][k] for k in d_min_ks])
    else:
        base = np.zeros_like(wl)

    if data.get('spectral_density'):
        dyes_raw = np.stack([emulsions._interp_dye_band(d) for d in data['spectral_density']])
        dyes = dyes_raw / np.maximum((dyes_raw @ sm).diagonal()[:, None], 1e-8)
    else:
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

    curves_raw = data['sensiometric_curve']
    cmin = np.array([min(c.values()) for c in curves_raw], dtype=float)
    if np.max(base) < 1e-6 and np.max(cmin) > 1e-3:
        def bres(c):
            return -np.log10(np.maximum(10.0 ** (-(c @ dyes)) @ sm, 1e-12)) - cmin
        bc = least_squares(bres, np.maximum(cmin, 0.0), bounds=(0.0, 5.0), gtol=1e-12).x
        base = bc @ dyes
    base_sm = -np.log10(np.maximum((10.0 ** (-base)) @ sm, 1e-12))

    exp_base = data.get('exposure_base', 10)
    if exp_base != 10:
        conv = np.log10(float(exp_base))
        curves_rel = [{k * conv: v for k, v in c.items()} for c in curves_raw]
    else:
        origin = float(np.log10(12.5 / data['iso']))
        curves_rel = [{k - origin: v for k, v in c.items()} for c in curves_raw]

    x_lo = max(min(c) for c in curves_rel)
    x_hi = min(max(c) for c in curves_rel)
    x_knots = np.linspace(x_lo, x_hi, 31)
    target_d = np.column_stack([
        PchipInterpolator(sorted(c), [c[k] for k in sorted(c)])(x_knots) - d0
        for c, d0 in zip(curves_rel, cmin)
    ])
    conc = np.zeros_like(target_d)
    for i in range(len(x_knots)):
        tgt = np.maximum(target_d[i], 0.0)
        def res(c):
            d_tot = -np.log10(np.maximum(10.0 ** (-(base + c @ dyes)) @ sm, 1e-12))
            return (d_tot - base_sm) - tgt
        conc[i] = least_squares(res, np.maximum(tgt, 0.0), bounds=(0.0, 5.0), gtol=1e-12).x

    x_full = np.linspace(-3.0, 4.0, 256)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    for c in range(3):
        interp = PchipInterpolator(x_knots, conc[:, c])
        lo_m = x_full <= x_knots[0]
        mid_m = (x_full > x_knots[0]) & (x_full <= x_knots[-1])
        hi_m = x_full > x_knots[-1]
        d_full[lo_m, c] = 0.0
        d_full[mid_m, c] = np.maximum(interp(x_full[mid_m]), 0.0)
        slope = max((conc[-1, c] - conc[-2, c]) / (x_knots[-1] - x_knots[-2]), 1e-4)
        headroom = 0.35
        d_full[hi_m, c] = conc[-1, c] + headroom * (1.0 - np.exp(-slope * (x_full[hi_m] - x_knots[-1]) / headroom))
    return material._layer(sens, dyes, base, x_full, d_full, False)


def film_layer(stock: str) -> tuple[material.Layer, float]:
    if stock in _SPEK_PROFILES:
        return material._profile(_SPEK_PROFILES[stock][0]), 0.34
    if stock in _JAN_SPECS:
        is_pos = _JAN_SPECS[stock][3]
        return _jan_layer(stock), (0.28 if is_pos else 0.34)
    raise ValueError(f'Unknown review stock {stock!r}')


def _default_h_target(stock: str, film: material.Layer, strength: float) -> np.ndarray:
    if stock in TUNGSTEN:
        denom = (stocks._normalized_illuminant(stocks._TUNGSTEN_K)[:, None] * film.sensitivity).sum(axis=0)
        lab_x = (stocks._normalized_illuminant(stocks._LAB_BALANCE_K)[:, None] * film.sensitivity).sum(axis=0) / denom
        lab_h = np.log10(np.maximum(lab_x, 1e-12))
        return lab_h + strength * 0.7 * np.tanh((lab_h - lab_h.mean()) / 0.7)
    return np.zeros(3)


def _solve_enlarger_for(base: material.Process, h_target: np.ndarray, stock: str, paper_code: str | None) -> material.Process:
    film, paper = base.film, base.paper
    scanner = papers.is_scanner(paper_code) if paper_code is not None else False
    spec = scan_spec(stock, 'lab_scan_m') if scanner else None
    see = (lambda x: papers.scan_eval(x, spec)) if scanner else (
        lambda x: material._transmit(paper.develop(x[None, :]), paper.dye, base.view)[0]
    )
    grey = np.zeros(3) if scanner else material._solve(lambda x: see(x) - material._MID)
    source = stocks._planck(3200.)
    basis = np.stack([sp.gauss(656, 47), sp.gauss(547, 43), sp.gauss(445, 42)], axis=1)
    basis /= basis.sum(axis=1, keepdims=True)
    base_t = 10. ** (-film.base)
    light = (source * base_t)[:, None] * paper.sensitivity
    central = film.develop(np.asarray(h_target, dtype=float)[None, :])[0]
    central_t = 10. ** (-central @ film.dye)

    def expose(bias):
        return np.log10((central_t * 10. ** (basis @ bias)) @ light)

    adjust = least_squares(lambda bias: expose(bias) - grey, np.zeros(3), gtol=1e-12)
    if np.max(np.abs(adjust.fun)) > 1e-7:
        raise RuntimeError(f'Could not balance enlarger filtration for {stock}')
    lamp = light * 10. ** (basis @ adjust.x)[:, None]

    def view_at(x):
        return np.log2(np.maximum(see(expose(adjust.x + x)), 1e-12))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
    filters_p = basis @ np.linalg.solve(tangent, material._BIAS)
    return replace(base, lamp=lamp, filters=filters_p)


@lru_cache(maxsize=32)
def scan_spec(stock: str, code: str = 'lab_scan_m') -> papers.ScanSpec:
    if code != 'lab_scan_m' or stock not in _M_SENS:
        raise ValueError(f'Unsupported scanner {code!r} for review stock {stock!r}')
    film, strength = film_layer(stock)
    weights = papers.status_m_weights()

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
    h_grid = np.linspace(-0.8, 0.8, 161)
    d_grid = film.develop(np.repeat(h_grid[:, None], 3, axis=1))
    gamma_c = np.polyfit(h_grid, d_grid, 1)[0]
    unmix = j_inv / gamma_c[:, None]
    return papers.ScanSpec(unmix=unmix, matrix=_M_SENS[stock], strength=float(strength), k_hill=papers.K_ACES_HILL)


@lru_cache(maxsize=32)
def process(stock: str) -> material.Process:
    film, strength = film_layer(stock)
    if stock in DEFAULTS:
        paper = material._profile(papers.PROFILES[DEFAULTS[stock]])
        base = emulsions._solve_paper_process(film, paper, strength)
        if stock in TUNGSTEN:
            h_target = _default_h_target(stock, film, strength)
            return _solve_enlarger_for(base, h_target, stock, DEFAULTS[stock])
        return base
    # Reversal slide viewed directly under D50
    view = sp.viewing(film.base)

    def see(x):
        return material._transmit(film.develop(x[None, :]), film.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)

    def view_at(x):
        return np.log2(see(grey + x))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
    correction = np.linalg.solve(tangent, material._BIAS)
    return material.Process(film, None, view, grey, None, None, strength, correction)


@lru_cache(maxsize=64)
def paper_process(stock: str, code: str | None = None) -> material.Process:
    pcode = code if (code and stock in DEFAULTS and code != DEFAULTS[stock]) else None
    if not pcode:
        return process(stock)
    base = process(stock)
    h_target = _default_h_target(stock, base.film, base.strength)
    if papers.is_scanner(pcode):
        paper = papers._scanner_layer()
        view = np.zeros((len(sp.WAVELENGTH), 3), dtype=float)
        solved = _solve_enlarger_for(replace(base, paper=paper, view=view), h_target, stock, pcode)
        spec = scan_spec(stock, pcode)

        def scan_at(x):
            return np.log2(np.maximum(papers.scan_eval(x, spec), 1e-12))

        ptangent = np.column_stack([(scan_at(v) - scan_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
        correction = np.linalg.solve(ptangent, material._BIAS)
        return replace(solved, correction=correction)

    paper = material._profile(papers.profile_name(pcode))
    view = sp.viewing(paper.base)

    def see(x):
        return material._transmit(paper.develop(x[None, :]), paper.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)
    solved = _solve_enlarger_for(replace(base, paper=paper, view=view), h_target, stock, pcode)

    def paper_at(x):
        return np.log2(see(grey + x))

    ptangent = np.column_stack([(paper_at(v) - paper_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    correction = np.linalg.solve(ptangent, material._BIAS)
    return replace(solved, correction=correction)


def exposure_table(stock: str, sensitivity: np.ndarray, spectrum: int = 0, filter_81c: bool = False) -> np.ndarray:
    if filter_81c and stock in DEFAULTS:
        raise ValueError('Select slide film for the 81C warming filter')
    if stock in TUNGSTEN:
        i, j, _, s = sp.reconstruction(spectrum)
        weights = sp._cie()[1][:, None] * sensitivity
        denom = (reference_white(stock)[:, None] * sensitivity).sum(axis=0)
        out = np.zeros((sp.N + 2, sp.N + 2, 3))
        out[i, j] = s @ weights / denom
        return out
    return sp.exposure_table(sensitivity, spectrum, filter_81c)


@lru_cache(maxsize=96)
def table(stock: str, spectrum: int = 0, filter_81c: bool = False) -> np.ndarray:
    return exposure_table(stock, process(stock).film.sensitivity, spectrum, filter_81c)


def _scene_h(stock: str, scene_wb) -> np.ndarray:
    base = process(stock)
    tbl = table(stock, 0, False)
    wb = np.asarray(scene_wb, dtype=float)
    gray_scene = np.array([[0.18, 0.18, 0.18]], dtype=float) * wb[None, :]
    x = sp.expose(gray_scene, tbl)[0]
    h = np.log10(np.maximum(x / material._MID, 1e-12))
    return h + base.strength * 0.7 * np.tanh((h - h.mean()) / 0.7)


@lru_cache(maxsize=64)
def _balance_cached(stock: str, mode: str, wb, paper: str | None = None) -> material.Process:
    base = paper_process(stock, paper) if paper else process(stock)
    if mode == 'one_light':
        return _solve_enlarger_for(base, np.zeros(3), stock, paper)
    if mode == 'timed' and wb is not None:
        return _solve_enlarger_for(base, balance.LAB_TIMING * _scene_h(stock, wb), stock, paper)
    return base


def balance_process(stock: str, one_light: bool = False, scene_wb=None, paper: str | None = None) -> material.Process:
    pcode = paper if (paper and stock in DEFAULTS and paper != DEFAULTS[stock]) else None
    if one_light and stock in TUNGSTEN:
        return _balance_cached(stock, 'one_light', None, pcode)
    if not one_light and stock in TUNGSTEN and scene_wb is not None:
        return _balance_cached(stock, 'timed', balance.canonical_wb(scene_wb), pcode)
    return paper_process(stock, pcode) if pcode else process(stock)


@lru_cache(maxsize=None)
def fingerprint(stock: str, *, accelerated: bool = False) -> str:
    h = hashlib.sha256(stock.encode())
    deps = [Path(__file__), Path(material.__file__), Path(sp.__file__),
            Path(optics.__file__), Path(grain_v2.__file__), Path(emulsions.__file__)]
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


def finish(d: np.ndarray, p: material.Process, controls, bias: np.ndarray,
           stock: str, code: str | None) -> np.ndarray:
    if papers.is_scanner(code) and p.paper is not None:
        lamp = p.lamp * 10.0 ** (p.filters @ bias)[:, None]
        paper_x = material._transmit(d, p.film.dye, lamp)
        e = np.log10(np.maximum(paper_x, 1e-15)) + material._LOG2 * controls.print_ev
        return material._gamut(papers.scan_eval(e, scan_spec(stock, 'lab_scan_m')))
    return material._finish(d, p, controls, bias)


def forward(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False,
            one_light: bool = False, scene_wb=None, paper: str | None = None):
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    pcode = paper if (paper and stock in DEFAULTS and paper != DEFAULTS[stock]) else None
    p = balance_process(stock, one_light=one_light, scene_wb=scene_wb, paper=pcode)
    tbl = table(stock, spectrum, filter_81c)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.), tbl)
        return finish(material._density(exposed, p, controls, bias), p, controls, bias, stock, pcode)

    if len(a) <= material._TILE:
        return run(a).reshape(x.shape)
    out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
    for start in range(0, len(a), material._TILE):
        v = a[start:start + material._TILE]
        out[start:start + len(v)] = run(v)
    return out.reshape(x.shape)


@lru_cache(maxsize=4)
def _paper_view_lut(pcode: str, view_grid: int = 81):
    """Shared RA-4 / ECP display LUT for a print paper profile."""
    from . import fast
    paper = material._profile(papers.profile_name(pcode))
    view_w = sp.viewing(paper.base)
    pcurve, pmax = fast._curves(paper)
    view = np.empty((view_grid ** 3, 3), float)
    observer = view_w @ sp.SRGB_TO_XYZ.T
    for offset, slab in fast._transmission(paper, view_grid, pmax):
        view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return pcurve, fast._f(1. / pmax), fast._quad(view)


@lru_cache(maxsize=32)
def prepared(stock: str, view_grid: int = 81):
    from . import fast
    p = process(stock)
    fcurve, fmax = fast._curves(p.film)
    if p.paper:
        transmission = np.empty((fast._GRID_LIGHT ** 3, len(sp.WAVELENGTH)), float)
        for offset, slab in fast._transmission(p.film, fast._GRID_LIGHT, fmax):
            transmission[offset:offset + len(slab)] = slab
        pcurve, pinv, view_q = _paper_view_lut(DEFAULTS[stock], view_grid)
    else:
        transmission = None
        pcurve, pinv = fcurve, fast._f(1. / fmax)
        view = np.empty((view_grid ** 3, 3), float)
        observer = p.view @ sp.SRGB_TO_XYZ.T
        for offset, slab in fast._transmission(p.film, view_grid, fmax):
            view[offset:offset + len(slab)] = np.log2(slab @ observer)
        view_q = fast._quad(view)
    return (p, fast._quad(table(stock, 0)), fcurve, fast._f(1. / fmax), fmax, transmission,
            pcurve, pinv, view_q, fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=64)
def paper_prepared(stock: str, view_grid: int = 81, code: str | None = None):
    pcode = code if (code and stock in DEFAULTS and code != DEFAULTS[stock]) else None
    if not pcode:
        return prepared(stock, view_grid)
    from . import fast
    p = paper_process(stock, pcode)
    _, exposure, fcurve, finv, fmax, transmission, *_ = prepared(stock, view_grid)
    if papers.is_scanner(pcode):
        spec = scan_spec(stock, pcode)
        pcurve, pmax = fast._curves(p.paper)
        grid_1d = np.linspace(papers.SCAN_E_MIN, papers.SCAN_E_MAX, view_grid)
        pts = np.stack(np.meshgrid(grid_1d, grid_1d, grid_1d, indexing='ij'), axis=-1).reshape(-1, 3)
        view = np.empty((view_grid ** 3, 3), dtype=float)
        to_xyz = sp.SRGB_TO_XYZ.T
        for offset in range(0, len(pts), 16384):
            rgb = papers.scan_eval(pts[offset:offset + 16384], spec)
            view[offset:offset + len(rgb)] = np.log2(np.maximum(rgb @ to_xyz, 1e-12))
        return (p, exposure, fcurve, finv, fmax, transmission,
                pcurve, fast._f(1.0 / pmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))
    pcurve, pinv, view_q = _paper_view_lut(pcode, view_grid)
    return (p, exposure, fcurve, finv, fmax, transmission,
            pcurve, pinv, view_q, fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=64)
def _print_lut_cached(stock: str, warmth: float, tint: float, mode: str, wb, paper: str | None = None):
    from . import fast
    p = _balance_cached(stock, mode, wb, paper)
    _, _, _, _, _, transmission, *_ = prepared(stock, 81)
    bias = np.array([warmth, tint])
    lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
    return fast._quad(np.log10(np.maximum(transmission @ lamp, 1e-15)))


def print_lut(stock: str, warmth: float, tint: float, one_light: bool = False, scene_wb=None, paper: str | None = None):
    pcode = paper if (paper and stock in DEFAULTS and paper != DEFAULTS[stock]) else None
    if one_light and stock in TUNGSTEN:
        return _print_lut_cached(stock, float(warmth), float(tint), 'one_light', None, pcode)
    if not one_light and stock in TUNGSTEN and scene_wb is not None:
        return _print_lut_cached(stock, float(warmth), float(tint), 'timed', balance.canonical_wb(scene_wb), pcode)
    return _print_lut_cached(stock, float(warmth), float(tint), 'default', None, pcode)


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
    pitch = finish_cfg.gate_mm * 1000. / max(h, w)
    opt = optic(stock)
    if finish_cfg.diffusion or finish_cfg.halation:
        plane = np.empty((h, w), np.float32)
        temp = np.empty_like(plane)
        fast._scatter(field, plane, temp, pitch, opt, finish_cfg.halation, finish_cfg.diffusion, inhibit=False)
    bias = np.array([controls.warmth, controls.tint])
    correction = 0. if p.paper else p.correction @ bias
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev + correction)
    native.fc_develop(n, out, shift.ctypes.data, p.strength, curve.ctypes.data)
    if finish_cfg.diffusion:
        fast._scatter(field, plane, temp, pitch, opt, 0., finish_cfg.diffusion, inhibit=True)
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
    light = print_lut(stock, *bias) if p.paper else None
    native.fc_finish(n, out, inverse.ctypes.data, fast._GRID_LIGHT if p.paper else 0,
                     light.ctypes.data if p.paper else None, material._LOG2 * controls.print_ev,
                     paper.ctypes.data, paper_inv.ctypes.data, grid, view.ctypes.data, matrix.ctypes.data)
    return field
