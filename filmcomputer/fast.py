"""Optional compiled interpolation of local film responses for interactive previews.

The reference remains independent. Only the spectral integrals are approximated
on concentration grids. Direct exposure, film development, spatial operations,
print exposure and paper development each retain an explicit stage.
"""
from __future__ import annotations

import ctypes as C
from functools import lru_cache
import hashlib
from pathlib import Path
import os
import subprocess
import sys
import tempfile

import numpy as np

from . import material as ref
from . import spectra as sp
from . import optics
from .types import Controls, MATERIALS

_SOURCE=Path(__file__).with_name('fast_kernel.cpp')
_FC_HOME=Path(__file__).resolve().parents[1]
_GRID_LIGHT=33
_GRID_VIEW=49
_CURVE_N=16384
_P=C.c_void_p
_I=C.c_int
_F=C.c_float
_APIS={
    'fc_neutral':[_I,_P,_P,_P,_P],
    'fc_expose':[_I,_P,_P,_I,_P],
    'fc_develop':[_I,_P,_P,_F,_P],
    'fc_mix':[_P,_P,_P,_I,_I,_I,_I,_P,_F,_I],
    'fc_grain':[_P,_I,_I,_P,_I,_P,_F,_F,_P],
    'fc_finish':[_I,_P,_P,_I,_P,_F,_P,_P,_I,_P,_P],
}


@lru_cache(maxsize=1)
def _library():
    digest=hashlib.sha256(_SOURCE.read_bytes()).hexdigest()[:20]
    directory=_FC_HOME/'.work'/'kernels'
    directory.mkdir(exist_ok=True,parents=True)
    target=directory/(digest+('.dylib' if sys.platform=='darwin' else '.so'))
    if not target.exists():
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            built=Path(tmp)/target.name
            args=['clang++','-O3','-std=c++17','-fPIC','-fno-math-errno',
                  '-dynamiclib' if sys.platform=='darwin' else '-shared',
                  str(_SOURCE),'-o',str(built)]
            try:
                subprocess.run(args,check=True,capture_output=True,timeout=40)
            except subprocess.CalledProcessError as exc:
                raise RuntimeError(exc.stderr.decode(errors='replace')) from exc
            os.replace(built,target)
    native=C.CDLL(str(target))
    for name,signature in _APIS.items():
        fn=getattr(native,name)
        fn.argtypes=signature
        fn.restype=None
    return native


@lru_cache(maxsize=4)
def fingerprint(material):
    h=hashlib.sha256(ref.fingerprint(material).encode())
    h.update(_SOURCE.read_bytes())
    h.update(Path(__file__).read_bytes())
    return h.hexdigest()


def _f(x):
    return np.ascontiguousarray(x,dtype=np.float32)


def _quad(x):
    out=np.zeros((*x.shape[:-1],4),dtype=np.float32)
    out[...,:3]=x
    return out


def _curves(layer):
    x=np.repeat(np.linspace(-3.,4.,_CURVE_N+1)[:,None],3,axis=1)
    d=layer.develop(x)
    return _f(d.T),d.max(axis=0)


def _transmission(layer,n,ceiling):
    x=np.linspace(0.,1.,n)
    densities=np.stack(np.meshgrid(x,x,x,indexing='ij'),axis=-1).reshape(-1,3)
    for i in range(0,len(densities),4096):
        d=densities[i:i+4096]*ceiling
        yield i,np.exp(-ref._LN10*(d@layer.dye))


@lru_cache(maxsize=7)
def _prepared(material,view_grid=_GRID_VIEW):
    p=ref._process(material)
    fcurve,fmax=_curves(p.film)
    pcurve,pmax=_curves(p.paper) if p.paper else (fcurve,fmax)
    support=p.paper or p.film
    if p.paper:
        transmission=np.empty((_GRID_LIGHT**3,len(sp.WAVELENGTH)),float)
        for offset,slab in _transmission(p.film,_GRID_LIGHT,fmax):
            transmission[offset:offset+len(slab)]=slab
    else:
        transmission=None
    view=np.empty((view_grid**3,3),float)
    observer=p.view@sp.SRGB_TO_XYZ.T
    for offset,slab in _transmission(support,view_grid,pmax):
        view[offset:offset+len(slab)]=np.log2(slab@observer)
    return (p,_quad(ref._table(material,0)),fcurve,_f(1./fmax),fmax,transmission,
            pcurve,_f(1./pmax),_quad(view),_f(np.linalg.inv(sp.SRGB_TO_XYZ).T))


@lru_cache(maxsize=5)
def _print_lut(material,warmth,tint):
    p,_,_,_,_,transmission,*_=_prepared(material)
    bias=np.array([warmth,tint])
    lamp=p.lamp*10.**(p.filters@bias)[:,None]
    return _quad(np.log10(np.maximum(transmission@lamp,1.e-15)))


def _kernel(sigma):
    if sigma<.65:
        a=.5*sigma*sigma
        return 1,_f([1.-2.*a,a])
    if sigma<=6.:
        r=int(4.*sigma+.5)
        v=np.exp(-.5*(np.arange(-r,r+1)/sigma)**2)
        return r,_f(v[r:]/v.sum())
    low=int((np.sqrt(3.*sigma*sigma+1.)-1.)//2)*2+1
    count=round(4.*(3.*sigma*sigma+1.-low**2)/((low+2)**2-low**2))
    return -1,_f([low//2+int(i<count) for i in range(4)])


def _scatter(field,plane,temp,pitch,optic,halation,diffusion,*,inhibit):
    native=_library()
    def mix(c,sigma,amount):
        if amount==0. or (not inhibit and sigma<=.001):
            return
        radius,taps=_kernel(sigma)
        native.fc_mix(field.ctypes.data,plane.ctypes.data,temp.ctypes.data,
                      *field.shape[:2],c,radius,taps.ctypes.data,amount,int(inhibit))
    for c in range(3):
        if inhibit:
            mix(c,optic.inhibition_um/pitch,optic.inhibition[c]*diffusion)
            continue
        if diffusion:
            width=np.sqrt(diffusion)/pitch
            mix(c,optic.scatter_um[c]*width,1.)
            mix(c,optic.tail_um[c]*width,optic.tail_fraction[c])
        if halation:
            energy=optic.return_fraction[c]*halation
            mix(c,optic.return_um/pitch,.76*energy)
            mix(c,optic.return_um*2.6/pitch,.24*energy/(1.-.76*energy))


def _grain(field,pitch,optic,seed,amount,inv_max):
    sigma=np.sqrt((optic.grain_um/pitch)**2+1./12.)
    r=int(4.*sigma+.5)
    w=np.exp(-.5*(np.arange(-r,r+1)/sigma)**2)
    taps=_f(w[r:]/w.sum())
    normalize=w.sum()**2/(w@w)
    strength=amount*optic.concentration_rms*optics._integrated_rms(optic.grain_um,pitch)
    keys=np.random.Philox(seed=seed).state['state']['key']
    _library().fc_grain(field.ctypes.data,*field.shape[:2],keys.ctypes.data,r,taps.ctypes.data,
                        normalize*strength,optic.correlation,inv_max.ctypes.data)


@lru_cache(maxsize=4)
def _filtered_table(material):
    return _quad(ref._table(material,0,True))


def render(rgb,material,controls=Controls(),*,seed=1,grain=0.,halation=0.,gate_mm=36.,diffusion=0.,filter_81c=False):
    x=ref._inputs(rgb,material,controls,0)
    if x.ndim!=3:
        raise ValueError('render expects (H,W,3)')
    if not 8.<=gate_mm<=200. or not all(0.<=v<=2. for v in (grain,halation,diffusion)):
        raise ValueError('gate in mm or effect amount out of range')
    if not isinstance(seed,(int,np.integer)) or seed<0:
        raise ValueError('seed must be a nonnegative integer')
    x=_f(x)
    if not x.size:
        return np.empty_like(x)
    native=_library()
    h,w=x.shape[:2]
    n=h*w
    if n>2**31-1:
        raise ValueError('preview exceeds kernel dimensions')
    field=np.empty_like(x)
    out=field.ctypes.data
    bias=np.array([controls.warmth,controls.tint])
    if material=='neutral':
        gains=_f(np.exp2(controls.film_ev+ref._NEUTRAL_BIAS@bias))
        matrix=_f(sp.REC_TO_SCREEN)
        native.fc_neutral(n,x.ctypes.data,out,gains.ctypes.data,matrix.ctypes.data)
        return field
    # Finer interpolation for high-chroma slides. Keep the original four
    # unfiltered paths byte-compatible with their saved fast exports.
    grid=81 if filter_81c or material not in MATERIALS else _GRID_VIEW
    prepared=_prepared(material,grid) if grid!=_GRID_VIEW else _prepared(material)
    p,table,fcurve,finv,fmax,_,pcurve,pinv,view,matrix=prepared
    if filter_81c:table=_filtered_table(material)
    native.fc_expose(n,x.ctypes.data,out,sp.N,table.ctypes.data)
    pitch=gate_mm*1000./max(h,w)
    optic=optics.PROPERTIES[material]
    if diffusion or halation:
        temp=np.empty((h,w),np.float32)
        plane=np.empty_like(temp)
        _scatter(field,plane,temp,pitch,optic,halation,diffusion,inhibit=False)
    shift=_f(p.offsets+ref._LOG2*controls.film_ev+(0. if p.paper else p.correction@bias))
    native.fc_develop(n,out,shift.ctypes.data,p.strength,fcurve.ctypes.data)
    if diffusion:
        _scatter(field,plane,temp,pitch,optic,halation,diffusion,inhibit=True)
    if diffusion or halation:
        del temp,plane
    if grain:
        _grain(field,pitch,optic,int(seed),grain,finv)
    light=_print_lut(material,*bias) if p.paper else None
    native.fc_finish(n,out,finv.ctypes.data,_GRID_LIGHT if p.paper else 0,
                     light.ctypes.data if p.paper else None,ref._LOG2*controls.print_ev,
                     pcurve.ctypes.data,pinv.ctypes.data,grid,view.ctypes.data,matrix.ctypes.data)
    return field
