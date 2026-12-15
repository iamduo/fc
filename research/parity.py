"""End-to-end verification through the same long-lived worker used by the desktop editor."""
import json
from pathlib import Path
import subprocess
import tempfile
import time
import numpy as np
import OpenImageIO as oiio
from filmcomputer.darkroom import Settings,freeze
from filmcomputer.photo import sha256, resize, encode_srgb, decode_srgb
from research.library import HOME,roll

def read(path):
    a=oiio.ImageBuf(str(path))
    assert a.spec().format==oiio.UINT16
    return a.get_pixels(oiio.UINT16)

def measure():
    target=roll()['p02']
    src=Path(target['path'])
    version=sha256(src)
    results={}
    with tempfile.TemporaryDirectory() as tmp:
        # Native proof and file export are evaluated independently from the same frozen settings.
        worker=subprocess.Popen(['bash',str(HOME/'native/worker.sh')],text=True,
                           stdout=subprocess.PIPE,stdin=subprocess.PIPE)
        def execute(mode,**kwargs):
            req={'source':str(src),'mode':mode,'settings':{},**kwargs}
            worker.stdin.write(freeze(req)+'\n')
            worker.stdin.flush()
            res=json.loads(worker.stdout.readline())
            assert res['ok'],res.get('error')
            print(mode,res['seconds'],flush=True)
            results[('settled' if kwargs.get('settled') else mode)+'_seconds']=res['seconds']
            return res
        try:
            current=execute('current')
            preview=read(current['paths'][0]).copy()
            pairs=execute('compare')
            assert len(pairs['paths'])==4
            refreshed=execute('current',settled=True,linear_surface=True)
            assert refreshed['settled'] and refreshed['resolved']==current['resolved']
            sw,sh=refreshed['surface_sizes'][0]
            rgba=np.fromfile(refreshed['paths'][0],dtype='<u2').reshape(sh,sw,4)
            settled=encode_srgb(rgba[:,:,:3].astype('f')/65535)
            warm=execute('current',settled=True,linear_surface=True)
            results['first_settled_seconds']=refreshed['seconds']
            assert np.array_equal(rgba.ravel(),np.fromfile(warm['paths'][0],dtype='<u2'))
            detail=execute('detail',point=[.51,.18])
            region=read(detail['paths'][0])
            dest=Path(tmp)/'proof.png'
            final=execute('export',target=str(dest))
            b=read(dest)
            h,w=b.shape[:2]
            x,y=round(.51*w)-512,round(.18*h)-384
            assert current['resolved']==final['resolved']==detail['resolved']
            diff=np.abs(b[y:y+768,x:x+1024].astype('i4')-region)
            results.update(native_shape=[w,h],sampled_channels=int(diff.size),
                           max_error=int(diff.max()),unequal_channels=int((diff>0).sum()))
            assert not np.any(diff)
            # Fit comparison includes demosaiced proxy resampling, working-size
            # optics, and scaled grain. Independent of the exact native crop test.
            import colour
            linear=np.empty_like(b,dtype='f')
            for i in range(0,h,128):
                linear[i:i+128]=decode_srgb(b[i:i+128].astype('f')/65535)
            ref=encode_srgb(resize(linear,max(preview.shape[:2])))
            del linear
            def lab(a):
                return colour.XYZ_to_Lab(colour.sRGB_to_XYZ(a))
            errors=colour.delta_E(lab(preview.astype('f')/65535),lab(ref),method='CIE 2000')
            results['working_preview_vs_native_downsample']={
                'pixels':int(errors.size),'size':list(preview.shape[:2]),
                'median':float(np.median(errors)),'p95':float(np.percentile(errors,95)),
                'max':float(np.max(errors)), 'fraction_over_1':float(np.mean(errors>1))}
            print(results['working_preview_vs_native_downsample'],flush=True)
            error=colour.delta_E(lab(settled),lab(ref),method='CIE 2000')
            results['settled_preview_vs_native_downsample']={
                'pixels':int(error.size),'size':list(settled.shape[:2]),
                'median':float(np.median(error)),'p95':float(np.percentile(error,95)),
                'max':float(np.max(error)), 'fraction_over_1':float(np.mean(error>1))}
            print(results['settled_preview_vs_native_downsample'],flush=True)
            assert np.percentile(error,95)<1
            before=sha256(dest)
            assert before==final['export']['sha256']
            restored=execute('load',recipe=str(dest)+'.film.json')
            assert current['resolved']==restored['resolved'] and current['settings']==restored['settings']
            again=Path(tmp)/'second.png'
            results['first_export_seconds']=results['export_seconds']
            replay=execute('export',target=str(again))

            assert sha256(again)==before and sha256(src)==version
            results.update(identical_replay=True,original_unchanged=True,source_sha256=version,
                           export_sha256=before,decision=current['decision']['status'])
        finally:
            worker.stdin.close()
            worker.wait(timeout=30)
    (HOME/'results/parity.json').write_text(json.dumps(results,indent=2)+'\n')
    print(results)

if __name__=='__main__':measure()
