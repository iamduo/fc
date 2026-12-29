"""Color negative fidelity upgrades built on frozen Film Computer primitives.

Kept strictly separate from material.py, fast.py, fast_kernel.cpp, optics.py,
grain_v2.py, grain_sampling.py, stocks.py, emulsions.py, review.py, papers.py
and balance.py so all prior stock revisions and saved .film.json recipes retain
100% bit-identical hashes and replay.

Provides:
  1. Neutral-preserving density-coupled 3x3 asymmetric interlayer DIR for all
     25 color negative stocks (fitted strictly on 310 synthetic analytic Gaussian
     reflectances under each stock's reference illuminant, zero ColorChecker or
     photograph training; neutral gray invariant to machine precision).
  2. Two-population density-varying grain (~15 um coarse shadow clusters ->
     ~6.0 um fine slow highlight grain scaled to each stock's grain_um, delayed
     blue/yellow recruitment, gentle 0.10 shadow skew, analytically matched to
     exact 0 EV 48 um circular aperture RMS granularity via 32-pt Gauss-Legendre).
  3. Compiled C++17 acceleration (negative_fidelity_kernel.cpp) matching the
     double-precision Python reference and shared verbatim with native/iPad/Core.
"""
from __future__ import annotations

import ctypes as C
from dataclasses import dataclass, replace
from functools import lru_cache
import hashlib
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import numpy as np
from scipy.ndimage import convolve1d

from . import (
    balance,
    bayer_chroma_clean as _bayer_chroma_clean,
    catalog,
    grain_v2,
    halation,
    material,
    optics,
    papers,
    partial_highlight as _partial_highlight,
    review,
    spectra as sp,
    stocks,
)
from .types import Controls, NEGATIVES

HERE = Path(__file__).resolve().parent
KERNEL_SOURCE = HERE / "negative_fidelity_kernel.cpp"
SUPPORTED_STOCKS = frozenset(NEGATIVES.values())

# Two-population ratios anchored to Portra 400 (grain_um = 3.8 um -> d_nom = 11.82 um):
#   d_fine = 6.0 um   -> sigma_fine   = 1.929349 um (ratio 0.5077234)
#   d_coarse = 15.0 um -> sigma_coarse = 4.823373 um (ratio 1.2693087)
SS_FACTOR = (2.0 / (9.0 * math.pi)) ** (1.0 / 6.0) / 2.0
SIGMA_FINE_RATIO = (6.0 * SS_FACTOR) / 3.8
SIGMA_COARSE_RATIO = (15.0 * SS_FACTOR) / 3.8
RHO_COARSE_DELTA = 0.10
RHO_COARSE_MAX = 0.92
SHADOW_SKEW_MAX = 0.10
COARSE_SEED_OFFSET = 1000003
APERTURE_RADIUS_UM = 24.0  # 48 um diameter circular microdensitometer aperture

# 3x3 asymmetric interlayer DIR matrices K (row = inhibited layer, col = inhibiting layer).
# Fitted strictly on 310 synthetic analytic Gaussian peak/dip reflectances following
# research/tungsten/design.py with Kodak <= 1.60 separation-gamma guard and zero chart/photo training.
DIR_K: dict[str, np.ndarray] = {
    "negative": np.array([
        [0.0, 0.0, 0.080943],
        [0.200620, 0.0, 0.723845],
        [0.051238, 0.0, 0.0],
    ], dtype=float),
    "cinestill800t": np.array([
        [0.0, 0.0, 0.121935],
        [0.330667, 0.0, 0.433160],
        [0.0, 0.0, 0.0],
    ], dtype=float),
    "pro400h": np.array([
        [0.0, 0.0, 0.034388],
        [0.057840, 0.0, 0.287449],
        [0.0, 0.028016, 0.0],
    ], dtype=float),
    "ektar100": np.array([
        [0.0, 0.0, 0.035804],
        [0.258909, 0.0, 0.674655],
        [0.035483, 0.0, 0.0],
    ], dtype=float),
    "vision3_250d": np.array([
        [0.0, 0.0, 0.178677],
        [0.420213, 0.0, 0.464709],
        [0.064531, 0.199079, 0.0],
    ], dtype=float),
    "aerocolor125": np.array([
        [0.0, 0.0, 0.0],
        [0.133872, 0.0, 0.716814],
        [0.0, 0.102025, 0.0],
    ], dtype=float),
    "gold200": np.array([
        [0.0, 0.0, 0.125582],
        [0.278390, 0.0, 0.644468],
        [0.0, 0.217055, 0.0],
    ], dtype=float),
    "portra160": np.array([
        [0.0, 0.0, 0.033295],
        [0.286518, 0.0, 0.856477],
        [0.004323, 0.0, 0.0],
    ], dtype=float),
    "portra800": np.array([
        [0.0, 0.0, 0.105042],
        [0.326002, 0.0, 0.559876],
        [0.043444, 0.232718, 0.0],
    ], dtype=float),
    "ultramax400": np.array([
        [0.0, 0.0, 0.113540],
        [0.314857, 0.0, 0.495020],
        [0.021899, 0.223715, 0.0],
    ], dtype=float),
    "superia400": np.array([
        [0.0, 0.0, 0.0],
        [0.048554, 0.0, 0.135895],
        [0.0, 0.0, 0.0],
    ], dtype=float),
    "fujic200": np.array([
        [0.0, 0.0, 0.0],
        [0.129030, 0.0, 0.196495],
        [0.0, 0.0, 0.0],
    ], dtype=float),
    "vision3_50d": np.array([
        [0.0, 0.0, 0.183245],
        [0.399065, 0.0, 0.395533],
        [0.041925, 0.215291, 0.0],
    ], dtype=float),
    "vision3_200t": np.array([
        [0.0, 0.0, 0.235648],
        [0.468928, 0.0, 0.361841],
        [0.015547, 0.196861, 0.0],
    ], dtype=float),
    "vision3_500t": np.array([
        [0.0, 0.0, 0.270393],
        [0.538313, 0.0, 0.485354],
        [0.0, 0.260039, 0.0],
    ], dtype=float),
    "natura1600": np.array([
        [0.0, 0.0, 0.0],
        [0.187699, 0.0, 0.184516],
        [0.0, 0.131020, 0.0],
    ], dtype=float),
    "reala100": np.array([
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.641618],
        [0.0, 0.050032, 0.0],
    ], dtype=float),
    "pro160s": np.array([
        [0.0, 0.0, 0.0],
        [0.210284, 0.0, 0.339218],
        [0.0, 0.614395, 0.0],
    ], dtype=float),
    "pro160c": np.array([
        [0.0, 0.0, 0.0],
        [0.079907, 0.0, 0.282197],
        [0.0, 0.295936, 0.0],
    ], dtype=float),
    "eterna500": np.array([
        [0.0, 0.0, 0.102634],
        [0.461922, 0.0, 0.288345],
        [0.0, 0.153810, 0.0],
    ], dtype=float),
    "eterna_vivid500": np.array([
        [0.0, 0.0, 0.081604],
        [0.375915, 0.0, 0.237563],
        [0.0, 0.0, 0.0],
    ], dtype=float),
    "agfa_vista100": np.array([
        [0.0, 0.0, 0.0],
        [0.186807, 0.0, 0.481160],
        [0.0, 0.0, 0.0],
    ], dtype=float),
    "vericolor3": np.array([
        [0.0, 0.0, 0.0],
        [0.421813, 0.0, 0.325131],
        [0.0, 0.0, 0.0],
    ], dtype=float),
    "exr_100t": np.array([
        [0.0, 0.265501, 0.365675],
        [0.556323, 0.0, 0.694681],
        [0.0, 0.338473, 0.0],
    ], dtype=float),
    "eastman_5247": np.array([
        [0.0, 0.0, 0.195750],
        [0.337238, 0.0, 0.738485],
        [0.121645, 0.051912, 0.0],
    ], dtype=float),
}


def supports_stock(stock: str) -> bool:
    return stock in SUPPORTED_STOCKS


def dir_matrix(stock: str, *, scale: float = 1.0) -> np.ndarray:
    """Return the 3x3 asymmetric DIR matrix K for a color negative stock."""
    if stock not in DIR_K:
        raise ValueError(f"Asymmetric DIR is only defined for color negatives, got {stock!r}")
    return DIR_K[stock] * max(0.0, float(scale))


def dir_scale_for_process(stock: str, p: material.Process) -> float:
    base_strength = catalog.process(stock).strength
    if base_strength <= 1e-6:
        return 1.0
    return max(0.0, float(p.strength) / float(base_strength))


@lru_cache(maxsize=1)
def _gl32():
    return np.polynomial.legendre.leggauss(32)


def v48_analytic(sigma_um: float) -> float:
    """Exact 48 um circular aperture variance of a unit-point-variance Gaussian field
    with autocovariance exp(-r^2 / (4 * sigma_um^2)), computed via 32-pt Gauss-Legendre.
    """
    gl_x, gl_w = _gl32()
    R = APERTURE_RADIUS_UM
    area = math.pi * R * R
    r = 0.5 * (gl_x + 1.0) * (2.0 * R)
    w = 0.5 * gl_w * (2.0 * R)
    z = r / (2.0 * R)
    overlap = 2.0 * R * R * (np.arccos(np.minimum(1.0, z)) - z * np.sqrt(np.maximum(0.0, 1.0 - z * z)))
    val = 2.0 * math.pi * r * np.exp(-0.25 * (r / sigma_um) ** 2) * overlap / (area * area)
    return float(np.dot(w, val))


@dataclass(frozen=True)
class TwoPopParams:
    p_lo: np.ndarray        # (3,) float64 density fraction at -3.0 EV
    p_mid: np.ndarray       # (3,) float64 density fraction at  0.0 EV
    p_hi: np.ndarray        # (3,) float64 density fraction at +2.5 EV
    cal_gain: np.ndarray    # (3,) float64 exact 0 EV 48 um circular aperture RMS match
    sigma_fine: float       # um
    sigma_coarse: float     # um
    rho_fine: float
    rho_coarse: float
    skew_max: float = SHADOW_SKEW_MAX


def compute_two_pop_params(film: material.Layer, offsets: np.ndarray, optic: optics.Optics) -> TwoPopParams:
    """Compute density transition anchors and exact analytic 48 um RMS calibration gains."""
    fmax = film.develop(np.full((1, 3), film.hi))[0]
    inv_max = 1.0 / np.maximum(fmax, 1e-12)
    p_lo = np.clip(film.develop((offsets + (-3.0 * material._LOG2))[None, :])[0] * inv_max, 0.0, 1.0)
    p_mid = np.clip(film.develop(offsets[None, :])[0] * inv_max, 0.0, 1.0)
    p_hi = np.clip(film.develop((offsets + (2.5 * material._LOG2))[None, :])[0] * inv_max, 0.0, 1.0)

    sigma_fine = float(optic.grain_um * SIGMA_FINE_RATIO)
    sigma_coarse = float(optic.grain_um * SIGMA_COARSE_RATIO)
    rho_fine = float(optic.correlation)
    rho_coarse = float(min(RHO_COARSE_MAX, optic.correlation + RHO_COARSE_DELTA))

    v_base = v48_analytic(float(optic.grain_um))
    v_fine = v48_analytic(sigma_fine)
    v_coarse = v48_analytic(sigma_coarse)

    u_mid = np.clip((p_mid - p_lo) / np.maximum(p_hi - p_lo, 1e-6), 0.0, 1.0)
    f_mid = u_mid * u_mid * (3.0 - 2.0 * u_mid)
    f_mid[2] = f_mid[2] * f_mid[2]  # Delayed blue/yellow recruitment
    v_mix = f_mid * v_fine + (1.0 - f_mid) * v_coarse
    cal_gain = np.sqrt(v_base / np.maximum(v_mix, 1e-12))

    return TwoPopParams(
        p_lo=p_lo, p_mid=p_mid, p_hi=p_hi, cal_gain=cal_gain,
        sigma_fine=sigma_fine, sigma_coarse=sigma_coarse,
        rho_fine=rho_fine, rho_coarse=rho_coarse, skew_max=SHADOW_SKEW_MAX,
    )


@lru_cache(maxsize=48)
def two_pop_params(stock: str) -> TwoPopParams:
    p = catalog.process(stock)
    return compute_two_pop_params(p.film, p.offsets, catalog.optic(stock))


# ---------------------------------------------------------------------------
# Fingerprints & Model Hashes
# ---------------------------------------------------------------------------

@lru_cache(maxsize=1)
def _module_digest() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


@lru_cache(maxsize=1)
def _kernel_digest() -> str:
    return hashlib.sha256(KERNEL_SOURCE.read_bytes()).hexdigest()


def fingerprint(*, accelerated: bool = False) -> str:
    if not accelerated:
        return _module_digest()
    return hashlib.sha256((_module_digest() + _kernel_digest()).encode()).hexdigest()


def model(base: str, *, asymmetric_dir: bool = False, two_pop_grain: bool = False,
          highlight_recovery: bool = False, bayer_chroma_clean: bool = False,
          accelerated: bool = False) -> str:
    """Layer enabled fidelity upgrades deterministically onto a base stock hash."""
    out = base
    if asymmetric_dir:
        out = hashlib.sha256((out + fingerprint(accelerated=accelerated) + "asym-dir-v1").encode()).hexdigest()
    if two_pop_grain:
        out = hashlib.sha256((out + fingerprint(accelerated=accelerated) + "two-pop-grain-v1").encode()).hexdigest()
    if highlight_recovery:
        out = _partial_highlight.model(out, True)
    if bayer_chroma_clean:
        out = _bayer_chroma_clean.model(out, True)
    return out


# ---------------------------------------------------------------------------
# Asymmetric 3x3 DIR Reference Development, Enlarger Balance & Lab Scan M
# ---------------------------------------------------------------------------

def asym_h_eff(h: np.ndarray, film: material.Layer, offsets: np.ndarray, K: np.ndarray) -> np.ndarray:
    """Compute neutral-preserving density-coupled effective log-exposure H_eff(h)."""
    h_arr = np.asarray(h, dtype=float)
    single = h_arr.ndim == 1
    hv = h_arr[None, :] if single else h_arr
    h_in = np.clip(hv + offsets[None, :], film.lo, film.hi)
    h_grid = np.clip(hv[:, :, None] + offsets[None, None, :], film.lo, film.hi)
    same = film.develop(h_grid.reshape(-1, 3)).reshape(len(hv), 3, 3)
    actual = film.develop(h_in)[:, None, :]
    h_eff = hv + offsets[None, :] + ((same - actual) * K[None, :, :]).sum(axis=-1)
    return h_eff[0] if single else h_eff


def density_asym(x: np.ndarray, p: material.Process, controls: Controls, K: np.ndarray) -> np.ndarray:
    """Reference negative film development using density-coupled 3x3 asymmetric DIR."""
    h = np.log10(np.maximum(x / material._MID, 1e-12)) + material._LOG2 * controls.film_ev
    return p.film.develop(asym_h_eff(h, p.film, p.offsets, K))


def _default_h_target_asym(stock: str, film: material.Layer, K: np.ndarray) -> np.ndarray:
    if catalog.has_one_light_enlarger(stock):
        denom = (stocks._normalized_illuminant(stocks._TUNGSTEN_K)[:, None] * film.sensitivity).sum(axis=0)
        lab_x = (stocks._normalized_illuminant(stocks._LAB_BALANCE_K)[:, None] * film.sensitivity).sum(axis=0) / denom
        lab_h = np.log10(np.maximum(lab_x, 1e-12))
        return asym_h_eff(lab_h, film, np.zeros(3), K)
    return np.zeros(3)


def _scene_h_asym(stock: str, scene_wb) -> np.ndarray:
    base = catalog.process(stock)
    tbl = catalog.table(stock, 0, False)
    wb = np.asarray(scene_wb, dtype=float)
    gray_scene = np.array([[0.18, 0.18, 0.18]], dtype=float) * wb[None, :]
    x = sp.expose(gray_scene, tbl)[0]
    h = np.log10(np.maximum(x / material._MID, 1e-12))
    return asym_h_eff(h, base.film, base.offsets, dir_matrix(stock))


@lru_cache(maxsize=48)
def scan_spec_asym(stock: str, code: str = "lab_scan_m") -> papers.ScanSpec:
    """Lab Scan M densitometric unmixing paired with asymmetric 3x3 DIR (M_mid^-1 @ unmix)."""
    base_spec = catalog.scan_spec(stock, code)
    film, _ = catalog.film_layer(stock)
    K = dir_matrix(stock)
    # Recompute Jacobian around asymmetric-DIR default balance target for tungsten stocks
    if catalog.has_one_light_enlarger(stock):
        weights = papers.status_m_weights()
        def scan_d(d):
            t = 10.0 ** (-(film.base[None, :] + d @ film.dye))
            return -np.log10(np.maximum(t @ weights, 1e-12))
        h0 = _default_h_target_asym(stock, film, K)
        d0 = film.develop(h0[None, :])[0]
        eps = 1e-4
        jac = np.column_stack([
            (scan_d((d0 + np.eye(3)[c] * eps)[None, :])[0] -
             scan_d((d0 - np.eye(3)[c] * eps)[None, :])[0]) / (2.0 * eps)
            for c in range(3)
        ])
        h_grid = np.linspace(-0.8, 0.8, 161)
        d_grid = film.develop(np.repeat(h_grid[:, None], 3, axis=1))
        gamma_c = np.polyfit(h_grid, d_grid, 1)[0]
        unmix_raw = np.linalg.inv(jac) / gamma_c[:, None]
    else:
        h_grid = np.linspace(-0.8, 0.8, 161)
        d_grid = film.develop(np.repeat(h_grid[:, None], 3, axis=1))
        gamma_c = np.polyfit(h_grid, d_grid, 1)[0]
        unmix_raw = base_spec.unmix
    m_mid = np.diag(1.0 + (K * gamma_c[None, :]).sum(axis=1)) - K * gamma_c[None, :]
    unmix_asym = np.linalg.inv(m_mid) @ unmix_raw
    return papers.ScanSpec(unmix=unmix_asym, matrix=base_spec.matrix, strength=0.0, k_hill=base_spec.k_hill)


def _solve_enlarger_asym(base: material.Process, h_target: np.ndarray, stock: str, paper_code: str | None) -> material.Process:
    from scipy.optimize import least_squares
    film, paper = base.film, base.paper
    scanner = catalog.uses_scanner(stock, paper_code)
    spec = scan_spec_asym(stock, "lab_scan_m") if scanner else None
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
        raise RuntimeError(f"Could not balance enlarger filtration for {stock}")
    lamp = light * 10. ** (basis @ adjust.x)[:, None]

    def view_at(x):
        return np.log2(np.maximum(see(expose(adjust.x + x)), 1e-12))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    filters_p = basis @ np.linalg.solve(tangent, material._BIAS)
    return replace(base, lamp=lamp, filters=filters_p)


@lru_cache(maxsize=128)
def _process_asym_cached(stock: str, one_light: bool, wb, pcode: str | None) -> material.Process:
    base = catalog.balance_process(stock, one_light=one_light, scene_wb=wb, paper=pcode)
    if not catalog.has_one_light_enlarger(stock):
        return base
    if one_light:
        # At strict 3200 K, neutral h = (0, 0, 0), so asymmetric DIR leaves h = 0 unchanged.
        return base
    if wb is not None:
        h_target = balance.LAB_TIMING * _scene_h_asym(stock, wb)
    else:
        h_target = _default_h_target_asym(stock, base.film, dir_matrix(stock))
    return _solve_enlarger_asym(base, h_target, stock, pcode)


def process_asym(stock: str, one_light: bool = False, scene_wb=None, paper: str | None = None) -> material.Process:
    pcode = catalog.override_paper(stock, paper)
    cwb = balance.canonical_wb(scene_wb) if (not one_light and catalog.uses_lab_timing(stock) and scene_wb is not None) else None
    return _process_asym_cached(stock, bool(one_light), cwb, pcode)


def finish_asym(d: np.ndarray, p: material.Process, controls: Controls, bias: np.ndarray,
                stock: str, paper_code: str | None) -> np.ndarray:
    if catalog.uses_scanner(stock, paper_code):
        spec = scan_spec_asym(stock, "lab_scan_m")
        lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
        paper_x = material._transmit(d, p.film.dye, lamp)
        e = np.log10(np.maximum(paper_x, 1e-15)) + material._LOG2 * controls.print_ev
        return material._gamut(papers.scan_eval(e, spec))
    return catalog.paper_finish(d, p, controls, bias, stock, paper_code)


def forward_asym(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False,
                 one_light: bool = False, scene_wb=None, paper: str | None = None,
                 dir_scale: float = 1.0):
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    p = process_asym(stock, one_light=one_light, scene_wb=scene_wb, paper=paper)
    tbl = catalog.table(stock, spectrum, filter_81c)
    K = dir_matrix(stock, scale=dir_scale)
    pcode = catalog.override_paper(stock, paper)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.0), tbl)
        return finish_asym(density_asym(exposed, p, controls, K), p, controls, bias, stock, pcode)

    if len(a) <= material._TILE:
        return run(a).reshape(x.shape)
    out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
    for start in range(0, len(a), material._TILE):
        v = a[start:start + material._TILE]
        out[start:start + len(v)] = run(v)
    return out.reshape(x.shape)


@lru_cache(maxsize=64)
def prepared_asym(stock: str, view_grid: int = 81, paper_code: str | None = None):
    """Prepared LUT tables for asymmetric DIR (matches Lab Scan M unmix & tungsten enlarger)."""
    from . import fast
    pcode = catalog.override_paper(stock, paper_code)
    base = catalog.paper_prepared(stock, view_grid, pcode) if pcode else catalog.prepared(stock, view_grid)
    p0, exp_tbl, fcurve, finv, fmax, trans, pcurve, pinv, view, matrix = base
    p = process_asym(stock, paper=pcode)
    if catalog.uses_scanner(stock, pcode):
        spec = scan_spec_asym(stock, "lab_scan_m")
        grid_1d = np.linspace(papers.SCAN_E_MIN, papers.SCAN_E_MAX, view_grid)
        pts = np.stack(np.meshgrid(grid_1d, grid_1d, grid_1d, indexing="ij"), axis=-1).reshape(-1, 3)
        view_arr = np.empty((view_grid ** 3, 3), dtype=float)
        to_xyz = sp.SRGB_TO_XYZ.T
        for offset in range(0, len(pts), 16384):
            rgb = papers.scan_eval(pts[offset:offset + 16384], spec)
            view_arr[offset:offset + len(rgb)] = np.log2(np.maximum(rgb @ to_xyz, 1e-12))
        view = fast._quad(view_arr)
    return (p, exp_tbl, fcurve, finv, fmax, trans, pcurve, pinv, view, matrix)


@lru_cache(maxsize=128)
def print_lut_asym(stock: str, warmth: float, tint: float, one_light: bool = False,
                   scene_wb=None, paper: str | None = None):
    from . import fast
    pcode = catalog.override_paper(stock, paper)
    cwb = balance.canonical_wb(scene_wb) if (not one_light and catalog.uses_lab_timing(stock) and scene_wb is not None) else None
    p = process_asym(stock, one_light=one_light, scene_wb=cwb, paper=pcode)
    _, _, _, _, _, transmission, *_ = catalog.prepared(stock, 81)
    bias = np.array([warmth, tint])
    lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
    return fast._quad(np.log10(np.maximum(transmission @ lamp, 1e-15)))


# ---------------------------------------------------------------------------
# Reference Two-Population Density-Varying Grain (Exact Full-Frame Coordinates)
# ---------------------------------------------------------------------------

def add_noise_two_pop(region: np.ndarray, origin: tuple[int, int], shape: tuple[int, int],
                      stock: str, seed: int, amount: float, pitch: float, maximum: np.ndarray,
                      params: TwoPopParams | None = None) -> None:
    """Apply two-population density-varying grain in full-frame Philox coordinates."""
    if amount <= 0.0:
        return
    opt = catalog.optic(stock)
    tp = params if params is not None else two_pop_params(stock)
    w_fine = grain_v2.kernel(tp.sigma_fine, pitch)
    w_coarse = grain_v2.kernel(tp.sigma_coarse, pitch)
    pad = max(len(w_fine) // 2, len(w_coarse) // 2)

    y, x = origin
    height, width = shape
    seed_f = int(seed) & 0xFFFFFFFF
    seed_c = (int(seed) + COARSE_SEED_OFFSET) & 0xFFFFFFFF
    sh_f, in_f = math.sqrt(tp.rho_fine), math.sqrt(1.0 - tp.rho_fine)
    sh_c, in_c = math.sqrt(tp.rho_coarse), math.sqrt(1.0 - tp.rho_coarse)
    pix_rms_c = float(optics._integrated_rms(tp.sigma_coarse, pitch))
    inv_pix_c = 1.0 / max(pix_rms_c, 1e-6)
    base_amp = float(amount * opt.concentration_rms)

    step = max(1, 262144 // max(1, width))
    for start in range(0, len(region), step):
        end = min(start + step, len(region))
        y0, y1 = max(0, y + start - pad), min(height, y + end + pad)

        nf = optics._random_field(seed_f, width, y0, y1 - y0, 0.0)
        for axis in (0, 1):
            convolve1d(nf, w_fine, axis=axis, mode="reflect", output=nf)
        nf = nf[y + start - y0 : y + end - y0, x : x + region.shape[1]]

        nc = optics._random_field(seed_c, width, y0, y1 - y0, 0.0)
        for axis in (0, 1):
            convolve1d(nc, w_coarse, axis=axis, mode="reflect", output=nc)
        nc = nc[y + start - y0 : y + end - y0, x : x + region.shape[1]]

        shared_f = sh_f * nf[:, :, 3]
        shared_c = sh_c * nc[:, :, 3]

        for c in range(3):
            layer = region[start:end, :, c]
            pf = np.clip(layer / maximum[c], 0.0, 1.0)
            env = np.sqrt(4.0 * pf * (1.0 - pf))
            span = max(float(tp.p_hi[c] - tp.p_lo[c]), 1e-6)
            u = np.clip((pf - float(tp.p_lo[c])) / span, 0.0, 1.0)
            f_fine = u * u * (3.0 - 2.0 * u)
            if c == 2:
                f_fine = f_fine * f_fine
            zf = shared_f + in_f * nf[:, :, c]
            zc = shared_c + in_c * nc[:, :, c]
            zc_unit = zc * inv_pix_c
            skew = tp.skew_max * (1.0 - f_fine)
            zc_skew = (zc_unit + skew * (zc_unit * zc_unit - 1.0)) / np.sqrt(1.0 + 2.0 * skew * skew)
            zc_final = zc_skew * pix_rms_c
            mixed = np.sqrt(f_fine) * zf + np.sqrt(1.0 - f_fine) * zc_final
            layer += (base_amp * float(tp.cal_gain[c])) * env * mixed


# ---------------------------------------------------------------------------
# Compiled C++17 Acceleration (ctypes wrapper around negative_fidelity_kernel.cpp)
# ---------------------------------------------------------------------------

@lru_cache(maxsize=1)
def _library():
    digest = _kernel_digest()[:20]
    folder = HERE.parent / ".work" / "kernels"
    folder.mkdir(exist_ok=True, parents=True)
    target = folder / (f"neg-fidelity-{digest}" + (".dylib" if sys.platform == "darwin" else ".so"))
    if not target.exists():
        with tempfile.TemporaryDirectory(dir=folder) as tmp:
            built = Path(tmp) / target.name
            subprocess.run(
                [
                    "clang++", "-O3", "-std=c++17", "-fPIC", "-fno-math-errno",
                    "-dynamiclib" if sys.platform == "darwin" else "-shared",
                    str(KERNEL_SOURCE), "-o", str(built),
                ],
                check=True,
                capture_output=True,
                timeout=40,
            )
            os.replace(built, target)
    lib = C.CDLL(str(target))
    vp, ip, fp = C.c_void_p, C.c_int, C.c_float
    lib.fc_develop_asym.argtypes = [ip, vp, vp, vp, vp]
    lib.fc_develop_asym.restype = None
    lib.fc_grain_twopop.argtypes = [
        vp, ip, ip, ip, ip, ip,
        vp, vp,
        ip, vp, ip, vp,
        fp, vp, vp, vp,
        fp, fp, fp, fp, vp,
    ]
    lib.fc_grain_twopop.restype = None
    return lib


def apply_develop_asym_cpu(field: np.ndarray, shift: np.ndarray, K: np.ndarray, film_curve: np.ndarray) -> None:
    from . import fast
    n = int(field.shape[0] * field.shape[1])
    k9 = fast._f(np.asarray(K, dtype=np.float32).reshape(9))
    _library().fc_develop_asym(n, field.ctypes.data, fast._f(shift).ctypes.data,
                               k9.ctypes.data, film_curve.ctypes.data)


def apply_grain_twopop_cpu(field: np.ndarray, stock: str, seed: int, amount: float,
                           pitch: float, inv_max: np.ndarray,
                           params: TwoPopParams | None = None,
                           origin: tuple[int, int] = (0, 0), full_w: int = 0) -> None:
    from . import fast
    if amount <= 0.0:
        return
    h, w = field.shape[:2]
    opt = catalog.optic(stock)
    tp = params if params is not None else two_pop_params(stock)
    wf = grain_v2.kernel(tp.sigma_fine, pitch)
    wc = grain_v2.kernel(tp.sigma_coarse, pitch)
    rf, rc = len(wf) // 2, len(wc) // 2
    taps_f = fast._f(wf[rf:])
    taps_c = fast._f(wc[rc:])
    keys_f = np.random.Philox(seed=int(seed) & 0xFFFFFFFF).state["state"]["key"]
    keys_c = np.random.Philox(seed=(int(seed) + COARSE_SEED_OFFSET) & 0xFFFFFFFF).state["state"]["key"]
    cal_f = fast._f(tp.cal_gain)
    plo_f = fast._f(tp.p_lo)
    phi_f = fast._f(tp.p_hi)
    pix_rms_c = float(optics._integrated_rms(tp.sigma_coarse, pitch))
    oy, ox = origin
    _library().fc_grain_twopop(
        field.ctypes.data, h, w,
        int(ox), int(oy), int(full_w or w),
        keys_f.ctypes.data, keys_c.ctypes.data,
        rf, taps_f.ctypes.data, rc, taps_c.ctypes.data,
        float(amount * opt.concentration_rms),
        cal_f.ctypes.data, plo_f.ctypes.data, phi_f.ctypes.data,
        float(tp.rho_fine), float(tp.rho_coarse),
        pix_rms_c, float(tp.skew_max), fast._f(inv_max).ctypes.data,
    )


def accelerated(rgb, recipe):
    """Compiled C++17 negative fidelity renderer (supports asymmetric DIR and/or two-pop grain)."""
    from . import fast
    cfg, controls = recipe.settings, recipe.final
    stock, finish = cfg.stock, cfg.finish
    x = fast._f(material._inputs(rgb, stock, controls, 0))
    h, w, _ = x.shape
    n = h * w
    if n > 2 ** 31 - 1:
        raise ValueError("Preview exceeds kernel dimensions")
    field = np.empty_like(x)
    if not n:
        return field
    out = field.ctypes.data
    native = fast._library()
    use_asym = cfg.use_asymmetric_dir
    use_twopop = cfg.use_two_pop_grain
    paper_code = cfg.active_paper
    one_light = cfg.use_one_light
    scene_wb = balance.canonical_wb(recipe.scene_wb) if (not one_light and catalog.uses_lab_timing(stock)) else None
    grid = 81 if (cfg.filtered or cfg.extra_filter or catalog.uses_scanner(stock, paper_code) or stock not in ("negative",)) else fast._GRID_VIEW
    if use_asym:
        p, tbl, curve, inverse, _, _, paper, paper_inv, view, matrix = prepared_asym(stock, grid, paper_code)
        if one_light or scene_wb is not None:
            p = process_asym(stock, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
    else:
        base_prep = catalog.paper_prepared(stock, grid, paper_code) if paper_code else catalog.prepared(stock, grid)
        p, tbl, curve, inverse, _, _, paper, paper_inv, view, matrix = base_prep
        if one_light or scene_wb is not None:
            p = catalog.balance_process(stock, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
    if cfg.filtered and not cfg.extra_filter:
        tbl = fast._quad(catalog.table(stock, 0, True)) if catalog.is_review(stock) else fast._filtered_table(stock)
    if cfg.extra_filter:
        tbl = fast._quad(catalog.balance_exposure(stock, p.film.sensitivity, cfg.extra_filter))
    native.fc_expose(n, x.ctypes.data, out, sp.N, tbl.ctypes.data)
    pitch = finish.gate_mm * 1000.0 / max(h, w)
    opt = catalog.optic(stock)
    if finish.diffusion or finish.halation:
        plane = np.empty((h, w), np.float32)
        temp = np.empty_like(plane)
        if finish.halation and halation.has_spectral(stock):
            if finish.diffusion:
                fast._scatter(field, plane, temp, pitch, opt, 0.0, finish.diffusion, inhibit=False)
            ht, hp = halation.exposure_tables(stock, None, cfg.active_filter)
            halation.apply_fast(field, x, fast._quad(ht), fast._quad(hp), pitch,
                                finish.halation, halation.reference_ratios(stock), plane, temp)
        else:
            fast._scatter(field, plane, temp, pitch, opt, finish.halation, finish.diffusion, inhibit=False)
    bias = np.array([controls.warmth, controls.tint])
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev)
    if use_asym:
        apply_develop_asym_cpu(field, shift, dir_matrix(stock), curve)
    else:
        native.fc_develop(n, out, shift.ctypes.data, p.strength, curve.ctypes.data)
    if finish.diffusion:
        fast._scatter(field, plane, temp, pitch, opt, 0.0, finish.diffusion, inhibit=True)
    if finish.diffusion or finish.halation:
        del plane, temp
    if finish.grain:
        if use_twopop:
            apply_grain_twopop_cpu(field, stock, int(finish.seed), finish.grain, pitch, inverse)
        else:
            weights = grain_v2.kernel(opt.grain_um, pitch)
            radius = len(weights) // 2
            taps = fast._f(weights[radius:])
            keys = np.random.Philox(seed=finish.seed).state["state"]["key"]
            native.fc_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                            finish.grain * opt.concentration_rms, opt.correlation, inverse.ctypes.data)
    light = (print_lut_asym(stock, *bias, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
             if use_asym else catalog.balance_print_lut(stock, *bias, one_light=one_light, scene_wb=scene_wb, paper=paper_code))
    native.fc_finish(n, out, inverse.ctypes.data, fast._GRID_LIGHT,
                     light.ctypes.data, material._LOG2 * controls.print_ev,
                     paper.ctypes.data, paper_inv.ctypes.data, grid, view.ctypes.data, matrix.ctypes.data)
    return field
