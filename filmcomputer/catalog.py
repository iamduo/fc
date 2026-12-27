"""Unified dispatch facade across released stocks and Under Review emulsions.

Delegates every released stock verbatim to emulsions.py / papers.py / balance.py
so frozen modules and all 13 released stock hashes never drift, while routing
all 20 Under Review stocks to review.py.
"""
from __future__ import annotations

from functools import lru_cache
import numpy as np

from . import balance, emulsions, fast, fast_ops, filters, papers, review, spectra as sp
from .types import Controls, INSTANTS, NEGATIVES, SLIDES, UNDER_REVIEW, UNDER_REVIEW_SET


def is_review(stock: str) -> bool:
    return stock in UNDER_REVIEW_SET


def is_custom(stock: str) -> bool:
    return stock in UNDER_REVIEW_SET or emulsions.is_custom(stock)


def is_negative(stock: str) -> bool:
    return stock in NEGATIVES.values()


def is_instant(stock: str) -> bool:
    return stock in INSTANTS.values()


def is_slide(stock: str) -> bool:
    return stock in SLIDES.values()


def profile_paths(stock: str):
    if is_review(stock):
        return review.profile_paths(stock)
    return emulsions.profile_paths(stock)


def profile_names(stock: str):
    if is_review(stock):
        return review.profile_names(stock)
    return emulsions.profile_names(stock)


def optic(stock: str):
    if is_review(stock):
        return review.optic(stock)
    return emulsions.optic(stock)


def reference_white(stock: str) -> np.ndarray:
    if is_review(stock):
        return review.reference_white(stock)
    return emulsions.reference_white(stock)


def film_layer(stock: str):
    if is_review(stock):
        return review.film_layer(stock)
    return emulsions.film_layer(stock)


def process(stock: str):
    if is_review(stock):
        return review.process(stock)
    return emulsions.process(stock)


def exposure_table(stock: str, sensitivity: np.ndarray, spectrum: int = 0, filter_81c: bool = False):
    if is_review(stock):
        return review.exposure_table(stock, sensitivity, spectrum, filter_81c)
    return emulsions.exposure_table(stock, sensitivity, spectrum, filter_81c)


def table(stock: str, spectrum: int = 0, filter_81c: bool = False):
    if is_review(stock):
        return review.table(stock, spectrum, filter_81c)
    return emulsions.table(stock, spectrum, filter_81c)


def fingerprint(stock: str, *, accelerated: bool = False) -> str:
    if is_review(stock):
        return review.fingerprint(stock, accelerated=accelerated)
    return emulsions.fingerprint(stock, accelerated=accelerated)


def forward(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False):
    if is_review(stock):
        return review.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    return emulsions.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)


@lru_cache(maxsize=64)
def _fast_trans_factor(stock: str):
    if fast_ops.library() is None:
        return None
    p = process(stock)
    if not p.paper:
        return None
    _, fmax = fast._curves(p.film)
    return fast_ops.build_trans_factor(p.film.dye, fmax, fast._GRID_LIGHT)


@lru_cache(maxsize=64)
def _fast_prepared(stock: str, view_grid: int, paper_code: str | None):
    p = paper_process(stock, paper_code) if paper_code else process(stock)
    fcurve, fmax = fast._curves(p.film)
    exposure = fast._quad(table(stock, 0))
    finv = fast._f(1. / fmax)
    pcurve, pmax = fast._curves(p.paper) if p.paper else (fcurve, fmax)
    pinv = fast._f(1. / pmax)
    matrix = fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T)
    if uses_scanner(stock, paper_code):
        spec = scan_spec(stock, effective_paper(stock, paper_code))
        view = fast_ops.build_scanner_lut(
            spec.unmix, spec.matrix, spec.strength, spec.k_hill,
            sp.SRGB_TO_XYZ, papers.SCAN_E_MIN, papers.SCAN_E_MAX, view_grid,
        )
    else:
        support = p.paper or p.film
        obs = p.view @ sp.SRGB_TO_XYZ.T
        view = fast_ops.build_spectral_lut(support.dye, pmax, obs, view_grid, 0)
    return (p, exposure, fcurve, finv, fmax, None, pcurve, pinv, view, matrix)


def prepared(stock: str, view_grid: int = 81):
    if fast_ops.library() is not None:
        return _fast_prepared(stock, view_grid, None)
    if is_review(stock):
        return review.prepared(stock, view_grid)
    return emulsions.prepared(stock, view_grid)


@lru_cache(maxsize=128)
def _fast_print_lut(stock: str, warmth: float, tint: float, one_light: bool, scene_wb, paper: str | None):
    fac = _fast_trans_factor(stock)
    if fac is None:
        return None
    p = balance_process(stock, one_light=one_light, scene_wb=scene_wb, paper=paper)
    bias = np.array([warmth, tint], dtype=float)
    lamp = p.lamp * 10.0 ** (p.filters @ bias)[:, None]
    return fast_ops.build_print_lut_from_factor(fac, lamp, fast._GRID_LIGHT)


def print_lut(stock: str, warmth: float, tint: float):
    if fast_ops.library() is not None:
        res = _fast_print_lut(stock, float(warmth), float(tint), False, None, None)
        if res is not None:
            return res
    if is_review(stock):
        return review.print_lut(stock, warmth, tint)
    return emulsions.print_lut(stock, warmth, tint)


def add_noise(region, origin, shape, stock: str, seed, amount, pitch, maximum):
    if is_review(stock):
        return review.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum)
    return emulsions.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum)


def accelerated(rgb, recipe):
    if is_review(recipe.settings.stock):
        return review.accelerated(rgb, recipe)
    return emulsions.accelerated(rgb, recipe)


# Paper / scanner helpers
def default_paper(stock: str) -> str | None:
    if is_review(stock):
        return review.default_paper(stock)
    return papers.default_paper(stock)


def effective_paper(stock: str, code: str | None) -> str | None:
    if not is_negative(stock):
        return None
    return code or default_paper(stock)


def override_paper(stock: str, code: str | None) -> str | None:
    if not code or not is_negative(stock) or code == default_paper(stock):
        return None
    return code


def alt_codes(stock: str) -> tuple[str, ...]:
    d = default_paper(stock)
    return tuple(c for c in papers.CODES if c != d)


def uses_scanner(stock: str, code: str | None = None) -> bool:
    return papers.is_scanner(effective_paper(stock, code))


def scan_spec(stock: str, code: str = 'lab_scan_m') -> papers.ScanSpec:
    if is_review(stock):
        return review.scan_spec(stock, code)
    return papers.scan_spec(stock, code)


def paper_finish(d, p, controls, bias, stock: str, code: str | None):
    if is_review(stock):
        return review.finish(d, p, controls, bias, stock, code)
    return papers.finish(d, p, controls, bias, stock, code)


def paper_process(stock: str, code: str | None = None):
    if is_review(stock):
        return review.paper_process(stock, code)
    return papers.process(stock, code)


def paper_prepared(stock: str, view_grid: int = 81, code: str | None = None):
    pcode = override_paper(stock, code)
    if fast_ops.library() is not None:
        return _fast_prepared(stock, view_grid, pcode)
    if is_review(stock):
        return review.paper_prepared(stock, view_grid, code)
    return papers.prepared(stock, view_grid, code)


def paper_model(base: str, stock: str, code: str | None = None) -> str:
    pcode = override_paper(stock, code)
    if pcode:
        import hashlib
        return hashlib.sha256((base + papers.fingerprint(pcode) + pcode).encode()).hexdigest()
    return base


# Balance / Lab Timing / Spectral filter helpers
def has_one_light_enlarger(stock: str) -> bool:
    if is_review(stock):
        return review.has_one_light_enlarger(stock)
    return balance.has_one_light_enlarger(stock)


def uses_lab_timing(stock: str) -> bool:
    if is_review(stock):
        return review.uses_lab_timing(stock)
    return balance.uses_lab_timing(stock)


def needs_daylight_gate(stock: str, one_light: bool, is_raw: bool) -> bool:
    return bool(is_raw) and (bool(one_light) or uses_lab_timing(stock))


def balance_process(stock: str, one_light: bool = False, scene_wb=None, paper: str | None = None):
    if is_review(stock):
        return review.balance_process(stock, one_light=one_light, scene_wb=scene_wb, paper=paper)
    return balance.process(stock, one_light=one_light, scene_wb=scene_wb, paper=paper)


def balance_exposure(stock: str, sensitivity: np.ndarray, code: str) -> np.ndarray:
    if is_review(stock):
        i, j, _, basis = sp.reconstruction(0)
        weights = sp._cie()[1][:, None] * sensitivity
        denom = (reference_white(stock)[:, None] * sensitivity).sum(axis=0)
        tbl = np.zeros((sp.N + 2, sp.N + 2, 3))
        tbl[i, j] = basis @ (weights * filters.transmission(code)[:, None]) / denom
        return tbl
    return balance.exposure(stock, sensitivity, code)


def balance_print_lut(stock: str, warmth: float, tint: float, one_light: bool = False, scene_wb=None, paper: str | None = None):
    if fast_ops.library() is not None:
        wb = balance.canonical_wb(scene_wb) if scene_wb is not None else None
        pcode = override_paper(stock, paper)
        res = _fast_print_lut(stock, float(warmth), float(tint), bool(one_light), wb, pcode)
        if res is not None:
            return res
    if is_review(stock):
        return review.print_lut(stock, warmth, tint, one_light=one_light, scene_wb=scene_wb, paper=paper)
    return balance.print_lut(stock, warmth, tint, one_light=one_light, scene_wb=scene_wb, paper=paper)


def balance_forward(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False,
                    one_light: bool = False, scene_wb=None, paper: str | None = None):
    if is_review(stock):
        return review.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c,
                              one_light=one_light, scene_wb=scene_wb, paper=paper)
    return balance.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c,
                           one_light=one_light, scene_wb=scene_wb, paper=paper)


def balance_model(base: str, stock: str, *, one_light: bool = False, scene_wb=None) -> str:
    if is_review(stock):
        import hashlib
        if one_light and has_one_light_enlarger(stock):
            return hashlib.sha256((base + balance.fingerprint() + 'one_light').encode()).hexdigest()
        if not one_light and uses_lab_timing(stock) and scene_wb is not None:
            r, g, b = balance.canonical_wb(scene_wb)
            return hashlib.sha256((base + balance.fingerprint() + f'timed:{r:.6f},{g:.6f},{b:.6f}').encode()).hexdigest()
        return base
    return balance.model(base, stock, one_light=one_light, scene_wb=scene_wb)


def slide_view_fingerprint(stock: str, accelerated: bool = False) -> str:
    from . import slide_view
    if is_custom(stock):
        return slide_view.model(fingerprint(stock, accelerated=accelerated), slide_view.LIGHTBOX)
    return slide_view.fingerprint(stock, accelerated=accelerated)
