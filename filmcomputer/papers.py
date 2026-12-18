"""Alternate datasheet-backed RA-4 print papers for color negative stocks.

Kept separate from the frozen material, fast, optics, spectra and stocks
modules so existing stock fingerprints, defaults (Portra Endura when paper is
None) and earlier recipes never drift.
"""
from __future__ import annotations

from dataclasses import replace
from functools import lru_cache
import hashlib
from pathlib import Path

import numpy as np

from . import material, spectra as sp, stocks

# Default (None) is each negative stock's built-in Portra Endura paper.
CODES = ('crystal_archive',)
PROFILES = {
    'crystal_archive': 'fujifilm_crystal_archive_typeii',
}
LABELS = {
    'crystal_archive': 'Crystal Archive II',
}


def profile_name(code: str) -> str:
    if code not in PROFILES:
        raise ValueError(f'Unknown print paper {code!r}')
    return PROFILES[code]


def _default_h_target(stock: str, film: material.Layer, strength: float) -> np.ndarray:
    if stock == 'cinestill800t':
        denom = (stocks._normalized_illuminant(stocks._TUNGSTEN_K)[:, None] * film.sensitivity).sum(axis=0)
        lab_x = (stocks._normalized_illuminant(stocks._LAB_BALANCE_K)[:, None] * film.sensitivity).sum(axis=0) / denom
        lab_h = np.log10(np.maximum(lab_x, 1e-12))
        return lab_h + strength * 0.7 * np.tanh((lab_h - lab_h.mean()) / 0.7)
    return np.zeros(3)


@lru_cache(maxsize=16)
def process(stock: str, code: str | None = None) -> material.Process:
    """Return the stock Process re-balanced on an alternate print paper."""
    if not code or not stocks.is_negative(stock):
        return stocks.process(stock)
    from . import balance
    base = stocks.process(stock)
    paper = material._profile(profile_name(code))
    view = sp.viewing(paper.base)

    def see(x):
        return material._transmit(paper.develop(x[None, :]), paper.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)
    h_target = _default_h_target(stock, base.film, base.strength)
    solved = balance._solve_enlarger(replace(base, paper=paper, view=view), h_target)

    def paper_at(x):
        return np.log2(see(grey + x))

    ptangent = np.column_stack([(paper_at(v) - paper_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    correction = np.linalg.solve(ptangent, material._BIAS)
    return replace(solved, correction=correction)


@lru_cache(maxsize=16)
def prepared(stock: str, view_grid: int = 81, code: str | None = None):
    """Build accelerated preview/print tables for an alternate print paper."""
    if not code or not stocks.is_negative(stock):
        return stocks.prepared(stock, view_grid)
    from . import fast
    p = process(stock, code)
    _, exposure, fcurve, finv, fmax, transmission, *_ = stocks.prepared(stock, view_grid)
    pcurve, pmax = fast._curves(p.paper)
    view = np.empty((view_grid ** 3, 3), float)
    observer = p.view @ sp.SRGB_TO_XYZ.T
    for offset, slab in fast._transmission(p.paper, view_grid, pmax):
        view[offset:offset + len(slab)] = np.log2(slab @ observer)
    return (p, exposure, fcurve, finv, fmax, transmission,
            pcurve, fast._f(1. / pmax), fast._quad(view), fast._f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=8)
def fingerprint(code: str) -> str:
    """Exact identity of an alternate print paper profile and implementation."""
    h = hashlib.sha256(code.encode())
    h.update(Path(__file__).read_bytes())
    h.update(material._path(profile_name(code)).read_bytes())
    return h.hexdigest()


def model(base: str, stock: str, code: str | None = None) -> str:
    if code and stocks.is_negative(stock):
        return hashlib.sha256((base + fingerprint(code) + code).encode()).hexdigest()
    return base
