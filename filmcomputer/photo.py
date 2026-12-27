"""Bounded-memory photo ingestion. The same normalized source feeds all materials."""
from __future__ import annotations

from dataclasses import dataclass
from io import BytesIO
import hashlib
import math
from pathlib import Path
import subprocess
import tempfile

import numpy as np
import OpenImageIO as oiio
from PIL import Image, ImageCms, ImageOps, UnidentifiedImageError
import rawpy
from . import camera_exposure, camera_profile, fast_ops, fast_raw

Image.MAX_IMAGE_PIXELS = 200_000_000

INPUT_VERSION='libraw-blend-2020-v1'
REC709_TO_2020=np.array([[.6274039,.3292830,.0433131],
                         [.0690973,.9195404,.0113623],
                         [.0163914,.0880133,.8955953]],dtype='f')
REC2020_Y=np.array([.2627,.6780,.0593],dtype='f')
REC709_Y=np.array([.2126,.7152,.0722],dtype='f')
_XYZ_D65_TO_REC2020=np.array([[1.7166511880,-0.3556707838,-0.2533662814],
                              [-0.6666843518,1.6164812366,0.0157685458],
                              [0.0176398574,-0.0427706133,0.9421031212]],dtype=float)
_XYZ_D65=np.array([0.95047,1.0,1.08883],dtype=float)
RAWS=set('arw cr2 cr3 crw dng erf fff iiQ mef mos mrw nef nrw orf pef raf raw rw2 rwl sr2 srf srw x3f 3fr'.lower().split())

def _scene_wb_ratio_from(M, cw, dw):
    M=np.asarray(M,dtype=float)
    cw=np.asarray(cw,dtype=float)
    dw=np.asarray(dw,dtype=float)
    if np.any(cw<=0) or np.any(dw<=0) or abs(float(np.linalg.det(M)))<1e-12:
        return None
    inv_m=np.linalg.inv(M)
    row_sum=inv_m @ np.ones(3)
    if np.any(np.abs(row_sum)<1e-12):
        return None
    inv_norm=inv_m / row_sum[:,None] * _XYZ_D65[:,None]
    r=_XYZ_D65_TO_REC2020 @ (inv_norm @ (dw / cw))
    if not np.isfinite(r).all():
        return None
    r=np.maximum(r,0.0)
    y=float(r[0]*0.2627+r[1]*0.6780+r[2]*0.0593)
    if y<=1e-12:
        return None
    r=np.clip(r / y,0.05,10.0)
    return [round(float(v),6) for v in r]

def _scene_wb_ratio(raw):
    """Estimate Rec.2020 ratio (daylight-decoded / camera-WB-decoded) for a neutral scene gray."""
    return _scene_wb_ratio_from(raw.rgb_xyz_matrix[:3,:3], raw.camera_whitebalance[:3], raw.daylight_whitebalance[:3])
def sha256(path):
    h=hashlib.sha256()
    with open(path,'rb') as f:
        for chunk in iter(lambda:f.read(1<<20),b''): h.update(chunk)
    return h.hexdigest()

def meter_ev(rgb):
    """Measure an independent, robust normal exposure once per RAW before any material.

    Estimate diffuse exposure from a trimmed center-weighted arithmetic mean. Limit
    the effect of small specular sources. Bound the response to both black frames
    and long tails, without dividing a whole image by its brightest pixel.
    """
    a=np.asarray(rgb)
    step=max(1,round(max(a.shape[:2])/512))
    y=np.maximum(a[::step,::step] @ REC2020_Y,0.)
    if not np.isfinite(y).all(): raise ValueError('Meter received non-finite luminance')
    upper=float(np.percentile(y,99.5))
    if upper<1e-5:return 0.
    h,w=y.shape
    xx=(np.arange(w)+.5)/w-.5
    yy=(np.arange(h)+.5)/h-.5
    weight=.3+.7*np.exp(-6*(xx[None,:]**2+yy[:,None]**2))
    avg=float(np.average(np.minimum(y,upper),weights=weight))
    ev=math.log2(.16/max(avg,.00001))
    # A scene may retain many stops of highlight latitude. Preserve dark surroundings.
    guard=math.log2(3.4/upper)
    return float(np.clip(min(ev,guard),-2.,6.))

def resize(a,long_edge,*,exact_oiio=False):
    h,w=a.shape[:2]
    if not long_edge or max(h,w)<=long_edge:
        if a.dtype==np.uint16: return np.multiply(a,np.float32(1/65535),dtype=np.float32)
        return np.asarray(a,dtype=np.float32)
    scale=long_edge/max(h,w)
    dst_w,dst_h=max(1,round(w*scale)),max(1,round(h*scale))
    if not exact_oiio:
        fast=fast_raw.resize_lanczos3(a,dst_w,dst_h)
        if fast is not None: return fast
    dst=oiio.ImageBuf(oiio.ImageSpec(dst_w,dst_h,3,oiio.FLOAT))
    if not oiio.ImageBufAlgo.resize(dst,oiio.ImageBuf(np.ascontiguousarray(a)),filtername='lanczos3'):
        raise RuntimeError(dst.geterror() or 'Failed to scale photo')
    return dst.get_pixels(oiio.FLOAT)

def decode_srgb(x):
    return np.where(x<=.04045,x/12.92,((x+.055)/1.055)**2.4)

def encode_srgb(x):
    x=np.clip(x,0,1)
    return np.where(x<=.0031308,12.92*x,1.055*x**(1/2.4)-.055)

def _rendered(path):
    # Color-manage before inverting the neutral finish. This conversion is for
    # display-derived SDR images only. Never represent it as recovered RAW.
    try:
        im=Image.open(path)
    except UnidentifiedImageError:
        if path.suffix.lower() not in ('.heic','.heif'):raise
        with tempfile.TemporaryDirectory() as tmp:
            t=Path(tmp)/'raster.png'
            subprocess.run(['/usr/bin/sips','-s','format','png',str(path),'--out',str(t)],
                capture_output=True,check=True)
            im=Image.open(t)
            im.load()
    with im:
        icc=im.info.get('icc_profile')
        im=ImageOps.exif_transpose(im)
        if 'A' in im.getbands() or 'transparency' in im.info:
            bg=Image.new('RGBA',im.size,(255,255,255,255))
            bg.alpha_composite(im.convert('RGBA'))
            im=bg.convert('RGB')
        a=None
        # Preserve genuine 16-bit sRGB where no ICC conversion is needed.
        if path.suffix.lower() in ('.png','.tif','.tiff') and im.mode=='RGB':
            srgb=not icc or 'srgb' in ImageCms.getProfileDescription(
                 ImageCms.ImageCmsProfile(BytesIO(icc))).lower()
            src=oiio.ImageBuf(str(path))
            spec=src.spec()
            if (srgb and spec.format==oiio.UINT16 and spec.nchannels==3 and
                    spec.get_int_attribute('Orientation',1)==1 and (spec.width,spec.height)==im.size):
                a=src.get_pixels(oiio.UINT16)
                if src.has_error:raise ValueError(src.geterror())
        if icc and a is None:
            im=ImageCms.profileToProfile(im,ImageCms.ImageCmsProfile(BytesIO(icc)),
                      ImageCms.createProfile('sRGB'),outputMode='RGB')
        if a is None:a=np.asarray(im.convert('RGB'))
    h,w=a.shape[:2]
    out=np.empty((h,w,3),'f')
    maximum=np.iinfo(a.dtype).max
    for start in range(0,h,256):
        sl=slice(start,start+256)
        lin=decode_srgb(a[sl].astype('f')/maximum)
        y=lin@REC709_Y
        # Conservative analytic inverse of the neutral shoulder. Bound expansion
        # near display white. The source does not establish actual highlight energy.
        scale=np.where(y>.18, (.18+(y-.18)*.82/np.maximum(1-y,.14))/np.maximum(y,1e-6),1.)
        out[sl]=(lin @ REC709_TO_2020.T)*scale[...,None]
    return out,dict(profile='ICC to sRGB' if icc else 'sRGB assumed',latitude='display-limited',
                    decoder='OIIO 16-bit sRGB' if maximum==65535 else 'Pillow SDR',source_peak_fraction=float(np.mean(a.max(axis=2)==maximum)))

@dataclass(frozen=True)
class Photo:
    path: Path
    digest: str
    rgb: np.ndarray
    info: dict
    anchor: float

    def summary(self):
        return {**self.info,'name':self.path.name,'sha256':self.digest,'anchor_ev':self.anchor,
                'width':self.rgb.shape[1],'height':self.rgb.shape[0],'version':INPUT_VERSION}

def load(path, *, edge=1440, anchor=None, expected=None, with_native=False, wide_tiff=True,
         one_light=False, daylight_gate=None, auto_exposure=False, raw_exposure='camera',
         raw_profile_version=camera_exposure.CURRENT_VERSION):
    """Apply one input transform. Auto and Linear RAW bypass the camera profile."""
    if raw_exposure not in ('camera', 'linear'):raise ValueError('Unknown RAW exposure mode')
    camera_exposure.validate_version(raw_profile_version)
    path=Path(path).expanduser().resolve(strict=True)
    if not path.is_file():raise ValueError('Choose a photo file')
    if edge<0:raise ValueError('The pixel limit must be non-negative')
    digest=sha256(path)
    if expected and digest!=expected:raise ValueError('Recipe belongs to a different source photo')
    use_daylight=bool(one_light) if daylight_gate is None else bool(daylight_gate or one_light)
    if path.suffix.lower()[1:] in RAWS:
        curve_flag=False
        if not auto_exposure and raw_exposure=='camera':
            gain, curve_flag=camera_exposure.resolve(path,raw_profile_version)
            if anchor is None:anchor=gain
            if curve_flag and anchor!=0:raise ValueError('Camera tone profile requires a zero EV anchor')
        # Fast GCD-parallel LibRaw 0.22.2 path (bit-identical native output to rawpy).
        # When expected is given alongside edge > 0 (e.g. historical visual-log pins),
        # keep exact OIIO resize on the overview while still accelerating the RAW decode.
        exact_overview = bool(expected and edge > 0)
        decoded = fast_raw.decode_raw(
            path,
            use_daylight=use_daylight,
            want_meter_sample=bool(auto_exposure and anchor is None),
            apply_curve=bool(curve_flag),
            curve=camera_profile.CURVE if curve_flag else (0.0, 0.0),
            edge=0 if exact_overview else edge,
            want_native=bool(with_native or exact_overview or not edge),
        )
        if decoded is not None:
            ratio=_scene_wb_ratio_from(decoded['rgb_xyz'],decoded['camera_wb'][:3],decoded['daylight_wb'][:3])
            info=dict(profile='daylight WB to linear Rec.2020' if use_daylight else 'camera WB to linear Rec.2020',latitude='raw',
                 camera_wb=decoded['camera_wb'],white_level=decoded['white_level'],
                 source_peak_fraction=decoded['source_peak_fraction'],
                 decoder=f'rawpy {rawpy.__version__} / LibRaw '+'.'.join(map(str,rawpy.libraw_version)))
            if one_light:info['one_light']=True
            if use_daylight:
                info['daylight_gate']=True
                if ratio is not None:info['scene_wb']=ratio
            if curve_flag:info['camera_curve']=True
            if auto_exposure and anchor is None:
                anchor=meter_ev(decoded['meter'])
            elif not auto_exposure and raw_exposure=='linear' and anchor:
                auto_exposure=True
            info.update(raw_exposure=raw_exposure, auto_exposure=auto_exposure,
                        raw_profile_version=raw_profile_version,
                        native_width=decoded['width'],native_height=decoded['height'])
            if anchor is None:anchor=0.
            if not math.isfinite(anchor) or not -8<=anchor<=8:raise ValueError('Invalid input anchor')
            scale_ev=np.float32(2.**anchor)
            def _finalize(arr, check_finite=False):
                if anchor: arr*=scale_ev
                if check_finite and not np.isfinite(arr).all(): raise ValueError('Invalid decoded pixels')
                arr.setflags(write=False)
                return Photo(path,digest,arr,info,float(anchor))
            h,w=decoded['height'],decoded['width']
            if exact_overview:
                nat_arr=decoded['native']
                prev_arr=resize(nat_arr,edge,exact_oiio=True)
                np.maximum(prev_arr,0,out=prev_arr)
                preview=_finalize(prev_arr, check_finite=True)
                if not with_native: return preview
                return preview, preview if preview.rgb.shape[:2]==(h,w) else _finalize(nat_arr)
            if decoded['preview'] is not None:
                preview=_finalize(decoded['preview'], check_finite=True)
                if not with_native: return preview
                return preview, _finalize(decoded['native'])
            native=_finalize(decoded['native'])
            return (native, native) if with_native else native
        with rawpy.imread(str(path)) as raw:
            ratio=_scene_wb_ratio(raw)
            a=raw.postprocess(use_camera_wb=not use_daylight,use_auto_wb=False,no_auto_bright=True,adjust_maximum_thr=0,
                 gamma=(1,1),output_bps=16,output_color=rawpy.ColorSpace.Rec2020,
                 highlight_mode=rawpy.HighlightMode.Blend,bright=1.)
            sample=a[::4,::4]
            info=dict(profile='daylight WB to linear Rec.2020' if use_daylight else 'camera WB to linear Rec.2020',latitude='raw',
                 camera_wb=list(map(float,raw.camera_whitebalance)),white_level=int(raw.white_level),
                 source_peak_fraction=float(np.mean(sample.max(axis=-1)==65535)),
                 decoder=f'rawpy {rawpy.__version__} / LibRaw '+'.'.join(map(str,rawpy.libraw_version)))
            if one_light:info['one_light']=True
            if use_daylight:
                info['daylight_gate']=True
                if ratio is not None:info['scene_wb']=ratio
        del sample
        if auto_exposure:
            if anchor is None:
                step=max(1,round(max(a.shape[:2])/512))
                anchor=meter_ev(a[::step,::step].astype('f')/65535)
        elif raw_exposure=='camera':
            if curve_flag:
                a=np.multiply(a,np.float32(1/65535),dtype=np.float32)
                camera_profile.apply_inplace(a)
                info['camera_curve']=True
        elif raw_exposure=='linear' and anchor:
            # Only a metered replay can carry a nonzero anchor in Linear RAW.
            auto_exposure=True
        info.update(raw_exposure=raw_exposure, auto_exposure=auto_exposure,
                    raw_profile_version=raw_profile_version)
    else:
        if one_light:raise ValueError('One-light mode requires a RAW photograph')
        if wide_tiff and path.suffix.lower() in ('.tif','.tiff'):
            from .tiff import read
            a,info=read(path)
        else:
            a,info=_rendered(path)
    if anchor is None:anchor=0.
    if not math.isfinite(anchor) or not -8<=anchor<=8:raise ValueError('Invalid input anchor')
    h,w=a.shape[:2]
    info.update(native_width=w,native_height=h)
    def normalized(size):
        if info.get('camera_curve') and (not size or max(h,w)<=size):
            # Already normalized in-place from uint16. Avoid another full-size
            # pass and a three-channel finite-check mask on large RAWs.
            a.setflags(write=False)
            return Photo(path,digest,a,info,float(anchor))
        if a.dtype==np.uint16 and (not size or max(h,w)<=size):
            rgb=np.multiply(a,np.float32(1/65535),dtype=np.float32)
            rgb*=np.float32(2.**anchor)
            rgb.setflags(write=False)
            return Photo(path,digest,rgb,info,float(anchor))
        rgb=resize(a,size)
        np.maximum(rgb,0,out=rgb)
        rgb*=np.float32(2.**anchor)
        if not np.isfinite(rgb).all(): raise ValueError('Invalid decoded pixels')
        rgb.setflags(write=False)
        return Photo(path,digest,rgb,info,float(anchor))
    preview=normalized(edge)
    if not with_native:return preview
    return preview,preview if preview.rgb.shape[:2]==(h,w) else normalized(0)

def write_image(path,rgb):
    """Quantize only after the single display transform. Inputs are linear sRGB."""
    path=Path(path)
    if path.suffix.lower() not in ('.png','.tif','.tiff','.jpg','.jpeg'):
        raise ValueError('Output must be a PNG, TIFF or JPEG')
    jpg=path.suffix.lower() in ('.jpg','.jpeg')
    h,w=rgb.shape[:2]
    if path.suffix.lower()!='.png':
        icc=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
        if jpg:
            raster=fast_ops.encode_srgb_u8(rgb)
            if raster is None:
                raster=np.empty((h,w,3),dtype='u1')
                for start in range(0,h,128):
                    sl=slice(start,start+128)
                    chunk=rgb[sl]
                    if not np.isfinite(chunk).all():raise ValueError('Output contains non-finite pixels')
                    raster[sl]=np.rint(encode_srgb(chunk)*255).astype('uint8')
            Image.fromarray(raster).save(path,quality=96,subsampling=0,icc_profile=icc)
        else:
            if fast_ops.write_tiff16(path,rgb,icc):
                return
            import tifffile
            # Stream strips to bound working memory at native resolution.
            def strips():
                for start in range(0,h,64):
                    chunk=rgb[slice(start,start+64)]
                    if not np.isfinite(chunk).all():raise ValueError('Output contains non-finite pixels')
                    yield np.rint(encode_srgb(chunk)*65535).astype('uint16').tobytes()
            tifffile.imwrite(path,strips(),shape=(h,w,3),dtype='uint16',rowsperstrip=64,
                              photometric='rgb',iccprofile=icc,metadata=None)
        return
    if fast_ops.write_png16(path,rgb,level=3):
        return
    spec=oiio.ImageSpec(w,h,3,oiio.UINT16)
    spec.attribute('oiio:ColorSpace','sRGB')
    spec.attribute('png:compressionLevel',3)
    out=oiio.ImageOutput.create(str(path))
    if not out or not out.open(str(path),spec):raise OSError(f'Cannot create {path.name}')
    try:
        for start in range(0,h,128):
            end=min(start+128,h)
            pixels=rgb[start:end]
            if not np.isfinite(pixels).all():raise ValueError('Output contains non-finite pixels')
            code=np.ascontiguousarray(encode_srgb(pixels),dtype='f')
            if not out.write_scanlines(start,end,0,code):
                raise OSError(out.geterror())
    finally:
        if not out.close():raise OSError(out.geterror())
