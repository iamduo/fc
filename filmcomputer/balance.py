"""One-light darkroom balance and universal spectral lens filter helpers.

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

from . import filters, material, spectra as sp, stocks
from .types import Controls


def has_one_light_enlarger(stock):
    """Stocks whose lab-balanced enlarger differs from strict native balance."""
    return stock == 'cinestill800t'


@lru_cache(maxsize=8)
def process(stock, one_light=False):
    """Return the stock process, switching tungsten stocks to strict 3200 K in one-light."""
    base = stocks.process(stock)
    if not (one_light and has_one_light_enlarger(stock)):
        return base
    film, paper = base.film, base.paper
    view = base.view

    def see(x):
        return material._transmit(paper.develop(x[None, :]), paper.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)
    source = stocks._planck(3200.)
    basis = np.stack([sp.gauss(656, 47), sp.gauss(547, 43), sp.gauss(445, 42)], axis=1)
    basis /= basis.sum(axis=1, keepdims=True)
    base_t = 10. ** (-film.base)
    light = (source * base_t)[:, None] * paper.sensitivity
    # Under native 3200 K tungsten exposure, neutral gray lands at logH = (0, 0, 0).
    central = film.develop(np.zeros((1, 3)))[0]
    central_t = 10. ** (-central @ film.dye)

    def expose(bias):
        return np.log10((central_t * 10. ** (basis @ bias)) @ light)

    adjust = least_squares(lambda bias: expose(bias) - grey, np.zeros(3), gtol=1e-12)
    if np.max(np.abs(adjust.fun)) > 1e-7:
        raise RuntimeError('Could not balance one-light enlarger filtration')
    lamp = light * 10. ** (basis @ adjust.x)[:, None]

    def view_at(x):
        return np.log2(see(expose(adjust.x + x)))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / .002 for v in .001 * np.eye(3)])
    filters_p = basis @ np.linalg.solve(tangent, material._BIAS)
    return replace(base, lamp=lamp, filters=filters_p)


def exposure(stock, sensitivity, code):
    """Integrate incident light through a Wratten lens filter using the stock's reference white."""
    i, j, _, basis = sp.reconstruction(0)
    weights = sp._cie()[1][:, None] * sensitivity
    denom = (stocks.reference_white(stock)[:, None] * sensitivity).sum(axis=0)
    table = np.zeros((sp.N + 2, sp.N + 2, 3))
    table[i, j] = basis @ (weights * filters.transmission(code)[:, None]) / denom
    return table


@lru_cache(maxsize=8)
def print_lut(stock, warmth, tint, one_light=False):
    from . import fast
    if not (one_light and has_one_light_enlarger(stock)):
        return stocks.print_lut(stock, warmth, tint)
    p = process(stock, one_light=True)
    _, _, _, _, _, transmission, *_ = stocks.prepared(stock, 81)
    bias = np.array([warmth, tint])
    lamp = p.lamp * 10. ** (p.filters @ bias)[:, None]
    return fast._quad(np.log10(np.maximum(transmission @ lamp, 1e-15)))


def forward(rgb, stock, controls=Controls(), *, spectrum=0, filter_81c=False, one_light=False):
    if not (one_light and has_one_light_enlarger(stock)):
        return stocks.forward(rgb, stock, controls, spectrum=spectrum, filter_81c=filter_81c)
    x = material._inputs(rgb, stock, controls, spectrum)
    a = x.reshape(-1, 3)
    bias = np.array([controls.warmth, controls.tint])
    p = process(stock, one_light=True)
    tbl = stocks.table(stock, spectrum, filter_81c)

    def run(block):
        exposed = sp.expose(np.maximum(np.asarray(block, float), 0.), tbl)
        return material._finish(material._density(exposed, p, controls, bias), p, controls, bias)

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


def model(base, stock, *, one_light=False):
    if one_light and has_one_light_enlarger(stock):
        return hashlib.sha256((base + fingerprint() + 'one_light').encode()).hexdigest()
    return base
