"""Check project evidence against the local builds and the saved, immutable input hashes."""
import csv
import json
from pathlib import Path
from PIL import Image
from filmcomputer import fast,material
from filmcomputer.darkroom import Recipe
from filmcomputer.photo import sha256
from filmcomputer.types import MATERIALS
from research.library import HOME,roll

def read(path):
    return json.loads((HOME/path).read_text())

def verify():
    diagnostics=read('results/diagnostics.json')
    stability=read('results/stability.json')
    versions=diagnostics['versions']
    assert versions==stability['versions']
    for name in versions:
        if name.endswith('.py'):
            assert sha256(HOME/'filmcomputer'/name)==versions[name],name
    reference={m:material.fingerprint(m) for m in MATERIALS}
    compiled={m:fast.fingerprint(m) for m in MATERIALS}
    assert reference==read('research/material-checks.json')['fingerprints']
    assert all(versions[k]==v for k,v in reference.items())
    for name in ('fast-native','fast-checks'):
        report=read('research/'+name+'.json')
        assert reference==report['reference'] and compiled==report['compiled']
    cases=roll()
    assert len(report['records'])==48
    assert all(r['source']==cases[r['scene']]['sha256'] for r in report['records'])
    checked={r['id']:r for r in diagnostics['records']}
    assert set(checked)==set(cases) and len(checked)==60
    for name,entry in cases.items():
        assert sha256(entry['path'])==entry['sha256']==checked[name]['source_sha256']
    with (HOME/'results/decisions.csv').open() as f:
        rows=list(csv.DictReader(f))
    assert len(rows)==540
    assert len({(r['scene'],r['material'],r['variant']) for r in rows})==len(rows)
    for r in rows:
        condition=checked[r['scene']]['materials'][r['material']][r['variant']]
        assert r['status']==condition['status'] and r['reason']==condition['reason']
    credits=read('results/credits.json')
    assert {r['id'] for r in credits}=={k for k,v in cases.items() if v['credit']}
    proof=HOME/'results/study'
    for r in credits:
        for name in ('A','B','C','D','reversal','original'):
            with Image.open(proof/r['id']/(name+'.jpg')) as im:
                im.load()
                assert max(im.size)==720 and im.mode=='RGB'
    for name in ('Materials','Prints','Test-strips'):
        with Image.open(HOME/'results'/(name+'.jpg')) as im:im.load()
    portrait=HOME/'results/sample/Portrait.png'
    sample=read('results/sample/Portrait.png.film.json')
    saved=Recipe.parse(sample)
    parity=read('results/parity.json')
    assert saved.source==cases['p02']['sha256']==parity['source_sha256']
    assert sha256(portrait)==sample['export']['sha256']==parity['export_sha256']
    assert parity['max_error']==0 and parity['identical_replay'] and parity['original_unchanged']
    assert parity['settled_preview_vs_native_downsample']['p95']<1.
    assert read('results/desktop.json')['replay_matches']
    study=read('phase0a/private/verification.json')
    assert study['uniqueRGB16Proofs']==240 and study['raws']==12
    assert len(list((HOME/'phase0a/Review/images').glob('*.png')))==240
    print(f"Verified 4 materials, {len(cases)} RAW hashes, {len(rows)} decisions, {len(credits)*6} proofs, "
          "the native sample and replay, plus the Phase 0A inventory.")

if __name__=='__main__':verify()
