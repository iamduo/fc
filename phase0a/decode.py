"""Decode test inputs with LibRaw before the film model, without display rendering."""
import json, hashlib, rawpy
import numpy as np
import OpenImageIO as oiio
from pathlib import Path
for item in json.loads(Path('.work/inputs.json').read_text()):
    key=item['id']
    with rawpy.imread(item['path']) as raw:
        meta=dict(id=key, cameraWB=raw.camera_whitebalance, whiteLevel=raw.white_level,
                  libraw=rawpy.libraw_version,rawpy=rawpy.__version__)
        native=raw.postprocess(use_camera_wb=True,use_auto_wb=False,no_auto_bright=True,
                output_bps=16,gamma=(1,1),output_color=rawpy.ColorSpace.Rec2020,
                highlight_mode=rawpy.HighlightMode.Blend,bright=1.0,adjust_maximum_thr=0)
    h0,w0=native.shape[:2]
    scale=1440/max(h0,w0)
    h,w=round(h0*scale),round(w0*scale)
    proxy=oiio.ImageBuf(oiio.ImageSpec(w,h,3,oiio.FLOAT))
    ok=oiio.ImageBufAlgo.resize(proxy,oiio.ImageBuf(native),filtername='lanczos3')
    assert ok and not proxy.has_error,proxy.geterror()
    x=proxy.get_pixels(oiio.FLOAT)
    assert np.all(np.isfinite(x)) and np.std(x)>.0001
    yy=x@np.array([.2627,.678,.0593])
    q=np.percentile(yy,[.5,10,50,90,99,99.9])
    meta.update(w=w,h=h,nativeW=w0,nativeH=h0,Ypercentiles=q.tolist(),
                decodedAnyMaxFraction=float((native.max(axis=2)==65535).mean()))
    tmp=Path('.work/linear')/key
    np.save(str(tmp)+'.npy',x)
    tmp.with_suffix('.json').write_text(json.dumps(meta))
    print(key,w,h,q.round(4),round(meta['decodedAnyMaxFraction'],4))
    del native,x,proxy,yy
