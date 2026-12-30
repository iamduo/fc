"""Opt-in 4x5 PMT Drum Scan wide-latitude spectral densitometry output for color negatives.

Kept strictly separate from frozen modules (papers.py, balance.py, negative_fidelity.py,
material.py) so all existing stock revisions, paper fingerprints, and legacy recipes
remain 100% bit-identical.
"""
from __future__ import annotations

from dataclasses import replace
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from . import catalog, material, papers, spectra as sp, stocks

CODE = 'drum_scan'
LABEL = '4×5 Drum Scan'

# Exact MF4B 4x5 PMT Drum Scan wide-latitude photomechanical Hill curve parameters
# (10.09 stops usable DR from L*=8 to L*=96, pinned at exact 0.18 -> 0.18 mid-gray).
DRUM_P_EXP = 0.90
DRUM_DMIN_SUB = 0.0048
DRUM_SOFT_EPS = 0.0020
DRUM_INSET = 0.50

_M_IN = (1.0 - DRUM_INSET) * np.eye(3) + DRUM_INSET * papers._ACES_IN
_M_IN /= _M_IN.sum(axis=1, keepdims=True)
_M_OUT = np.linalg.inv(_M_IN)


def _soft_sub(u):
    d = u - DRUM_DMIN_SUB
    return 0.5 * (d + np.sqrt(d * d + DRUM_SOFT_EPS * DRUM_SOFT_EPS))


def _drum_curve(v, v0: float):
    u = _soft_sub(np.maximum(v, 0.0))
    up = np.power(u / v0, DRUM_P_EXP)
    return up / (1.0 + up)


DRUM_V0 = float(brentq(lambda z: float(_drum_curve(0.18, z)) - 0.18, 0.05, 10.0, xtol=1e-14))


def is_drum_scan(code: str | None) -> bool:
    return code == CODE


@lru_cache(maxsize=1)
def fingerprint() -> str:
    return hashlib.sha256(
        Path(__file__).read_bytes() + papers.fingerprint('lab_scan_m').encode()
    ).hexdigest()


def model(base: str, code: str | None) -> str:
    if not is_drum_scan(code):
        return base
    return hashlib.sha256((base + fingerprint() + CODE).encode()).hexdigest()


def scan_eval(e: np.ndarray, spec: papers.ScanSpec) -> np.ndarray:
    """Map scanner log10 exposure e = log10(T_M / T_ref) to pre-gamut linear sRGB.

    Uses the exact same ISO 5-3 Status M unmixing, DIR undo, and M_sens as
    papers.scan_eval, followed by the Dmin-calibrated wide-latitude PMT Drum Scan
    photomechanical curve. Exact match to Material.hpp::scanEval (isScanner == 2).
    """
    arr = np.asarray(e, dtype=float)
    single = arr.ndim == 1
    x = arr[None, :] if single else arr

    h_il = (-x) @ spec.unmix.T
    h = h_il.copy()
    if spec.strength != 0.0:
        for _ in range(5):
            mean = h.mean(axis=1, keepdims=True)
            th = np.tanh((h - mean) / 0.7)
            h -= (h + spec.strength * 0.7 * th - h_il) / (
                1.0 + spec.strength * (1.0 - th * th) * (2.0 / 3.0)
            )

    lin_srgb = (0.18 * (10.0 ** np.clip(h, -4.5, 4.5))) @ spec.matrix.T
    y = np.maximum(lin_srgb @ papers._SRGB_Y, 1e-12)
    low = lin_srgb.min(axis=1)
    s = np.where(low < 0.0, y / np.maximum(y - low, 1e-12), 1.0)
    rgb = y[:, None] + (lin_srgb - y[:, None]) * s[:, None]

    v = np.maximum(_drum_curve(rgb @ _M_IN.T, DRUM_V0), 1e-6)
    out = v @ _M_OUT.T
    return out[0] if single else out


def _recompute_tangents(base_scan: material.Process, spec: papers.ScanSpec) -> material.Process:
    """Recompute warmth/tint filter and scanner correction tangents for drum_scan.scan_eval."""
    basis = np.stack([sp.gauss(656, 47), sp.gauss(547, 43), sp.gauss(445, 42)], axis=1)
    basis /= basis.sum(axis=1, keepdims=True)

    # Neutral density around which base_scan.lamp gives e = [0, 0, 0]
    # Because base_scan.lamp already satisfies log10(central_t @ lamp) == 0,
    # perturbing lamp by 10^(basis @ dv) shifts e cleanly around 0.
    # For small perturbations around neutral, central_t * lamp = T_ref at neutral:
    # We recover exact neutral film dye transmittance via log10(t @ lamp) == 0
    # directly from the film layer + lamp.
    def scan_at(x):
        return np.log2(np.maximum(scan_eval(x, spec), 1e-12))

    ptangent = np.column_stack([(scan_at(v) - scan_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    correction = np.linalg.solve(ptangent, material._BIAS)

    # Recompute enlarger filter basis columns from neutral lamp
    # At neutral, e(dv) = log10((central_t * 10^(basis @ dv)) @ lamp) where central_t @ lamp = [1, 1, 1].
    # Use the stock's neutral developed density (h_target = 0 for daylight, lab-balanced for tungsten).
    film = base_scan.film
    lamp = base_scan.lamp
    # Solve d0 along neutral axis or use 0-exposure / lamp ratio:
    # Notice: for any stock, at the balanced negative density d0,
    # w_j(c) = central_t[j] * lamp[j, c] has sum_j w_j(c) == 1.
    # Even simpler: solve exact h0 where log10(10^(-film.develop(h0) @ dye) @ lamp) == 0!
    from scipy.optimize import least_squares
    res = least_squares(
        lambda h: np.log10(np.maximum(material._transmit(film.develop(h[None, :]), film.dye, lamp)[0], 1e-15)),
        np.zeros(3), gtol=1e-12,
    )
    d0 = film.develop(res.x[None, :])[0]
    central_t = 10.0 ** (-d0 @ film.dye)

    def expose(dv):
        return np.log10(np.maximum((central_t * 10.0 ** (basis @ dv)) @ lamp, 1e-15))

    def view_at(dv):
        return np.log2(np.maximum(scan_eval(expose(dv), spec), 1e-12))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    filters_p = basis @ np.linalg.solve(tangent, material._BIAS)
    return replace(base_scan, filters=filters_p, correction=correction)


@lru_cache(maxsize=64)
def _process_cached(stock: str, one_light: bool, wb: tuple | None, asym_dir: bool) -> material.Process:
    from . import negative_fidelity
    if asym_dir:
        base_scan = negative_fidelity.process_asym(stock, one_light=one_light, scene_wb=wb, paper='lab_scan_m')
        spec = negative_fidelity.scan_spec_asym(stock, 'lab_scan_m')
    else:
        base_scan = catalog.balance_process(stock, one_light=one_light, scene_wb=wb, paper='lab_scan_m')
        spec = catalog.scan_spec(stock, 'lab_scan_m')
    return _recompute_tangents(base_scan, spec)


def process(stock: str, *, one_light: bool = False, scene_wb=None, asym_dir: bool = False) -> material.Process:
    from . import balance
    cwb = balance.canonical_wb(scene_wb) if (not one_light and catalog.uses_lab_timing(stock) and scene_wb is not None) else None
    return _process_cached(stock, bool(one_light), cwb, bool(asym_dir))


def finish(d: np.ndarray, p: material.Process, controls, bias: np.ndarray,
           stock: str, *, asym_dir: bool = False, burn_ev_map: np.ndarray | None = None) -> np.ndarray:
    from . import negative_fidelity
    spec = negative_fidelity.scan_spec_asym(stock, 'lab_scan_m') if asym_dir else catalog.scan_spec(stock, 'lab_scan_m')
    lamp = p.lamp * 10.0 ** (p.filters @ bias)[:, None]
    paper_x = material._transmit(d, p.film.dye, lamp)
    e = np.log10(np.maximum(paper_x, 1e-15)) + material._LOG2 * controls.print_ev
    if burn_ev_map is not None:
        e = e + material._LOG2 * burn_ev_map[:, None]
    return material._gamut(scan_eval(e, spec))
