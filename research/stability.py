"""Diagnostic of decision sensitivity on the 12 established development RAWs.

Run after research.evaluate. Never reads study votes or changes acceptance criteria.
"""
from __future__ import annotations

import dataclasses
from concurrent.futures import ProcessPoolExecutor
import os
import json

import numpy as np

from filmcomputer.assistant import _Plan, _bands, _ciel, recommend
from filmcomputer.darkroom import Finish
from filmcomputer.material import render, forward, fingerprint
from filmcomputer.photo import sha256
from filmcomputer.scene import analyze, _reduce
from filmcomputer.types import Controls
from research.library import HOME, roll, cached

MATERIAL = 'negative'
OUT = HOME/'results'


def readings(scene, paper):
    """Remeasure the same fixed incident regions, after spatial image formation."""
    # Keep the original scene masks and source EV rank. Replace only the
    # pixels read through those masks with area samples from the finished print.
    image = dataclasses.replace(scene,proxy=_reduce(paper))
    plan = _Plan(image, MATERIAL, 'auto', True, (), Controls())
    L = _ciel(plan.points@np.array([.2126729,.7151522,.0721750]))
    result = {'subjects':[]}
    for region in plan.regions:
        lo,mid,hi = _bands(L[region.indices])
        result['subjects'].append({'L':mid,'separation':hi-lo})
    for indices,sign,_,_ in plan.tails:
        lo,mid,hi = _bands(L[indices])
        zone = 'shadow' if sign<0 else 'highlight'
        result[zone] = {'L':lo if sign<0 else hi,'separation':hi-lo}
    return result


def assess(entry, recorded):
    photo = cached(entry)
    rgb = photo.rgb
    scene = analyze(rgb)
    initial = recommend(scene,MATERIAL)
    check = recorded['materials'][MATERIAL]['hybrid']
    if initial.status != check['status'] or initial.delta.as_dict()!=check['delta']:
        raise ValueError('The frozen comparison changed. Rerun research.evaluate before this audit.')
    result = dict(id=entry['id'],status=initial.status,delta=initial.delta.as_dict(),
                  source=scene.source,changes=[])
    # Freeze the input when measuring the visible effect of a decision
    # change, then separately measure the change including the perturbation.
    checks = np.array(rgb[2::6,2::6],dtype=np.float64)
    def lightness(input_,controls):
        out = forward(input_,MATERIAL,controls)
        return _ciel(out@np.array([.2126729,.7151522,.0721750]))
    ref = lightness(checks,initial.delta)
    for offset in (-.05,.05,-.10,.10):
        # Perturb AFTER the once-only meter so this is a real change in
        # placement, not a test in which normalization cancels the perturbation.
        other = analyze(rgb*np.float32(2.**offset))
        trial = recommend(other,MATERIAL)
        before = np.array(initial.delta.vector())
        after = np.array(trial.delta.vector())
        matched = lightness(checks,trial.delta)
        delivered = lightness(checks*(2.**offset),trial.delta)
        result['changes'].append(dict(input_ev=offset,status=trial.status,source=other.source,
                                      p95_decision_L=float(np.percentile(abs(ref-matched),95)),
                                      p95_total_L=float(np.percentile(abs(ref-delivered),95)),
                                      decision_toggle=(trial.status=='apply')!=(initial.status=='apply'),
                                      control_shift=Controls(*(after-before)).as_dict()))
    if initial.status=='apply':
        # Common random numbers on each arm. A second seed challenges the
        # transfer measurement without changing the candidate or masks.
        plan = _Plan(scene,MATERIAL,'auto',True,(),Controls())
        result['spatial_checks'] = []
        for seed in (137,2381):
            finish = dataclasses.asdict(Finish(seed=seed))
            before = readings(scene,render(rgb,MATERIAL,Controls(),**finish))
            after = readings(scene,render(rgb,MATERIAL,initial.delta,**finish))
            result['spatial_checks'].append(dict(seed=seed,before=before,after=after,
                   warning=plan.guard(before,after),
                   shift=after['subjects'][0]['L']-before['subjects'][0]['L']))
        result['pointwise_shift'] = check['after']['subjects'][0]['L']-check['before']['subjects'][0]['L']
    return result


def audit():
    roll_data = roll()
    records = json.loads((OUT/'diagnostics.json').read_text())
    for key in ('assistant.py','scene.py','faces.py','photo.py',MATERIAL):
        current = fingerprint(key) if key==MATERIAL else sha256(HOME/'filmcomputer'/key)
        if current!=records['versions'][key]:
            raise ValueError(f'{key} changed. Rerun research.evaluate before this audit.')
    pilot = [r for r in records['records'] if r['pilot']]
    with ProcessPoolExecutor(max_workers=int(os.environ.get('FC_WORKERS','3'))) as pool:
        data = list(pool.map(assess,[roll_data[r['id']] for r in pilot],pilot))
    if len(data)!=12:
        raise ValueError('Expected all 12 pilot photographs')
    def summarize(step):
        changes = [(r,q) for r in data for q in r['changes'] if abs(q['input_ev'])==step]
        return dict(step_ev=step,
                    perturbations=len(changes),
                    status_changes=sum(r['status']!=q['status'] for r,q in changes),
                    intervention_changes=sum(q['decision_toggle'] for _,q in changes),
                    subject_source_changes=sum(r['source']!=q['source'] for r,q in changes),
                    max_p95_decision_L=maximum(q['p95_decision_L'] for _,q in changes),
                    max_p95_total_L=maximum(q['p95_total_L'] for _,q in changes),
                    max_absolute_control_change={k:maximum(abs(q['control_shift'][k]) for _,q in changes)
                                                 for k in Controls().as_dict()})
    paired = [(r,q) for r in data for q in r.get('spatial_checks',[])]
    def maximum(values):
        return max(values,default=None)
    summary = dict(photographs=len(data),
                   **summarize(.05),wider_sweep=summarize(.10),
                   changed_photographs=len(paired)//2,
                   spatial_pairs=len(paired),
                   spatial_warnings=sum(bool(q['warning']) for _,q in paired),
                   max_subject_shift_error_L=maximum(abs(q['shift']-r['pointwise_shift']) for r,q in paired),
                   max_seed_shift_error_L=maximum(abs(r['spatial_checks'][0]['shift']-r['spatial_checks'][1]['shift'])
                                                   for r in data if 'spatial_checks' in r))
    report = dict(versions=records['versions'],material=MATERIAL,long_edge=960,summary=summary,records=data)
    (OUT/'stability.json').write_text(json.dumps(report,indent=2,allow_nan=False)+'\n')
    print(json.dumps(summary,indent=2))


if __name__ == '__main__':
    audit()
