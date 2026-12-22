"""Reproduce film and paper densitometry and layer modulation checks.

Use the local validation data only. No external code is imported or executed.
"""
from __future__ import annotations

import ast
import hashlib
import json
from pathlib import Path
import os

import numpy as np
from scipy.optimize import minimize_scalar

from filmcomputer.material import _density, _process, _table
from filmcomputer.optics import PROPERTIES, _optical, _adjacency
from filmcomputer import slides, spectra as sp
from filmcomputer.types import Controls

ROOT=Path(os.environ['FC_DATA'])
JAN=ROOT/'spectral_film_lut-9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut'
SOURCES={}


def source(path):
    b=path.read_bytes()
    SOURCES[str(path.relative_to(ROOT))]=hashlib.sha256(b).hexdigest()
    return b


def status(name):
    data=ast.parse(source(JAN/'core/densiometry.py'))
    node=next(a for a in data.body if isinstance(a,ast.Assign) and a.targets[0].id=='STATUS_'+name)
    values=ast.literal_eval(node.value)
    # Interpolate tabulated log response. Outside each support, light gets zero weight.
    v=np.column_stack([10.**np.interp(sp.WAVELENGTH,list(c),list(c.values()),
                                      left=-np.inf,right=-np.inf) for c in values])
    return v/v.sum(axis=0)


def external(path,key):
    for node in ast.parse(source(JAN/'data'/(path+'.py'))).body:
        if isinstance(node,ast.Assign) and isinstance(node.value,ast.Call):
            return next(ast.literal_eval(kw.value) for kw in node.value.keywords if kw.arg==key)
    raise ValueError(f'Missing {path} {key}')


def measure(layer,x,weights):
    dyes=layer.develop(np.repeat(x[:,None],3,axis=1))
    return -np.log10((10.**(-layer.base-dyes@layer.dye))@weights)


def align(layer,curve,target,weights):
    # Fit one shared horizontal translation. Keep the absolute density,
    # RGB differences, contrast and all layer sensitivities untouched.
    def residual(offset):
        return measure(layer,curve-offset,weights)-target
    shift=minimize_scalar(lambda d: np.mean(residual(d)[::2]**2),
                          bounds=(-3.,0.),method='bounded').x
    err=residual(shift)[1::2]
    return {'log10_exposure_origin':float(shift),'samples':len(err),
            'rmse_rgb':np.sqrt(np.mean(err**2,axis=0)).tolist(),
            'peak_absolute_rgb':np.max(np.abs(err),axis=0).tolist()}


def grating(freq,weights):
    """Modulation ratio at ±8% around the metered neutral before the enlarger."""
    width,height,pitch=3000,8,2.
    x=np.arange(width)*pitch/1000
    mask=(x>=1)&(x<5)
    p=_process('negative')
    wave=np.cos(2*np.pi*freq*x)
    rgb=np.broadcast_to(.18*(1.+.08*wave)[None,:,None],(height,width,3))
    def signal(active):
        optics=PROPERTIES['negative']
        field=sp.expose(rgb.reshape(-1,3),_table('negative',0)).reshape(height,width,3).astype('f')
        temp=np.empty(field.shape[:2],'f')
        if active:
            _optical(field,pitch,optics,1.,1.,temp)
        d=_density(field.reshape(-1,3).astype(float),p,Controls(),np.zeros(2))
        d=d.reshape(height,width,3).astype('f')
        if active:
            _adjacency(d,pitch,optics,1.,temp)
        readout=-np.log10((10.**(-p.film.base-d[0]@p.film.dye))@weights)
        return readout[mask].T@wave[mask]
    return signal(True)/signal(False)


def chart_comparison():
    """Evaluate the missing spectrum only, holding all downstream math fixed.

    Test the nominal reconstruction on BabelColor Average reflectances under
    D55 and two synthetic light spectra with the same adapted tristimulus white.
    """
    import colour
    from filmcomputer.material import _finish
    chart=colour.SDS_COLOURCHECKERS['BabelColor Average']
    patches=np.array([np.interp(sp.WAVELENGTH,v.wavelengths,v.values) for v in chart.values()])
    weights=sp._cie()[1]
    obs=sp.observer(weights,sp.RGB_TO_XYZ)
    def lab(x):
        return colour.XYZ_to_Lab(x@sp.SRGB_TO_XYZ.T)
    results={}
    for k in range(3):
        i,j,_,s=sp.reconstruction(k)
        white=s[(i*3==sp.N)&(j*3==sp.N)][0]*3
        signal=patches*white
        rgb=signal@obs
        assert rgb.min()>0.
        results[str(k)]={}
        for material in ('negative','reversal','original'):
            p=_process(material)
            sens=weights[:,None]*p.film.sensitivity
            ideal=signal@sens/sens.sum(axis=0)
            def finish(x):
                d=_density(x,p,Controls(),np.zeros(2))
                return _finish(d,p,Controls(),np.zeros(2))
            estimated=sp.expose(rgb,_table(material,0))
            difference=colour.delta_E(lab(finish(ideal)),lab(finish(estimated)),method='CIE 2000')
            results[str(k)][material]={
                'layer_exposure_EV_rmse':np.sqrt(np.mean(np.log2(estimated/ideal)**2,axis=0)).tolist(),
                'CIEDE2000_median_p95_max':np.percentile(difference,[50,95,100]).tolist(),
                'largest_error_patch':list(chart)[np.argmax(difference)]}
    return results


def fit_spread():
    """Replay the negative small-signal fit. This never writes to the material."""
    from scipy.optimize import least_squares
    f=np.array([5.,10.,20.,30.,40.,50.,60.,70.])[:,None]
    k=-.5*(2.*np.pi*f/1000.)**2
    refs=external('negative_film/kodak_portra_400','mtf')
    target=np.column_stack([np.interp(f[:,0],list(c),list(c.values())) for c in refs])
    weights=status('M')
    p=_process('negative')
    def read(x):
        d=_density(x[None,:],p,Controls(),np.zeros(2))[0]
        return -np.log10(10.**(-p.film.base-d@p.film.dye)@weights)
    tangent=np.column_stack([(read(.18+v)-read(.18-v))/.0002 for v in np.eye(3)*.0001])
    tangent/=tangent.sum(axis=1,keepdims=True)
    def g(width):
        return np.exp(k*width**2)
    halation=np.array(PROPERTIES['negative'].return_fraction)
    halo=(1.-halation)+.76*halation*g(72)+.24*halation*g(72*2.6)
    start=np.array([3.,2.,1.5,6.,6.,6.,.6,.6,.6,.10,.12,.1,35.])
    def residual(x):
        core,tail,fraction,gain=x[:12].reshape(4,3)
        spread=(1.-fraction)*g(core)+fraction*g(np.hypot(core,tail))
        prediction=((spread*halo)@tangent.T)*(1.+(1.-g(x[12]))*gain)
        return np.r_[(prediction-target).reshape(-1),.003*(x-start)/start]
    lo=[1.]*3+[4.]*3+[.05]*3+[.01]*3+[15.]
    hi=[4.]*3+[10.]*3+[.95]*3+[.28]*3+[65.]
    opt=least_squares(residual,start,bounds=(lo,hi))
    return dict(core_um=opt.x[:3].tolist(),tail_um=opt.x[3:6].tolist(),
                tail_fraction=opt.x[6:9].tolist(),gain=opt.x[9:12].tolist(),
                inhibitor_um=float(opt.x[12]))


def native():
    """Time a single full frame, including spatial passes and excluding output encoding."""
    import resource
    import time
    from research.library import roll
    from filmcomputer.photo import load
    from filmcomputer.material import render,forward
    entry=roll()['p13']
    controls=Controls(.33,.12,.06,.02)
    start=time.perf_counter()
    p=load(entry['path'],edge=0,expected=entry['sha256'])
    decode=time.perf_counter()-start
    forward(np.ones((100,3))*.18,'negative',controls)
    start=time.perf_counter()
    y=render(p.rgb,'negative',controls,grain=.7,halation=.7,diffusion=1.,gate_mm=36.,seed=137)
    duration=time.perf_counter()-start
    # ru_maxrss is reported in bytes on macOS and KiB on Linux.
    import sys
    rss=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    return dict(scene='p13',sha256=p.digest,shape=list(y.shape),decode_seconds=decode,
                render_seconds=duration,rss_mib=rss/(1024**2 if sys.platform=='darwin' else 1024),
                min=float(y.min()),max=float(y.max()),finite=bool(np.isfinite(y).all()))


def _interp_curve(curve, x):
    kx, ky = zip(*sorted(curve.items()))
    return np.interp(x, kx, ky)


def slide_grating(stock, freq, weights):
    """Modulation ratio at ±8% around metered neutral for an upgraded slide stock."""
    width, height, pitch = 3000, 8, 2.
    x = np.arange(width) * pitch / 1000
    mask = (x >= 1) & (x < 5)
    p = slides.process(stock)
    opt = slides.optic(stock)
    tbl = slides.table(stock, 0)
    wave = np.cos(2 * np.pi * freq * x)
    rgb = np.broadcast_to(.18 * (1. + .08 * wave)[None, :, None], (height, width, 3))

    def signal(active):
        field = sp.expose(rgb.reshape(-1, 3), tbl).reshape(height, width, 3).astype('f')
        temp = np.empty(field.shape[:2], 'f')
        if active:
            _optical(field, pitch, opt, 1., 1., temp)
        d = _density(field.reshape(-1, 3).astype(float), p, Controls(), np.zeros(2))
        d = d.reshape(height, width, 3).astype('f')
        if active:
            _adjacency(d, pitch, opt, 1., temp)
        readout = -np.log10((10. ** (-p.film.base - d[0] @ p.film.dye)) @ weights)
        return readout[mask].T @ wave[mask]

    return signal(True) / signal(False)


def slide_calibration():
    """Verify Ektachrome E100 v3 and Kodachrome 64 v3 Status A curves and MTF."""
    sa = status('A')
    k64_curves = external('reversal_film/kodachrome_64', 'sensiometric_curve')
    k64_sorted = [sorted(c.items()) for c in k64_curves]
    lo_e = max(c[0][0] for c in k64_sorted)
    hi_e = min(c[-1][0] for c in k64_sorted)
    scale = np.linspace(lo_e, hi_e, 101)
    target = np.column_stack([_interp_curve(c, scale) for c in k64_curves])
    k64_sa = align(slides.process('kodachrome64').film, scale, target, sa)

    mtf_report = {}
    specs = (
        ('reversal', 'reversal_film/kodak_ektachrome_100d', {5, 10, 20, 30, 40, 50, 60, 70}),
        ('kodachrome64', 'reversal_film/kodachrome_64', {5, 10, 15, 20, 30, 40, 50, 60, 70}),
    )
    for stock, path, fit_set in specs:
        responses = external(path, 'mtf')
        single = len(responses) == 1
        rows = {}
        for f in (5, 8, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70):
            sim = slide_grating(stock, f, sa)
            if single:
                val = float(_interp_curve(responses[0], f))
                ref = [val, val, val]
            else:
                ref = [float(_interp_curve(c, f)) for c in responses]
            rows[str(f)] = {'model': sim.tolist(), 'reference': ref, 'fit_frequency': f in fit_set}
        err = np.array([np.array(v['model']) - v['reference'] for v in rows.values() if not v['fit_frequency']])
        mtf_report[stock] = {
            'mtf_other_frequency_rmse': np.sqrt((err ** 2).mean(axis=0)).tolist(),
            'mtf': rows,
        }
    return {'kodachrome64_status_A': k64_sa, 'mtf': mtf_report}


def calibration():
    p=_process('negative')
    refs=json.loads(source(ROOT/'Portra400_datasheet_curves.json'))
    x=np.array(refs['char_curves']['log_exposure'])
    target=np.column_stack([refs['char_curves']['statusM_density'][k] for k in 'RGB'])
    sm=status('M')
    neg=align(p.film,x,target,sm)
    spectra={}
    for mode in ('dmin','midscale_neutral'):
        d=refs['spectral']
        data=np.interp(sp.WAVELENGTH[4:65],d['wavelength_nm'],d[mode])
        sim=p.film.base[4:65]
        if mode=='midscale_neutral':
            sim=sim+p.film.develop(np.zeros((1,3)))@p.film.dye[:,4:65]
        spectra[mode+'_rmse']=float(np.sqrt(((data-sim)**2).mean()))
    paper=external('print_film/kodak_portra_endura','sensiometric_curve')
    scale=np.linspace(max(min(c) for c in paper),min(max(c) for c in paper),101)
    target=np.column_stack([np.interp(scale,list(c),list(c.values())) for c in paper])
    print_check=align(p.paper,scale,target,status('A'))
    responses=external('negative_film/kodak_portra_400','mtf')
    mtf={}
    for f in (5,8,10,15,20,25,30,35,40,45,50,55,60,65,70):
        sim=grating(f,sm)
        target=[float(np.interp(f,list(c),list(c.values()))) for c in responses]
        mtf[str(f)]={'model':sim.tolist(),'reference':target,
                     'fit_frequency':f==5 or f%10==0}
    err=np.array([np.array(v['model'])-v['reference'] for v in mtf.values() if not v['fit_frequency']])
    return {'negative_status_M':neg,'paper_status_A':print_check,'spectral':spectra,
            'mtf_other_frequency_rmse':np.sqrt((err**2).mean(axis=0)).tolist(),
            'mtf':mtf,'slides_v3':slide_calibration(),'sources':SOURCES,'reflectance_chart':chart_comparison(),
            'small_signal_fit':fit_spread()}


if __name__=='__main__':
    import argparse
    from filmcomputer.material import fingerprint
    from filmcomputer.types import MATERIALS
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--native',action='store_true',help='Time a native 45.75 MP negative and print')
    args=parser.parse_args()
    report=native() if args.native else calibration()
    report['fingerprints']={m:fingerprint(m) for m in MATERIALS}
    print(json.dumps(report,indent=2))
