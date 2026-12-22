"""One-light darkroom balance, per-frame lab color timing, and universal spectral filters.

Kept separate from the frozen stock and filter modules so existing stock
fingerprints, slide filter hashes and earlier recipes never drift.
"""
from __future__ import annotations

from dataclasses import replace
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np
from scipy.optimize import least_squares

from . import emulsions, filters, material, papers, spectra as sp, stocks
from .types import Controls

# Fraction of the scene-vs-film color shift removed by the enlarger after
# development in Balanced mode on RAWs. 0.0 is strict One-light; 1.0 fully
# neutralizes the midtone gray card. 0.40 leaves 60% of the natural tungsten
# shift and fluorescent tint intact.
LAB_TIMING = 0.40


def has_one_light_enlarger(stock):
    """Stocks whose fallback balanced enlarger differs from strict native balance."""
    return stock == 'cinestill800t'


def uses_lab_timing(stock):
    """Stocks that decode RAWs on the daylight gate and apply per-frame lab timing."""
    return stock == 'cinestill800t'


def needs_daylight_gate(stock, one_light, is_raw):
    return bool(is_raw) and (bool(one_light) or uses_lab_timing(stock))


def canonical_wb(wb):
    """Normalize a 3-element Rec.2020 scene WB ratio for deterministic caching and replay."""
    if wb is None:
        return None
    if len(wb) != 3:
        raise ValueError('Invalid scene white balance ratio')
    vals = tuple(round(float(v), 6) for v in wb)
    if not all(np.isfinite(v) and 0.05 <= v <= 10.0 for v in vals):
        raise ValueError('Scene white balance ratio out of range')
    return vals


def scene_h(stock, scene_wb):
    """Exposure offset (log10 relative to 0.18 + interlayer) of a neutral scene gray."""
    base = emulsions.process(stock)
    tbl = emulsions.table(stock, 0, False)
    wb = np.asarray(scene_wb, dtype=float)
    gray_scene = np.array([[0.18, 0.18, 0.18]], dtype=float) * wb[None, :]
    x = sp.expose(gray_scene, tbl)[0]
    h = np.log10(np.maximum(x / material._MID, 1e-12))
    return h + base.strength * 0.7 * np.tanh((h - h.mean()) / 0.7)


def _solve_enlarger(base, h_target, stock=None, paper_code=None):
    film, paper = base.film, base.paper
    scanner = bool(stock) and papers.uses_scanner(stock, paper_code) if paper_code is None else papers.is_scanner(paper_code)
    see = papers.viewer(base, stock, paper_code) if scanner else (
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
        raise RuntimeError('Could not balance enlarger filtration')
    lamp = light * 10. ** (basis @ adjust.x)[:, None]

    def view_at(x):
        return np.log2(see(expose(adjust.x + x)))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
    filters_p = basis @ np.linalg.solve(tangent, material._BIAS)
    return replace(base, lamp=lamp, filters=filters_p)


@lru_cache(maxsize=64)
def _process_cached(stock, mode, wb, paper=None):
    base = papers.process(stock, paper) if paper else emulsions.process(stock)
    if mode == 'one_light':
        return _solve_enlarger(base, np.zeros(3), stock=stock, paper_code=paper)
    if mode == 'timed' and wb is not None:
        return _solve_enlarger(base, LAB_TIMING * scene_h(stock, wb), stock=stock, paper_code=paper)
    return base


def process(stock, one_light=False, scene_wb=None, paper=None):
    """Return the stock process with One-light (3200 K), Lab Timing (40%), and optional paper."""
    pcode = papers.override(stock, paper)
    if one_light and has_one_light_enlarger(stock):
        return _process_cached(stock, 'one_light', None, pcode)
    if not one_light and uses_lab_timing(stock) and scene_wb is not None:
        return _process_cached(stock, 'timed', canonical_wb(scene_wb), pcode)
    return papers.process(stock, pcode) if pcode else emulsions.process(stock)


def exposure(stock, sensitivity, code):
    """Integrate incident light through a Wratten lens filter using the stock's reference white."""
    i, j, _, basis = sp.reconstruction(0)
    weights = sp._cie()[1][:, None] * sensitivity
    denom = (emulsions.reference_white(stock)[:, None] * sensitivity).sum(axis=0)
    table = np.zeros((sp.N + 2, sp.N + 2, 3))
    table[i, j] = basis @ (weights * filters.transmission(code)[:, None]) / denom
    return table


@lru_cache(maxsize=64)
def _print_lut_cached(stock, warmth, tint, mode, wb, paper=None):
    from . import fast
    p = _process_cached(stock, mode, wb, paper)
    _, _, _, _, _, transmission, *_ = emulsions.prepared(stock, 81)
    bias = np.array([warmth, tint])
    lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
    return fast._quad(np.log10(np.maximum(transmission @ lamp, 1e-15)))


def print_lut(stock, warmth, tint, one_light=False, scene_wb=None, paper=None):
    pcode = papers.override(stock, paper)
    if one_light and has_one_light_enlarger(stock):
        return _print_lut_cached(stock, float(warmth), float(tint), 'one_light', None, pcode)
    if not one_light and uses_lab_timing(stock) and scene_wb is not None:
        return _print_lut_cached(stock, float(warmth), float(tint), 'timed', canonical_wb(scene_wb), pcode)
    if pcode:
        return _print_lut_cached(stock, float(warmth), float(tint), 'default', None, pcode)
    return emulsions.print_lut(stock, warmth, tint)


def forward(rgb, stock, controls=Controls(), *, spectrum=0, filter_81c=False, one_light=False, scene_wb=None, paper=None):
    pcode = papers.override(stock, paper)
    custom_enlarger = bool(pcode) or (one_light and has_one_light_enlarger(stock)) or (
        not one_light and uses_lab_timing(stock) and scene_wb is not None
    )
    if not custom_enlarger:
        return emulsions.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    p = process(stock, one_light=one_light, scene_wb=scene_wb, paper=pcode)
    tbl = emulsions.table(stock, spectrum, filter_81c)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.), tbl)
        return papers.finish(material._density(exposed, p, controls, bias), p, controls, bias, stock, pcode)

    if len(a) <= material._TILE:
        return run(a).reshape(x.shape)
    out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
    for start in range(0, len(a), material._TILE):
        v = a[start:start + material._TILE]
        out[start:start + len(v)] = run(v)
    return out.reshape(x.shape)


@lru_cache(maxsize=1)
def fingerprint():
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def model(base, stock, *, one_light=False, scene_wb=None):
    if one_light and has_one_light_enlarger(stock):
        return hashlib.sha256((base + fingerprint() + 'one_light').encode()).hexdigest()
    if not one_light and uses_lab_timing(stock) and scene_wb is not None:
        r, g, b = canonical_wb(scene_wb)
        return hashlib.sha256((base + fingerprint() + f'timed:{r:.6f},{g:.6f},{b:.6f}').encode()).hexdigest()
    return base
