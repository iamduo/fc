"""Measure production approximations against the fixed material oracle on the same inputs."""
from __future__ import annotations
import argparse
import json
import resource
import sys
import time

import colour
import numpy as np

from filmcomputer import material,fast,spectra
from filmcomputer.photo import load,encode_srgb
from filmcomputer.types import Controls,MATERIALS
from research.library import roll,cached

EFFECTS=dict(grain=.7,halation=.7,diffusion=1.,gate_mm=36.,seed=137)
NATIVE=Controls(.33,.12,.06,.02)


def timing(fn):
    then=time.perf_counter()
    x=fn()
    return x,1000.*(time.perf_counter()-then)


def lab(image):
    return colour.XYZ_to_Lab(image@spectra.SRGB_TO_XYZ.T)


def encoded(image):
    return np.rint(encode_srgb(image)*255.).astype(np.int16)


def parity(x,m,controls,*,stride=1):
    ref,exact=timing(lambda: material.render(x,m,controls,**EFFECTS))
    candidate,accelerated=timing(lambda: fast.render(x,m,controls,**EFFECTS))
    abs_peak=0.
    counts=dict(pixels=0,different_rgb8=0,more_than_one_code=0,cube_boundary_mismatch=0)
    for y in range(0,len(x),64):
        a,b=ref[y:y+64],candidate[y:y+64]
        if not (np.isfinite(b).all() and np.isfinite(a).all()):
            raise RuntimeError('non-finite render')
        abs_peak=max(abs_peak,float(np.max(abs(a-b))))
        counts['pixels']+=a.shape[0]*a.shape[1]
        error=np.abs(encoded(a)-encoded(b)).max(axis=-1)
        counts['different_rgb8']+=int(np.count_nonzero(error))
        counts['more_than_one_code']+=int(np.count_nonzero(error>1))
        counts['cube_boundary_mismatch']+=int(np.count_nonzero(np.any(
            ((a<=0.)|(a>=1.))!=((b<=0.)|(b>=1.)),axis=-1)))
    a=lab(ref[::stride,::stride])
    b=lab(candidate[::stride,::stride])
    de=colour.delta_E(a,b,method='CIE 2000')
    mask=np.hypot(a[...,1],a[...,2])>=5.
    hue=np.degrees(np.arctan2(b[...,2],b[...,1])-np.arctan2(a[...,2],a[...,1]))
    dh=np.abs((hue[mask]+180.)%360.-180.)
    percentile=lambda v:np.percentile(v,[50.,95.,100.]).tolist() if len(v) else [0.,0.,0.]
    return dict(controls=controls.as_dict(),material=m,shape=list(x.shape),oracle_ms=exact,fast_ms=accelerated,
                peak_linear_rgb_difference=abs_peak,**counts,
                stride=stride,lab_samples=int(de.size),de00_median_p95_max=percentile(de.ravel()),
                above_1_de00=int(np.count_nonzero(de>1.)),
                hue_samples=int(dh.size),hue_deg_median_p95_max=percentile(dh),
                above_1_degree=int(np.count_nonzero(dh>1.)))


def sliders(entry):
    x=load(entry['path'],edge=1440,expected=entry['sha256']).rgb
    d={}
    for m in MATERIALS:
        fast.render(x,m,**EFFECTS)
        records=[]
        for j,e in enumerate(np.linspace(-.8,.8,17)):
            ctrl=Controls(e,.4*e if m=='negative' else 0.,.2*e,-.1*e)
            _,ms=timing(lambda:fast.render(x,m,ctrl,**EFFECTS))
            records.append(ms)
        d[m]=dict(shape=list(x.shape),n=len(records),p50_p95_max_ms=np.percentile(records,[50,95,100]).tolist())
    return d


def run(native):
    fields=dict(effects=EFFECTS,reference={m:material.fingerprint(m) for m in MATERIALS},
                compiled={m:fast.fingerprint(m) for m in MATERIALS})
    scenes=roll()
    for m in MATERIALS:
        fast.render(np.ones((24,36,3))*.18,m,NATIVE,**EFFECTS)
    if native:
        entry=scenes['p13']
        photo,ms=timing(lambda:load(entry['path'],edge=0,expected=entry['sha256']))
        r=parity(photo.rgb,'negative',NATIVE,stride=6)
        rss=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
        return dict(**fields,source=entry['sha256'],scene='p13',decode_ms=ms,
                    paired_process_rss_mib=rss/(1024**2 if sys.platform=='darwin' else 1024),
                    result=r)
    pilots=[r for r in scenes.values() if r['pilot']]
    assert len(pilots)==12
    records=[]
    for j,entry in enumerate(pilots):
        x=cached(entry,edge=960).rgb
        t=(-1.,-.5,0.,.5,1.)[j%5]
        for m in MATERIALS:
            controls=Controls(t,t*.55 if m=='negative' else 0.,.23*t,-.13*t)
            r=parity(x,m,controls)
            records.append(dict(scene=entry['id'],source=entry['sha256'],**r))
        print('checked',entry['id'],file=sys.stderr,flush=True)
    return dict(**fields,records=records,slider=sliders(scenes['p05']))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--native',action='store_true')
    print(json.dumps(run(parser.parse_args().native),indent=2))
