"""Verify the private calibration, public study and saved pixels. Run with env.sh sourced."""
import json, hashlib, os
from pathlib import Path
import numpy as np
import OpenImageIO as oiio
from PIL import Image
from render import create, digest, evs, trims, Y

private = Path('private')
review = Path('Review')
images = review / 'images'
key = json.loads((private / 'key.json').read_text())
edition = (private / 'study-id.txt').read_text().strip()
script = (review / 'study.js').read_text().splitlines()
parse = lambda s: json.loads(s.split('=',1)[1].rstrip(';'))
public = parse(script[1])
assert parse(script[0]) == edition
assert hashlib.sha256(json.dumps(public,sort_keys=True).encode()).hexdigest()[:14] == edition
assert len(set(p['sha256'] for p in key['photos'])) == len(public) == 12
assert len({p['credit'] for p in key['photos']}) == 12
assert len({p['id'] for p in public}) == 12
raw = {p['id']:Path(p['path']) for p in json.loads(Path('.work/inputs.json').read_text())}
for name, sha in key['profiles'].items():
    assert digest(Path(os.environ['PYTHONPATH'])/'spektrafilm/data/profiles'/(name+'.json')) == sha
sims = {'negative':create(False),'slide':create(True)}
cal = key['calibration']
assert [t['filmEV'] for t in cal] == evs
errors = []
for t in cal:
    sim = sims['negative']
    sim.soft_update(exposure_compensation_ev=t['filmEV'], print_exposure=2**t['paperEV'])
    rgb = sim.process(np.full((8,8,3),.18))[2,2]
    errors.append(abs(float(rgb @ Y) - key['targetY']))
    assert np.allclose(rgb, t['rgb'], atol=1e-7, rtol=0)
assert max(errors) < 1e-7
assert cal[2]['paperEV'] == 0
hashes, tokens, refs = set(), set(), set()
max_error, checked, brightness_checks = 0., 0, 0
for row, visitor in zip(key['photos'],public):
    k = row['scene']
    assert digest(raw[k]) == row['sha256']
    rid = row['reviewID']
    assert visitor['id'] == rid and visitor['ref'] == rid+'.jpg'
    assert all(visitor[x]==row[x] for x in ['url','license','credit'])
    refs.add(visitor['ref'])
    with Image.open(images/visitor['ref']) as im:
        im.load()
        assert not im.getexif() and max(im.size)<=1440 and im.mode=='RGB'
    a = np.load('.work/linear/'+k+'.npy')
    h,w,_ = a.shape
    assert max(h,w)==1440 and (h,w)==(row['decode']['h'],row['decode']['w'])
    assert np.isfinite(a).all()
    # Probe both sides of every 128-row strip boundary and both image edges.
    ys = np.unique(np.r_[0,h-1,np.arange(127,h,128),np.arange(128,h,128)])
    xs = np.unique(np.r_[np.arange(0,w,47),w-1])
    probe = np.array(a[ys[:,None],xs], dtype=np.float64)
    for mode, sim in sims.items():
        hidden = row[mode][2][0]['id']
        assert visitor['check'][mode]==hashlib.sha256(hidden.encode()).hexdigest()
        assert sorted(visitor[mode]) == sorted([[x['id'] for x in group] for group in row[mode]])
        assert len(row[mode]) == 5
        for j,group in enumerate(row[mode]):
            assert len(group) == (3 if mode=='negative' else 1)
            medians=[]
            for i,cond in enumerate(group):
                token = cond['id']
                assert token not in tokens
                tokens.add(token)
                assert cond['ev']==evs[j]
                if mode=='negative':
                    assert cond['trim']==trims[i] and cond['paperEV']==cal[j]['paperEV']+trims[i]
                else:
                    assert cond['paperEV'] is None
                f = images/(token+'.png')
                meta = json.loads((private/(token+'.json')).read_text())
                assert digest(f)==meta['digest']
                hashes.add(meta['digest'])
                with Image.open(f) as im:
                    assert im.size == (w,h) and im.mode=='RGB' and 'srgb' in im.info
                    assert not im.getexif() and not (set(im.info) - {'gamma','srgb','chromaticity','exif'})
                    im.verify()
                img = oiio.ImageBuf(str(f))
                assert img.spec().format==oiio.UINT16
                v = img.get_pixels(oiio.FLOAT)
                assert not img.has_error and v.shape == a.shape
                sim.soft_update(exposure_compensation_ev=cond['ev']+row['meterEV'],print_exposure=2**(cond['paperEV'] or 0))
                expected = sim.process(probe.copy())
                code=np.where(expected<=.0031308,12.92*expected,1.055*np.maximum(0,expected)**(1/2.4)-.055)
                e = float(np.max(np.abs(np.clip(code,0,1)-v[ys[:,None],xs]))*65535)
                assert e < 2, (k,mode,j,i,e)
                max_error=max(max_error,e)
                checked += len(ys)*len(xs)
                sample=v[::5,::5]
                lin=np.where(sample<=.04045,sample/12.92,((sample+.055)/1.055)**2.4)
                medians.append(float(np.median(lin@Y)))
            if mode=='negative':
                assert medians[1]>medians[0]>medians[2], (k,j,medians)
                brightness_checks+=1
    print('Passed',k,flush=True)
assert len(hashes)==len(tokens)==240 and len(refs)==12
assert {f.name for f in images.iterdir() if not f.name.startswith('.')} == {t+'.png' for t in tokens}|refs
report=dict(edition=edition,raws=len(public),references=len(refs),uniqueRGB16Proofs=len(hashes),
            targetLinearY=key['targetY'],maxAbsoluteLinearYError=max(errors),orderedBrightnessTriplets=brightness_checks,
            sampledPixels=checked,maxErrorIn16BitCodeValues=max_error)
(private/'verification.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report,indent=2))
