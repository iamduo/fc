"""Blind-free engineering evaluation, for diagnosis only. No preference labels."""
import concurrent.futures
import csv
import json
import os
from pathlib import Path
import statistics
import time
from collections import Counter

import numpy as np

from filmcomputer.types import Controls, MATERIALS
from filmcomputer.darkroom import Darkroom, Settings, freeze
from filmcomputer.assistant import recommend
from filmcomputer.material import forward, fingerprint
from filmcomputer.photo import resize, write_image, REC709_Y, sha256
from filmcomputer.faces import backend
from research.library import roll, cached, HOME

ROOT=HOME/'results'
OUT=ROOT/'study'
VARIANTS={'hybrid':{},'grid':{'method':'grid'},'gradient':{'method':'gradient'},
          'shared':{'stock_aware':False},'no_faces':{'semantics':False},
          'one_spectrum':{'uncertainty':False}}
def lightness(rgb):
    y=rgb@REC709_Y
    return np.where(y>.008856,116*np.cbrt(y)-16,903.3*y)

def evaluate(entry):
    code=entry['id']
    photo=cached(entry)
    desk=Darkroom(photo)
    start=time.monotonic()
    scene=desk.scene(None)
    record={'id':code,'pilot':entry['pilot'],'analysis_ms':(time.monotonic()-start)*1000,
            'anchor':photo.anchor,'source_sha256':photo.digest,'scene':scene.summary(),
            'detector':backend(),'materials':{}}
    rgb=photo.rgb[2::6,2::6].astype(np.float64)
    for name in MATERIALS:
        summary={}
        base=forward(rgb,name)
        rows=VARIANTS if name=='negative' else {'hybrid':{}}
        for case,kwargs in rows.items():
            start=time.monotonic()
            rec=recommend(scene,name,**kwargs)
            dt=(time.monotonic()-start)*1000
            data=rec.as_dict()
            a=forward(rgb,name,rec.delta)
            assert np.isfinite(a).all() and 0<=a.min()<=a.max()<=1.
            if rec.status!='apply':
                assert np.array_equal(a,base) and rec.delta==Controls()
            if name!='negative':assert rec.delta.print_ev==0.
            b0,b1=lightness(base),lightness(a)
            q0=np.percentile(b0,[1,10,50,90,99])
            q1=np.percentile(b1,[1,10,50,90,99])
            data.update(ms=dt,lightness_before=q0.tolist(),lightness_after=q1.tolist(),
                        p95_change=float(np.percentile(np.abs(b1-b0),95)),
                        white_change=float(np.mean(b1>99)-np.mean(b0>99)),
                        black_change=float(np.mean(b1<1)-np.mean(b0<1)))
            summary[case]=data
        record['materials'][name]=summary
    # Recompute from fresh state and probe reproducibility.
    second=recommend(scene,'negative')
    assert second.delta.as_dict()==record['materials']['negative']['hybrid']['delta']
    assert second.status==record['materials']['negative']['hybrid']['status']
    if entry['credit'] is not None:
        folder=OUT/code
        folder.mkdir(exist_ok=True)
        layers={}
        for label,recipe in desk.comparisons(Settings()):
            if label=='D':
                assert recipe.suggested==second.delta
            key=(recipe.settings.material,recipe.final)
            if key not in layers:
                layers[key]=recipe.render(photo,edge=720)
            write_image(folder/(label+'.jpg'),layers[key])
        for name in ('reversal','original'):
            recipe=desk.resolve(Settings(material=name))
            write_image(folder/(name+'.jpg'),recipe.render(photo,edge=720))
    return record

def summarize(records):
    lines=['# Exploratory results','',
        'These are program decisions and image measurements. No human judgment is included. '
        'All 60 RAWs are development cases. Twelve also appear in Phase 0A. '
        'The inputs are 960-pixel linear proxies, with a single independent meter reading per source. '
        'Each material uses identical scene evidence.','',
        '| Material and decision rule | Changed | Held | Abstained | Median solve, ms | Median p95 absolute L* change among edits |',
        '|---|---:|---:|---:|---:|---:|']
    for m in MATERIALS:
        for v in records[0]['materials'][m]:
            group=[r['materials'][m][v] for r in records]
            counts=Counter(g['status'] for g in group)
            changed=[r['p95_change'] for r in group if r['status']=='apply']
            lines.append(f"| {m} · {v} | {counts['apply']} | {counts['hold']} | {counts['abstain']} | {statistics.median(g['ms'] for g in group):.1f} | {statistics.median(changed) if changed else 0:.2f} |")
    lines.extend(['','## What changed when one part was removed','',
        'The comparisons below use the same negative and paper. A decision changes when the status changes or at least one control shifts by more than 0.01 stop.','',
        '| Variant | Changed decisions vs hybrid | Changed intervention vs hybrid |','|---|---:|---:|'])
    for v in VARIANTS:
        if v=='hybrid':continue
        changes,interventions=0,0
        for r in records:
            group=r['materials']['negative']
            a,b=group['hybrid'],group[v]
            changes+=int(a['status']!=b['status'] or any(abs(a['delta'][k]-b['delta'][k])>.01 for k in a['delta']))
            interventions+=int((a['status']=='apply')!=(b['status']=='apply'))
        lines.append(f'| {v} | {changes} / {len(records)} | {interventions} / {len(records)} |')
    nfaces=sum(r['scene']['subject_source']=='face' for r in records)
    lines.extend(['',f'The face detector supplied the primary subject in {nfaces} photos. The detector was {", ".join(sorted(set(r["detector"] for r in records)))}. A face candidate can be wrong. No face ground truth is assumed.',
        '', 'Grid and gradient each use only one search strategy. Hybrid starts refinement from the best test strip. '
        'Shared evaluates neutral adjustments and applies them through the negative. '
        'The no_faces condition uses center weights without automatic subject masks. One_spectrum suppresses alternative spectral hypotheses. '
        'Timing includes Python overhead on this machine under concurrent load. Measurements sample output lightness independently of the solver, before spatial effects.',
        '', 'A changed decision can be better or worse. The human comparison is still open. '
        'No zero-edit acceptance, preference, severe-error rate, risk calibration or superiority claim can be inferred from these counts.',
        '', 'The local proof folder contains four conditions for each of the 51 fully credited photos plus two additional materials. '
        'A is neutral, B is negative and paper, C is assisted neutral and D is assisted negative and paper. '
        'The nine audit files without a complete local credit record contribute measurements only.'])
    (ROOT/'Results.md').write_text('\n'.join(lines)+'\n')
    with (ROOT/'decisions.csv').open('w') as f:
        writer=csv.writer(f)
        writer.writerow(['scene','phase0a','material','variant','status','reason','film_ev','paper_ev','warmth','tint','ms','p95_lightness_change','risk'])
        for r in records:
            for m,group in r['materials'].items():
                for v,c in group.items():
                    writer.writerow([r['id'],r['pilot'],m,v,c['status'],c['reason'],*[round(c['delta'][k],6) for k in ('film_ev','print_ev','warmth','tint')],round(c['ms'],2),round(c['p95_change'],3),round(c['risk'],4)])

if __name__=='__main__':
    ROOT.mkdir(exist_ok=True);OUT.mkdir(exist_ok=True)
    cases=roll()
    versions={m:fingerprint(m) for m in MATERIALS}
    versions.update({p.name:sha256(p) for p in (HOME/'filmcomputer').glob('*.py') if p.stem in ('assistant','scene','photo','faces','darkroom')})
    records=[]
    for r in cases.values():
        if sha256(r['path'])!=r['sha256']:raise ValueError('Source changed')
    with concurrent.futures.ProcessPoolExecutor(max_workers=int(os.environ.get('FC_WORKERS','3'))) as pool:
        for r in pool.map(evaluate,cases.values()):
            print(r['id'],r['materials']['negative']['hybrid']['status'],flush=True)
            records.append(r)
    (ROOT/'diagnostics.json').write_text(freeze({'versions':versions,'records':records}))
    (ROOT/'credits.json').write_text(json.dumps([{k:r[k] for k in ('title','credit','source','license','id')} for r in cases.values() if r['credit']],indent=2,ensure_ascii=False))
    summarize(records)
    print('Finished',len(records),'photos.')
