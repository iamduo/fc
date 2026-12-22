"""Private, recipe-scoped variations of an immutable Film Computer process."""
from dataclasses import dataclass, replace
from functools import lru_cache
import hashlib
import json
import math
from pathlib import Path

import numpy as np

from . import material, slides, spectra, stocks
from .types import STOCKS
from .versions import stock_revision, LAB_REPLAY

# key, label, unit, allowed deltas, resolution, spacing between scale previews.
_AXES = (
    ('peak', 'Sensitivity peak', 'nm', -40, 40, 1, 15),
    ('width', 'Bandwidth', '%', -40, 60, 1, 15),
    ('shift', 'Exposure shift', 'EV', -2, 2, .05, .5),
    ('contrast', 'Contrast', '%', -45, 65, 1, 20),
    ('maximum', 'D-max', '%', -45, 45, 1, 10),
    ('dye', 'Dye peak', 'nm', -40, 40, 1, 15),
    ('spread', 'Dye bandwidth', '%', -40, 55, 1, 15),
    ('strength', 'Dye strength', '%', -45, 45, 1, 10),
)
_W = spectra.WAVELENGTH
_LOG = np.log10(2.)


@lru_cache(maxsize=1)
def implementation():
    digest = hashlib.sha256(Path(__file__).read_bytes())
    digest.update(Path(__file__).with_name('detail.py').read_bytes())
    return digest.hexdigest()


def _parent_process(parent):
    return slides.process(parent) if slides.is_upgraded(parent) else stocks.process(parent)


def _parent_fingerprint(parent):
    return slides.fingerprint(parent) if slides.is_upgraded(parent) else stocks.fingerprint(parent)


@lru_cache(maxsize=8)
def axes(parent):
    p = _parent_process(parent)
    result = {}
    for i, channel in enumerate('rgb'):
        for key, label, unit, lo, hi, step, gap in _AXES:
            origin = 100. if unit == '%' else 0.
            if unit == 'nm':
                band = p.film.sensitivity[:, i] if key == 'peak' else p.film.dye[i]
                origin = float(_W[np.argmax(band)])
                lo, hi = max(lo, 380-origin), min(hi, 780-origin)
            result[channel+'.'+key] = dict(label=label, unit=unit, lo=lo, hi=hi,
                                           origin=origin, step=step, gap=gap)
    result['interaction'] = dict(label='Interaction strength', unit='', lo=-p.strength,
                                 hi=round(.7-p.strength, 2), origin=p.strength, step=.01,
                                 gap=.14 if p.strength == .28 else .17)
    return result


@dataclass(frozen=True)
class VirtualStock:
    name: str
    parent: str
    revision: str
    renderer: str
    transform: str
    changes: dict

    def __post_init__(self):
        if not isinstance(self.name, str) or not 1 <= len(self.name.strip()) <= 48 or not self.name.isprintable():
            raise ValueError('Enter a stock name of up to 48 characters.')
        if self.parent not in STOCKS or self.parent == 'neutral':
            raise ValueError('Choose a film stock first.')
        if (_parent_fingerprint(self.parent) != self.renderer
                or stock_revision(self.parent, self.renderer) != self.revision
                or (self.transform != implementation() and LAB_REPLAY.get(self.transform) != implementation())):
            raise ValueError('This virtual stock needs a different parent revision or Stock Lab version.')
        limits = axes(self.parent)
        if not isinstance(self.changes, dict) or not self.changes.keys() <= limits.keys():
            raise ValueError('Unknown Stock Lab adjustment.')
        clean = {}
        for key, value in self.changes.items():
            spec = limits[key]
            if type(value) not in (int, float) or not spec['lo'] <= value <= spec['hi']:
                raise ValueError('Invalid '+spec['label']+' adjustment.')
            if value:
                clean[key] = float(value)
        object.__setattr__(self, 'changes', clean)

    @classmethod
    def draft(cls, parent, changes):
        base = _parent_fingerprint(parent)
        return cls('Draft', parent, stock_revision(parent, base), base, implementation(), changes)

    @property
    def fingerprint(self):
        values = json.dumps(self.changes, sort_keys=True, separators=(',', ':'))
        return hashlib.sha256((self.renderer+self.transform+values).encode()).hexdigest()


def _curve(original, pivot, shift, contrast, maximum, film):
    ceiling = max(original(film.lo), original(film.hi))

    def evaluate(h):
        x = pivot + (h-pivot+_LOG*shift)*(1+contrast/100.)
        y = original(np.clip(x, film.lo, film.hi))
        return y*(1+maximum*.01*y/ceiling)
    return evaluate


def process(stock):
    """Transform independent arrays only. Preserve gray offsets, paper and viewing light."""
    p = _parent_process(stock.parent)
    if not stock.changes:
        return p
    f = p.film
    sensitivity, dyes, curves = f.sensitivity.copy(), f.dye.copy(), list(f.curves)
    for i, channel in enumerate('rgb'):
        def value(key):
            return stock.changes.get(channel+'.'+key, 0.)

        for band, key, width in ((sensitivity[:, i], 'peak', 'width'), (dyes[i], 'dye', 'spread')):
            if value(key) or value(width):
                peak = _W[np.argmax(band)]
                x = peak + (_W-peak-value(key))/(1+value(width)/100.)
                band[:] = np.interp(x, _W, band)
        dyes[i] *= 1+value('strength')/100.
        if value('shift') or value('contrast') or value('maximum'):
            curves[i] = _curve(f.curves[i], p.offsets[i], value('shift'), value('contrast'),
                               value('maximum'), f)
    film = replace(f, sensitivity=sensitivity, dye=dyes, curves=tuple(curves))
    return replace(p, film=film, strength=p.strength+stock.changes.get('interaction', 0.))


def profile(stock):
    p = process(stock)
    film = p.film
    exposures = np.arange(-48, 49)[:, None]/8
    amounts = film.develop(p.offsets+_LOG*exposures)
    sensitivity = film.sensitivity / film.sensitivity.max(axis=0)
    return dict(sensitivity=sensitivity.T.tolist(), dyes=film.dye.tolist(),
                base=film.base.tolist(), curves=amounts.T.tolist(), interaction=p.strength)


def scale(stock, key):
    spec = axes(stock.parent).get(key)
    if not spec:
        raise ValueError('Select a Stock Lab control.')
    x = stock.changes.get(key, 0.)
    max_steps = math.floor((spec['hi']-spec['lo'])/(5*spec['step'])+1e-8)
    gap = min(spec['gap'], max_steps*spec['step'])
    left = math.floor((x-spec['lo'])/gap+1e-8)
    right = math.floor((spec['hi']-x)/gap+1e-8)
    center = max(4-right, min(2, left))
    for i in range(5):
        if i == center:
            yield x, stock
        else:
            y = min(spec['hi'], max(spec['lo'], round(x+(i-center)*gap, 6)))
            yield y, replace(stock, changes={**stock.changes, key: y})
