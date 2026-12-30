"""Unified dispatch facade across released stocks and Under Review emulsions.

Delegates every released stock verbatim to emulsions.py / papers.py / balance.py
so frozen modules and all 13 released stock hashes never drift, while routing
all 20 Under Review stocks to review.py.
"""
from __future__ import annotations

import numpy as np

from . import balance, emulsions, filters, material, papers, review, slide_stocks, spectra as sp
from .types import Controls, INSTANTS, NEGATIVES, SLIDES, UNDER_REVIEW, UNDER_REVIEW_SET


def is_archive_slide(stock: str) -> bool:
    return slide_stocks.is_archive_slide(stock)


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
    if is_archive_slide(stock):
        return slide_stocks.profile_paths(stock)
    if is_review(stock):
        return review.profile_paths(stock)
    return emulsions.profile_paths(stock)


def profile_names(stock: str):
    if is_archive_slide(stock):
        return slide_stocks.profile_names(stock)
    if is_review(stock):
        return review.profile_names(stock)
    return emulsions.profile_names(stock)


def optic(stock: str):
    if is_archive_slide(stock):
        return slide_stocks.optic(stock)
    if is_review(stock):
        return review.optic(stock)
    return emulsions.optic(stock)


def reference_white(stock: str) -> np.ndarray:
    if is_archive_slide(stock):
        return slide_stocks.reference_white(stock)
    if is_review(stock):
        return review.reference_white(stock)
    return emulsions.reference_white(stock)


def film_layer(stock: str):
    if is_archive_slide(stock):
        return slide_stocks.film_layer(stock)
    if is_review(stock):
        return review.film_layer(stock)
    return emulsions.film_layer(stock)


def process(stock: str):
    if is_archive_slide(stock):
        return slide_stocks.process(stock)
    if is_review(stock):
        return review.process(stock)
    return emulsions.process(stock)


def exposure_table(stock: str, sensitivity: np.ndarray, spectrum: int = 0, filter_81c: bool = False):
    if is_archive_slide(stock):
        return slide_stocks.exposure_table(stock, sensitivity, spectrum, filter_81c)
    if is_review(stock):
        return review.exposure_table(stock, sensitivity, spectrum, filter_81c)
    return emulsions.exposure_table(stock, sensitivity, spectrum, filter_81c)


def table(stock: str, spectrum: int = 0, filter_81c: bool = False):
    if is_archive_slide(stock):
        return slide_stocks.table(stock, spectrum, filter_81c)
    if is_review(stock):
        return review.table(stock, spectrum, filter_81c)
    return emulsions.table(stock, spectrum, filter_81c)


def fingerprint(stock: str, *, accelerated: bool = False) -> str:
    if is_archive_slide(stock):
        return slide_stocks.fingerprint(stock, accelerated=accelerated)
    if is_review(stock):
        return review.fingerprint(stock, accelerated=accelerated)
    return emulsions.fingerprint(stock, accelerated=accelerated)


def forward(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False):
    if is_archive_slide(stock):
        return slide_stocks.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    if is_review(stock):
        return review.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    return emulsions.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)


def prepared(stock: str, view_grid: int = 81):
    if is_archive_slide(stock):
        return slide_stocks.prepared(stock, view_grid)
    if is_review(stock):
        return review.prepared(stock, view_grid)
    return emulsions.prepared(stock, view_grid)


def print_lut(stock: str, warmth: float, tint: float):
    if is_archive_slide(stock):
        return None
    if is_review(stock):
        return review.print_lut(stock, warmth, tint)
    return emulsions.print_lut(stock, warmth, tint)


def add_noise(region, origin, shape, stock: str, seed, amount, pitch, maximum):
    if is_archive_slide(stock):
        return slide_stocks.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum)
    if is_review(stock):
        return review.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum)
    return emulsions.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum)


def accelerated(rgb, recipe):
    if is_archive_slide(recipe.settings.stock):
        return slide_stocks.accelerated(rgb, recipe)
    if is_review(recipe.settings.stock):
        return review.accelerated(rgb, recipe)
    return emulsions.accelerated(rgb, recipe)


# Paper / scanner helpers
def default_paper(stock: str) -> str | None:
    if is_archive_slide(stock):
        return None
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
    eff = effective_paper(stock, code)
    return papers.is_scanner(eff) or eff == 'drum_scan'


def is_drum_scan(code: str | None) -> bool:
    return code == 'drum_scan'


def valid_paper_code(code: str | None) -> bool:
    return code in papers.CODES or code == 'drum_scan'


def scan_spec(stock: str, code: str = 'lab_scan_m') -> papers.ScanSpec:
    if is_review(stock):
        return review.scan_spec(stock, code)
    return papers.scan_spec(stock, code)


def paper_finish(d, p, controls, bias, stock: str, code: str | None):
    if is_archive_slide(stock):
        return material._finish(d, p, controls, bias)
    if code == 'drum_scan':
        from . import drum_scan
        return drum_scan.finish(d, p, controls, bias, stock, asym_dir=False)
    if is_review(stock):
        return review.finish(d, p, controls, bias, stock, code)
    return papers.finish(d, p, controls, bias, stock, code)


def paper_process(stock: str, code: str | None = None):
    if is_archive_slide(stock):
        return slide_stocks.process(stock)
    if code == 'drum_scan':
        from . import drum_scan
        return drum_scan.process(stock)
    if is_review(stock):
        return review.paper_process(stock, code)
    return papers.process(stock, code)


def paper_prepared(stock: str, view_grid: int = 81, code: str | None = None):
    if is_archive_slide(stock):
        return slide_stocks.prepared(stock, view_grid)
    if is_review(stock):
        return review.paper_prepared(stock, view_grid, code)
    return papers.prepared(stock, view_grid, code)


def paper_model(base: str, stock: str, code: str | None = None) -> str:
    pcode = override_paper(stock, code)
    if pcode == 'drum_scan':
        from . import drum_scan
        return drum_scan.model(base, pcode)
    if pcode:
        import hashlib
        return hashlib.sha256((base + papers.fingerprint(pcode) + pcode).encode()).hexdigest()
    return base


# Balance / Lab Timing / Spectral filter helpers
def has_one_light_enlarger(stock: str) -> bool:
    if is_archive_slide(stock):
        return False
    if is_review(stock):
        return review.has_one_light_enlarger(stock)
    return balance.has_one_light_enlarger(stock)


def uses_lab_timing(stock: str) -> bool:
    if is_archive_slide(stock):
        return False
    if is_review(stock):
        return review.uses_lab_timing(stock)
    return balance.uses_lab_timing(stock)


def needs_daylight_gate(stock: str, one_light: bool, is_raw: bool) -> bool:
    return bool(is_raw) and (bool(one_light) or uses_lab_timing(stock))


def balance_process(stock: str, one_light: bool = False, scene_wb=None, paper: str | None = None):
    if is_archive_slide(stock):
        return slide_stocks.process(stock)
    if paper == 'drum_scan':
        from . import drum_scan
        return drum_scan.process(stock, one_light=one_light, scene_wb=scene_wb, asym_dir=False)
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
    if is_archive_slide(stock):
        return None
    if is_review(stock):
        return review.print_lut(stock, warmth, tint, one_light=one_light, scene_wb=scene_wb, paper=paper)
    return balance.print_lut(stock, warmth, tint, one_light=one_light, scene_wb=scene_wb, paper=paper)


def balance_forward(rgb, stock: str, controls=Controls(), *, spectrum: int = 0, filter_81c: bool = False,
                    one_light: bool = False, scene_wb=None, paper: str | None = None):
    if is_archive_slide(stock):
        return slide_stocks.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    if paper == 'drum_scan':
        from . import drum_scan
        x = material._inputs(rgb, stock, controls, spectrum)
        a = x.reshape(-1, 3)
        bias = np.array([controls.warmth, controls.tint])
        p = drum_scan.process(stock, one_light=one_light, scene_wb=scene_wb, asym_dir=False)
        tbl = table(stock, spectrum, filter_81c)
        out = np.empty(a.shape, dtype=np.float64 if x.dtype == np.float64 else np.float32)
        for start in range(0, len(a), material._TILE):
            v = a[start:start + material._TILE]
            exposed = sp.expose(np.maximum(np.asarray(v, float), 0.0), tbl)
            out[start:start + len(v)] = drum_scan.finish(material._density(exposed, p, controls, bias), p, controls, bias, stock)
        return out.reshape(x.shape)
    if is_review(stock):
        return review.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c,
                              one_light=one_light, scene_wb=scene_wb, paper=paper)
    return balance.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c,
                           one_light=one_light, scene_wb=scene_wb, paper=paper)


def balance_model(base: str, stock: str, *, one_light: bool = False, scene_wb=None) -> str:
    if is_archive_slide(stock):
        return base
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
