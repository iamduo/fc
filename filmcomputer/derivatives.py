"""Local analytic derivatives of the smooth material reference in control space.

Output Jacobians have axes (..., output primary, control). Controls follow
types.FIELDS. At a clipping boundary use the zero slope on the saturated side.
"""
from __future__ import annotations
import numpy as np

from . import emulsions, papers, spectra as sp
from .material import (_MID, _LN10, _LOG2, _NEUTRAL_BIAS, _inputs, _gamut)
from .types import Controls


def _gamut_tangent(rgb, tangent):
    values=_gamut(rgb)
    lum=sp.SRGB_TO_XYZ[1]
    raw_y=rgb@lum
    y=np.clip(raw_y,0.,1.)
    dy=np.einsum('c,ncp->np',lum,tangent)
    dy[(raw_y<=0)|(raw_y>=1)]=0.
    chroma=rgb-y[:,None]
    dc=tangent-dy[:,None,:]
    # Determine which channel and which side bound this hue.
    rows=np.arange(len(y))
    hi,lo=np.argmax(chroma,axis=1),np.argmin(chroma,axis=1)
    white=np.maximum(1-y,1.e-12)
    black=np.maximum(y,1.e-12)
    upper=chroma[rows,hi]/white
    lower=-chroma[rows,lo]/black
    edge=np.maximum(upper,lower)
    positive=(upper>=lower)
    de=np.where(positive[:,None],(dc[rows,hi]+upper[:,None]*dy)/white[:,None],
                -(dc[rows,lo]+lower[:,None]*dy)/black[:,None])
    excess=np.maximum(edge-.85,0.)
    scale=1.-excess**2/np.maximum((.15+excess)*edge,1.e-24)
    dscale=((.15/(.15+excess))**2-scale)/np.maximum(edge,1.e-24)
    out=dy[:,None,:]+scale[:,None,None]*dc
    out+=chroma[:,:,None]*(de*dscale[:,None])[:,None,:]
    out[(values<=0)|(values>=1)]=0.
    return values,out


def _neutral(rgb,controls,bias):
    x=rgb*np.exp2(controls.film_ev+_NEUTRAL_BIAS@bias)
    coeffs=np.column_stack((np.ones(3),np.zeros(3),_NEUTRAL_BIAS))
    dx=x[:,:,None]*(np.log(2.)*coeffs)
    y=x@sp.RGB_TO_XYZ[1]
    dy=np.einsum('c,ncp->np',sp.RGB_TO_XYZ[1],dx)
    a=np.maximum(y-_MID,0.)
    v=np.where(y<=_MID,1.,(_MID+.82*a/(.82+a))/np.maximum(y,1.e-30))
    dv=np.where(y<=_MID,0.,((.82/(.82+a))**2-v)/np.maximum(y,1.e-30))
    linear=x@sp.REC_TO_SCREEN
    dlinear=np.einsum('ncp,cb->nbp',dx,sp.REC_TO_SCREEN)
    return _gamut_tangent(linear*v[:,None],dlinear*v[:,None,None]+
                          linear[:,:,None]*(dv[:,None]*dy)[:,None,:])


def _develop(layer, exposure):
    slope=np.column_stack([curve(exposure[:,i],nu=1)
                           for i,curve in enumerate(layer.curves)])
    slope[(exposure<=layer.lo)|(exposure>=layer.hi)]=0.
    return layer.develop(exposure),slope


def _block(rgb,material,controls,spectrum):
    bias=np.array([controls.warmth,controls.tint])
    if material=='neutral':
        return _neutral(rgb,controls,bias)
    p=emulsions.process(material)
    x=sp.expose(rgb,emulsions.table(material,spectrum))
    h=np.log10(np.maximum(x/_MID,1.e-12))+_LOG2*controls.film_ev
    # The exposure derivative of h - mean(h) vanishes for a common EV shift.
    h+=p.offsets+p.strength*.7*np.tanh((h-h.mean(axis=1,keepdims=True))/.7)
    if not p.paper:
        h+=p.correction@bias
    d,dd=_develop(p.film,h)
    tangent=np.zeros((len(x),3,4))
    tangent[:,:,0]=_LOG2*dd
    if p.paper and papers.uses_scanner(material, None):
        # Analytic chain for film + finite-difference tangent for ACES RRT+ODT scanner.
        spec = papers.scan_spec(material, 'lab_scan_m')
        lamp = p.lamp * 10.**(p.filters @ bias)[:, None]
        trans = np.exp(-_LN10 * (d @ p.film.dye))
        light = trans @ lamp
        tangent[:, :, 0] = -(trans * (tangent[:, :, 0] @ p.film.dye)) @ lamp
        for j in range(2):
            tangent[:, :, 2 + j] = trans @ (lamp * p.filters[:, j, None])
        tangent /= np.maximum(light, 1e-15)[:, :, None]
        tangent[light <= 1e-15] = 0.
        tangent[:, :, 1] = _LOG2
        e = np.log10(np.maximum(light, 1e-15)) + _LOG2 * controls.print_ev
        values = papers.scan_eval(e, spec)
        eps = 1e-6
        dscan = np.empty((len(x), 3, 3), dtype=float)
        for c in range(3):
            step = np.zeros(3)
            step[c] = eps
            dscan[:, :, c] = (papers.scan_eval(e + step, spec) - papers.scan_eval(e - step, spec)) / (2.0 * eps)
        return _gamut_tangent(values, dscan @ tangent)
    if p.paper:
        lamp=p.lamp*10.**(p.filters@bias)[:,None]
        trans=np.exp(-_LN10*(d@p.film.dye))
        light=trans@lamp
        tangent[:,:,0]=-(trans*(tangent[:,:,0]@p.film.dye))@lamp
        for j in range(2):
            tangent[:,:,2+j]=trans@(lamp*p.filters[:,j,None])
        tangent/=np.maximum(light,1.e-15)[:,:,None]
        tangent[light<=1.e-15]=0.
        tangent[:,:,1]=_LOG2
        h=np.log10(np.maximum(light,1.e-15))+_LOG2*controls.print_ev
        d,dd=_develop(p.paper,h)
        tangent*=dd[:,:,None]
        dyes=p.paper.dye
    else:
        tangent[:,:,2:]=dd[:,:,None]*p.correction
        dyes=p.film.dye
    trans=np.exp(-_LN10*(d@dyes))
    values=trans@p.view
    # Differentiate the transmission integral with respect to three dye
    # concentrations once. All four control tangents share this contraction.
    weights=(dyes[:,:,None]*p.view[None,:,:]).transpose(1,2,0).reshape(len(p.view),9)
    dview=(-_LN10*(trans@weights)).reshape(-1,3,3)
    return _gamut_tangent(values,dview@tangent)


def linearize(rgb,material,controls=Controls(),*,spectrum=0):
    """Compute the full pointwise image and local derivative w.r.t. four settings."""
    x=_inputs(rgb,material,controls,spectrum)
    a=x.reshape(-1,3)
    values=np.empty(a.shape,float)
    jacobian=np.empty(a.shape+(4,),float)
    for start in range(0,len(a),8192):
        sl=slice(start,start+8192)
        values[sl],jacobian[sl]=_block(np.maximum(np.asarray(a[sl],float),0.),
                                      material,controls,spectrum)
    return values.reshape(x.shape),jacobian.reshape(x.shape+(4,))
