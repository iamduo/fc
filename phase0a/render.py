"""Drive an isolated spektrafilm benchmark for the Phase 0A test.
The external renderer owns image formation. Do not ship these dependencies in the app.
"""
import json,sys,hashlib,secrets,time,os
from pathlib import Path
import numpy as np
import OpenImageIO as oiio
from scipy.optimize import brentq
from spektrafilm import init_params,digest_params,Simulator
from spektrafilm.utils.autoexposure import measure_autoexposure_ev
evs=[-1,-.5,0,.5,1]
trims=[0,-.25,.25] # signed paper exposure, longer exposure gives darker prints
root=Path('private')
subjects=json.loads((root/'sources.json').read_text())
Y=np.array([.2126,.7152,.0722])
def create(slide):
    p=init_params('kodak_ektachrome_100' if slide else 'kodak_portra_400','kodak_portra_endura')
    p.debug.lut_mode=True  # Pointwise evaluation only. No output LUT is baked.
    p.io.input_color_space='ITU-R BT.2020';p.io.input_cctf_decoding=False
    p.io.output_color_space='sRGB';p.io.output_cctf_encoding=False
    p.io.scan_film=slide
    p.enlarger.print_exposure_compensation=False
    p.settings.neutral_print_filters_from_database=not slide
    p=digest_params(p)
    p.film_render.halation.active=False
    p.film_render.glare.active=False
    p.film_render.dir_couplers.diffusion_tail_um=0
    return Simulator(p)
def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
def condition(ev,pe):
    return {'ev':ev,'paperEV':pe,'id':secrets.token_hex(10)}
def calibrate():
    sim=create(False)
    def meter(e,p):
        sim.soft_update(exposure_compensation_ev=e,print_exposure=2**p)
        return sim.process(np.full((8,8,3),.18))[2,2]
    target=float(meter(0,0)@Y)
    result=[]
    for e in evs:
        pe=brentq(lambda p:float(meter(e,p)@Y)-target,-2,2,xtol=1e-10) if e else 0
        rgb=meter(e,pe);gray=float(rgb@Y)
        assert abs(gray-target)<1e-7
        result.append({'filmEV':e,'paperEV':pe,'rgb':rgb.tolist(),'Y':gray})
    print('Calibration',result,flush=True)
    prof=Path(os.environ['PYTHONPATH'])/'spektrafilm/data/profiles'
    info={'targetY':target,'calibration':result,'profiles':{x:digest(prof/(x+'.json')) for x in ('kodak_portra_400','kodak_portra_endura','kodak_ektachrome_100')}}
    for row in subjects:
        k=row['scene']
        arr=np.load('.work/linear/'+k+'.npy')
        row['meterEV']=float(measure_autoexposure_ev(arr[::4,::4],'ITU-R BT.2020',False,method='center_weighted'))
        row['decode']=json.loads(Path('.work/linear/'+k+'.json').read_text())
        row['reviewID']=secrets.token_hex(6)
        row['negative']=[[dict(**condition(d['filmEV'],d['paperEV']+t),trim=t) for t in trims] for d in result]
        row['slide']=[[condition(e,None)] for e in evs]
    info['photos']=subjects
    assert not (root/'key.json').exists(),'Use a fresh output folder for another study.'
    (root/'key.json').write_text(json.dumps(info,indent=2,ensure_ascii=False))
def batch(index,workers):
    data=json.loads((root/'key.json').read_text())
    rows=data['photos']
    sims={'negative':create(False),'slide':create(True)}
    for pos,row in enumerate(rows):
        if pos%workers!=index:continue
        k=row['scene']
        arr=np.load('.work/linear/'+k+'.npy')
        assert arr.std()>.0001 and np.isfinite(arr).all()
        h,w=arr.shape[:2]
        # Meter is fixed across the whole sheet, including the hidden control.
        for mode,it in (('negative',0),('negative',1),('negative',2),('slide',0)):
            for j in (2,0,1,3,4):
                cond=row[mode][j][it]
                path=Path('Review/images')/(cond['id']+'.png')
                rec=root/(cond['id']+'.json')
                if rec.exists() and path.exists() and digest(path)==json.loads(rec.read_text())['digest']:continue
                start=time.perf_counter()
                sim=sims[mode]
                sim.soft_update(exposure_compensation_ev=cond['ev']+row['meterEV'],print_exposure=2**(cond['paperEV'] or 0))
                result=np.empty((h,w,3),np.float32)
                for y in range(0,h,128):
                    result[y:y+128]=sim.process(np.array(arr[y:y+128],dtype=np.float64))
                assert np.isfinite(result).all() and result.std()>.00001
                spec=oiio.ImageSpec(w,h,3,oiio.UINT16)
                spec.attribute('oiio:ColorSpace','sRGB')
                spec.attribute('png:compressionLevel',2)
                out=oiio.ImageOutput.create(str(path))
                assert out.open(str(path),spec)
                code=np.where(result<=.0031308,12.92*result,1.055*np.maximum(0,result)**(1/2.4)-.055)
                assert out.write_image(np.ascontiguousarray(code,dtype=np.float32)) and out.close()
                v=result[::5,::5]@Y
                rec.write_text(json.dumps(dict(digest=digest(path),min=float(result.min()),max=float(result.max()),
                    median=float(np.median(v)),p99=float(np.percentile(v,99)),seconds=time.perf_counter()-start)))
                print(k,mode,it,j,'median %.3f, p99 %.3f, elapsed %.2fs'%(np.median(v),np.percentile(v,99),time.perf_counter()-start),flush=True)
if __name__=='__main__':
    if sys.argv[1]=='setup':calibrate()
    else:batch(int(sys.argv[1]),int(sys.argv[2]))
