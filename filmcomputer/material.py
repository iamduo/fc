"""Continuous, scene-linear research materials. Input Rec.2020, output display-linear sRGB.

External material JSON files are read as data. The negative follows its own
enlarger and paper response. Positive materials go directly to transmitted light.
"""
from __future__ import annotations
from dataclasses import dataclass
from functools import lru_cache
import hashlib
import json
import os
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import least_squares
from .types import STOCKS, SLIDES, Controls
from . import spectra as sp

_LOG2=np.log10(2.)
_LN10=np.log(10.)
_MID=.18
_TILE=32768
_PROFILES={'negative': ('kodak_portra_400','kodak_portra_endura'),
           'reversal': ('kodak_ektachrome_100',),
           'provia100f': ('fujifilm_provia_100f',),
           'velvia100': ('fujifilm_velvia_100',),
           'kodachrome64': ('kodak_kodachrome_64',),
           'original': (), 'neutral': ()}
_BIAS=np.array([[.5,1/3],[0,-2/3],[-.5,1/3]])
_NEUTRAL_BIAS=np.linalg.solve(sp.REC_TO_SCREEN.T,_BIAS)
_ROOT=Path(__file__).resolve().parents[1]


def _path(name):
    folder=Path(os.environ.get('FC_DATA',_ROOT.parent/'pocketlab/.pocketlab-local/Proof-Map/stock-data'))
    return folder/'spektrafilm-0.3.3/src/spektrafilm/data/profiles'/(name+'.json')


def _check(material):
    if material not in STOCKS:
        raise ValueError(f'Unknown material {material}')


@lru_cache(maxsize=4)
def fingerprint(material):
    """Process identity also changes when a relevant profile or equation changes."""
    _check(material)
    h=hashlib.sha256(material.encode())
    for f in (Path(__file__),Path(sp.__file__),Path(__file__).with_name('optics.py')):
        if f.exists():
            h.update(f.read_bytes())
    for name in _PROFILES[material]:
        h.update(_path(name).read_bytes())
    if material!='neutral':
        for spectrum in sp._cie():
            h.update(np.asarray(spectrum,'<f8').tobytes())
    return h.hexdigest()


@dataclass(frozen=True)
class Layer:
    sensitivity: np.ndarray
    dye: np.ndarray
    base: np.ndarray
    curves: tuple
    lo: float
    hi: float

    def develop(self, log_exposure):
        x=np.clip(log_exposure,self.lo,self.hi)
        return np.column_stack([curve(x[:,k]) for k,curve in enumerate(self.curves)])


def _clean(column):
    # Extend only absent edge measurements, avoiding accidental transparent gaps.
    v=np.asarray(column,float)
    i=np.flatnonzero(np.isfinite(v))
    return np.interp(np.arange(len(v)),i,v[i])


def _layer(sensitivity, dye, base, x, curves, positive):
    sign=-1 if positive else 1
    c=np.maximum(sign*np.maximum.accumulate(sign*curves,axis=0),0.)
    return Layer(sensitivity,dye,base,tuple(PchipInterpolator(x,v) for v in c.T),x[0],x[-1])


def _profile(name):
    data=json.loads(_path(name).read_text())
    d=data['data']
    if data['info']['stock']!=name or not np.array_equal(sp.WAVELENGTH,d['wavelengths']):
        raise ValueError(f'Unexpected spectral calibration in {name}')
    return _layer(10.**np.asarray(d['log_sensitivity'],float),
                  np.array([_clean(v) for v in np.array(d['channel_density'],float).T]),
                  _clean(d['base_density']),np.array(d['log_exposure']),
                  np.asarray(d['density_curves'],float),data['info']['type']=='positive')


def _original():
    """An authored positive. Wide shoulder, cool shade and warm high tones."""
    g=sp.gauss
    sensitivity=np.column_stack((g(608,30)+.20*g(665,38),g(544,32)+.08*g(483,18),g(454,27)))
    dyes=np.stack((g(637,56)+.05*g(450,28),g(546,33)+.09*g(447,25),g(438,41)+.07*g(511,28)))
    x=np.linspace(-4.,5.,401)
    # The offsets below are relative to the calibrated exposure pivot.
    response=np.array([.48,.495,.50])
    exposure=(x[:,None]+np.array([.42,.43,.46]))/response
    d=np.array([2.55,2.50,2.45])/(1.+np.exp(exposure))
    return _layer(sensitivity,dyes,np.zeros_like(sp.WAVELENGTH),x,d,True)


def _transmit(density,dyes,weights):
    return np.exp(-_LN10*(density@dyes))@weights


@dataclass(frozen=True)
class Process:
    film: Layer
    paper: Layer | None
    view: np.ndarray
    offsets: np.ndarray
    lamp: np.ndarray | None
    filters: np.ndarray | None
    strength: float
    correction: np.ndarray


def _solve(fun):
    result=least_squares(fun,np.zeros(3),bounds=(-2.,2.),gtol=1e-13,ftol=1e-13,xtol=1e-13)
    if not result.success or np.max(np.abs(result.fun))>1e-7:
        raise RuntimeError('Could not establish material gray')
    return result.x


@lru_cache(maxsize=6)
def _process(material):
    if material=='original':
        film=_original()
    else:
        film=_profile(_PROFILES[material][0])
    paper=_profile(_PROFILES[material][1]) if material=='negative' else None
    support=paper if paper else film
    view=sp.viewing(support.base)
    def see(x):
        return _transmit(support.develop(x[None,:]),support.dye,view)[0]
    # The required paper layer exposures for a neutral middle gray.
    grey=_solve(lambda x: see(x)-_MID)
    lamp=filters=None
    if paper:
        # Fixed tungsten source, formed into overlapping subtractive bands.
        # Solve neutral filtration once at nominal film exposure. Changes of
        # scene and exposure are never allowed to re-normalize the emulsion.
        wl=sp.WAVELENGTH
        source=(550./wl)**5/np.expm1(1.438776877e7/(3200.*wl))
        source/=source.sum()
        basis=np.stack([sp.gauss(656,47),sp.gauss(547,43),sp.gauss(445,42)],axis=1)
        basis/=basis.sum(axis=1,keepdims=True)
        base_t=10.**(-film.base)
        light=(source*base_t)[:,None]*paper.sensitivity
        central=film.develop(np.zeros((1,3)))[0]
        central_t=10.**(-central@film.dye)
        def expose(bias):
            return np.log10((central_t*10.**(basis@bias))@light)
        def residual(bias):
            return expose(bias)-grey
        adjust=least_squares(residual,np.zeros(3),gtol=1.e-12)
        if np.max(np.abs(adjust.fun))>1.e-7:
            raise RuntimeError('Could not balance enlarger filtration')
        lamp=light*10.**(basis@adjust.x)[:,None]
        def view_at(x):
            return np.log2(see(expose(adjust.x+x)))
        tangent=np.column_stack([(view_at(v)-view_at(-v))/.002 for v in .001*np.eye(3)])
        filters=basis@np.linalg.solve(tangent,_BIAS)
        offsets=np.zeros(3)
        strength=.34
    else:
        offsets=grey
        strength=.28 if material in SLIDES.values() else .17
    # Calibrate 2-axis viewing bias against first derivatives at nominal gray.
    def view_at(x):
        return np.log2(see(grey+x))
    tangent=np.column_stack([(view_at(v)-view_at(-v))/.002 for v in .001*np.eye(3)])
    correction=np.linalg.solve(tangent,_BIAS)
    return Process(film,paper,view,offsets,lamp,filters,strength,correction)


@lru_cache(maxsize=32)
def _table(material,spectrum,filter_81c=False):
    if filter_81c and material not in SLIDES.values():
        raise ValueError('Select slide film for the 81C warming filter')
    return sp.exposure_table(_process(material).film.sensitivity,spectrum,filter_81c)


def _gamut(rgb):
    # Keep the grey axis and luminance. Roll chroma through a continuous
    # shoulder approaching the boundary of the display cube.
    y=np.clip(rgb@sp.SRGB_TO_XYZ[1],0.,1.)
    chroma=rgb-y[:,None]
    edge=np.maximum(chroma.max(axis=1)/np.maximum(1.-y,1.e-12),
                    -chroma.min(axis=1)/np.maximum(y,1.e-12))
    excess=np.maximum(edge-.85,0.)
    scale=1.-excess**2/np.maximum((.15+excess)*edge,1.e-24)
    return np.clip(y[:,None]+chroma*scale[:,None],0.,1.)


def _neutral(rgb,controls,bias):
    x=rgb*np.exp2(controls.film_ev+_NEUTRAL_BIAS@bias)
    y=x@sp.RGB_TO_XYZ[1]
    a=np.maximum(y-_MID,0.)
    v=np.where(y<=_MID,1.,(_MID+.82*a/(.82+a))/np.maximum(y,1.e-30))
    return _gamut((x@sp.REC_TO_SCREEN)*v[:,None])


def _density(x,p,controls,bias):
    h=np.log10(np.maximum(x/_MID,1.e-12))+_LOG2*controls.film_ev
    diff=h-h.mean(axis=1,keepdims=True)
    h+=p.offsets+p.strength*.7*np.tanh(diff/.7)
    if not p.paper:
        h+=p.correction@bias
    return p.film.develop(h)


def _finish(d,p,controls,bias):
    if p.paper:
        lamp=p.lamp*10.**(p.filters@bias)[:,None]
        paper_x=_transmit(d,p.film.dye,lamp)
        d=p.paper.develop(np.log10(np.maximum(paper_x,1.e-15))+_LOG2*controls.print_ev)
        return _gamut(_transmit(d,p.paper.dye,p.view))
    return _gamut(_transmit(d,p.film.dye,p.view))


def _forward(rgb,material,controls,spectrum,filter_81c=False):
    bias=np.array([controls.warmth,controls.tint])
    if material=='neutral':
        return _neutral(rgb,controls,bias)
    p=_process(material)
    x=sp.expose(rgb,_table(material,spectrum,filter_81c))
    return _finish(_density(x,p,controls,bias),p,controls,bias)


def _inputs(rgb,material,controls,spectrum):
    _check(material)
    if spectrum not in (0,1,2):
        raise ValueError('spectrum must be 0, 1 or 2')
    if max(map(abs,controls.vector()))>32.:
        raise ValueError('controls exceed research range')
    x=np.asarray(rgb)
    if not x.ndim or x.shape[-1]!=3:
        raise ValueError('expected (...,3) linear RGB')
    if not np.isfinite(x).all():
        raise ValueError('non-finite input')
    return x


def forward(rgb, material, controls=Controls(), *, spectrum=0, filter_81c=False):
    """Pointwise high-precision reference, including spectral negative + paper."""
    x=_inputs(rgb,material,controls,spectrum)
    a=x.reshape(-1,3)
    if len(a)<=_TILE:
        return _forward(np.maximum(np.asarray(a,float),0.),material,controls,spectrum,filter_81c).reshape(x.shape)
    out=np.empty(a.shape,dtype=np.float64 if x.dtype==np.float64 else np.float32)
    for i in range(0,len(a),_TILE):
        v=a[i:i+_TILE]
        out[i:i+len(v)]=_forward(np.maximum(np.asarray(v,float),0.),material,controls,spectrum,filter_81c)
    return out.reshape(x.shape)


def render(rgb, material, controls=Controls(), *, seed=1, grain=0., halation=0., gate_mm=36., diffusion=0., filter_81c=False):
    """Render an image using a long-edge gate in millimetres."""
    x=_inputs(rgb,material,controls,0)
    if x.ndim!=3:
        raise ValueError('render expects (H,W,3)')
    if not 8.<=gate_mm<=200. or not all(0.<=v<=2. for v in (grain,halation,diffusion)):
        raise ValueError('gate in mm or effect amount out of range')
    if not isinstance(seed,(int,np.integer)) or seed<0:
        raise ValueError('seed must be a nonnegative integer')
    if not x.size or material=='neutral' or not (grain or halation or diffusion):
        return forward(x,material,controls,filter_81c=filter_81c)
    from .optics import spatial
    return spatial(x,material,controls,int(seed),grain,halation,gate_mm,diffusion,filter_81c)
