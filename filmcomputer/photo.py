"""Bounded-memory photo ingestion. The same normalized source feeds all materials."""
from __future__ import annotations

from dataclasses import dataclass
from io import BytesIO
from functools import lru_cache
import ctypes as C
import hashlib
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import numpy as np
import OpenImageIO as oiio
from PIL import Image, ImageCms, ImageOps, UnidentifiedImageError
import rawpy
from . import bayer_chroma_clean, camera_exposure, camera_profile, lens_shading, partial_highlight, raw_color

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

def _scene_wb_ratio(raw):
    """Estimate Rec.2020 ratio (daylight-decoded / camera-WB-decoded) for a neutral scene gray."""
    M=np.asarray(raw.rgb_xyz_matrix[:3,:3],dtype=float)
    cw=np.asarray(raw.camera_whitebalance[:3],dtype=float)
    dw=np.asarray(raw.daylight_whitebalance[:3],dtype=float)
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

def resize(a,long_edge):
    h,w=a.shape[:2]
    if not long_edge or max(h,w)<=long_edge:
        if a.dtype==np.uint16: return np.multiply(a,np.float32(1/65535),dtype=np.float32)
        return np.asarray(a,dtype=np.float32)
    scale=long_edge/max(h,w)
    dst=oiio.ImageBuf(oiio.ImageSpec(max(1,round(w*scale)),max(1,round(h*scale)),3,oiio.FLOAT))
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
         raw_profile_version=camera_exposure.CURRENT_VERSION, highlight_variant=None,
         highlight_recovery=False, bayer_chroma_clean_enabled=None, raw_noise_version=None,
         raw_bradford=True, lens_shading_strength=0.0, lens_shading_model=None):
    """Apply one input transform. Auto and Linear RAW bypass the camera profile."""
    if raw_exposure not in ('camera', 'linear'):raise ValueError('Unknown RAW exposure mode')
    camera_exposure.validate_version(raw_profile_version)
    # Previously callers passed a boolean to replay chroma-only cleanup.
    # Only a fresh decode with neither argument opts into the new default.
    if raw_noise_version is None:
        raw_noise_version = (bayer_chroma_clean.CURRENT_VERSION if bayer_chroma_clean_enabled is None
                             else int(bool(bayer_chroma_clean_enabled)))
    if type(raw_noise_version) is not int or raw_noise_version not in (0, 1, 2):
        raise ValueError('Unsupported RAW noise reduction version')
    if bayer_chroma_clean_enabled is not None and bool(bayer_chroma_clean_enabled) != bool(raw_noise_version):
        raise ValueError('Conflicting RAW noise reduction settings')
    path=Path(path).expanduser().resolve(strict=True)
    if not path.is_file():raise ValueError('Choose a photo file')
    if edge<0:raise ValueError('The pixel limit must be non-negative')
    digest=sha256(path)
    if expected and digest!=expected:raise ValueError('Recipe belongs to a different source photo')
    use_daylight=bool(one_light) if daylight_gate is None else bool(daylight_gate or one_light)
    if path.suffix.lower()[1:] in RAWS:
        hl_pack=None
        if highlight_variant:
            from . import variants, highlight15d
            if not variants.is_highlight_recovery(highlight_variant):
                raise ValueError('Unsupported highlight recovery version')
            hl_pack=variants.resolve(highlight_variant)[0]
        dng_info = raw_color.inspect_dng_color(path) if ((raw_bradford and not use_daylight) or lens_shading_strength > 0.0) else None
        use_bradford = bool(raw_bradford and not use_daylight and dng_info is not None and dng_info.bradford_recommended())
        with rawpy.imread(str(path)) as raw:
            ratio=_scene_wb_ratio(raw)
            user_black = raw_color.subifd_zero_black_fix(path, raw)
            if raw_noise_version:
                bayer_chroma_clean.apply_raw_inplace(raw, use_daylight=use_daylight,
                                                     version=raw_noise_version, user_black=user_black)
            hl_raw=highlight15d.capture_raw(raw) if hl_pack is not None else None
            post_kw = dict(
                use_camera_wb=not use_daylight, use_auto_wb=False, no_auto_bright=True,
                adjust_maximum_thr=0, gamma=(1,1), output_bps=16,
                highlight_mode=rawpy.HighlightMode.Blend, bright=1.,
            )
            if user_black is not None:
                post_kw['user_black'] = user_black
            if use_bradford:
                cam_u16 = raw.postprocess(output_color=rawpy.ColorSpace.raw, **post_kw)
                cam_f = np.multiply(cam_u16, np.float32(1/65535), dtype=np.float32)
                M_br = dng_info.cam_wb_to_rec2020.astype(np.float32)
                a = np.empty_like(cam_f)
                for y0 in range(0, cam_f.shape[0], 128):
                    sl = slice(y0, y0 + 128)
                    np.maximum(cam_f[sl] @ M_br.T, 0.0, out=a[sl])
                del cam_u16, cam_f
                sample_peak = float(np.mean(a[::4,::4].max(axis=-1) >= 0.9999))
            else:
                a=raw.postprocess(output_color=rawpy.ColorSpace.Rec2020, **post_kw)
                sample_peak = float(np.mean(a[::4,::4].max(axis=-1)==65535))
            info=dict(profile='daylight WB to linear Rec.2020' if use_daylight else ('DNG Bradford to linear Rec.2020' if use_bradford else 'camera WB to linear Rec.2020'),latitude='raw',
                 camera_wb=list(map(float,raw.camera_whitebalance)),white_level=int(raw.white_level),
                 source_peak_fraction=sample_peak,
                 decoder=f'rawpy {rawpy.__version__} / LibRaw '+'.'.join(map(str,rawpy.libraw_version)))
            if user_black is not None:
                info['subifd_black_level_fix'] = int(user_black)
            if dng_info is not None:
                info['scene_cct'] = round(dng_info.cct, 1)
                info['scene_duv'] = round(dng_info.duv, 5)
            if raw_bradford:
                info['raw_bradford'] = True
                info['raw_bradford_active'] = bool(use_bradford)
            if one_light:info['one_light']=True
            if use_daylight:
                info['daylight_gate']=True
                if ratio is not None:info['scene_wb']=ratio
            if raw_noise_version:
                info['bayer_chroma_clean']=True
                if raw_noise_version > 1:
                    info['raw_noise_version']=raw_noise_version
            # Meter exposure anchor on the unboosted linear RAW so switching
            # highlight recovery on or off keeps scene exposure steady.
            if auto_exposure and anchor is None:
                step=max(1,round(max(a.shape[:2])/512))
                arr_m = a[::step,::step] if a.dtype==np.float32 else a[::step,::step].astype('f')/65535
                anchor=meter_ev(arr_m)
            if hl_pack is not None:
                if a.dtype==np.uint16:
                    a=np.multiply(a,np.float32(1/65535),dtype=np.float32)
                active=highlight15d.model(hl_pack).apply_to_raw(path,hl_raw,a,use_daylight=use_daylight,gain=1.0)
                info['highlight_variant']=highlight_variant
                info['highlight_active']=bool(active)
            elif highlight_recovery:
                if a.dtype==np.uint16:
                    a=np.multiply(a,np.float32(1/65535),dtype=np.float32)
                partial_highlight.apply_raw_inplace(
                    raw, a, use_daylight=use_daylight,
                    bradford_mat=dng_info.cam_wb_to_rec2020 if use_bradford else None,
                )
                info['highlight_recovery']=True
        del hl_raw
        if lens_shading_strength > 0.0:
            info['lens_shading'] = float(lens_shading_strength)
            vig_model = lens_shading_model if lens_shading_model is not None else lens_shading.parse_dng_fix_vignette_radial(path)
            if vig_model is not None:
                if a.dtype == np.uint16:
                    a = np.multiply(a, np.float32(1/65535), dtype=np.float32)
                fnum = dng_info.fnumber if dng_info is not None else None
                a = vig_model.apply(a, strength=float(lens_shading_strength), fnumber=fnum)
                info['lens_shading_active'] = True
            else:
                info['lens_shading_active'] = False
        if auto_exposure:
            pass
        elif raw_exposure=='camera':
            gain, curve=camera_exposure.resolve(path,raw_profile_version)
            if anchor is None:anchor=gain
            if curve:
                if anchor!=0:raise ValueError('Camera tone profile requires a zero EV anchor')
                # A nonlinear profile must see native samples, before resizing.
                # Reuse the float raster for the native result.
                if a.dtype==np.uint16:
                    a=np.multiply(a,np.float32(1/65535),dtype=np.float32)
                camera_profile.apply_inplace(a)
                info['camera_curve']=True
        elif raw_exposure=='linear' and anchor:
            # Only a metered replay can carry a nonzero anchor in Linear RAW.
            auto_exposure=True
        info.update(raw_exposure=raw_exposure, auto_exposure=auto_exposure,
                    raw_profile_version=raw_profile_version)
    else:
        if highlight_variant:raise ValueError('15D highlight recovery requires a RAW photograph')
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
        if a.dtype==np.float32 and (not size or max(h,w)<=size):
            rgb=a if (not with_native and anchor==0.) else a.copy()
            np.maximum(rgb,0,out=rgb)
            if anchor!=0.:rgb*=np.float32(2.**anchor)
            if not np.isfinite(rgb).all(): raise ValueError('Invalid decoded pixels')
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

@lru_cache(maxsize=1)
def _export_io_library():
    if sys.platform != 'darwin':
        return None
    root = Path(__file__).resolve().parents[1]
    source = root / 'native/iPad/Core/ExportIO.mm'
    if not source.is_file():
        return None
    digest = hashlib.sha256(source.read_bytes()).hexdigest()[:20]
    directory = root / '.work/kernels'
    directory.mkdir(exist_ok=True, parents=True)
    target = directory / f'exportio-{digest}.dylib'
    if not target.exists():
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            build = Path(tmp) / 'exportio.dylib'
            subprocess.run(['clang++', '-std=c++17', '-O3', '-fobjc-arc', '-dynamiclib', str(source),
                            '-framework', 'Foundation', '-framework', 'ImageIO',
                            '-framework', 'CoreGraphics', '-o', str(build)], check=True)
            os.replace(build, target)
    lib = C.CDLL(str(target))
    lib.fc_source_has_metadata.argtypes = [C.c_char_p]
    lib.fc_source_has_metadata.restype = C.c_int
    lib.fc_write_image_metadata.argtypes = [
        C.c_char_p, C.c_char_p, C.c_int, C.c_void_p, C.c_int, C.c_int, C.c_int, C.c_int
    ]
    lib.fc_write_image_metadata.restype = C.c_int
    lib.fc_write_image_metadata_space.argtypes = [
        C.c_char_p, C.c_char_p, C.c_int, C.c_void_p, C.c_int, C.c_int, C.c_int, C.c_int, C.c_int
    ]
    lib.fc_write_image_metadata_space.restype = C.c_int
    return lib


def write_image(path, rgb, *, source_path=None, quality=96, preserve_metadata=True, color_space='srgb'):
    """Quantize only after the single display transform. Inputs are linear sRGB, Display P3, or EDR P3."""
    path=Path(path)
    suffix=path.suffix.lower()
    if suffix not in ('.png','.tif','.tiff','.jpg','.jpeg'):
        raise ValueError('Output must be a PNG, TIFF or JPEG')
    if type(quality) is not int or not 60<=quality<=100:
        raise ValueError('JPEG quality must be an integer between 60 and 100')
    jpg=suffix in ('.jpg','.jpeg')
    png=suffix=='.png'
    h,w=rgb.shape[:2]
    cs = 'srgb' if not color_space else str(color_space)
    is_pq = cs in ('edr_2_5', 'edr_4_0') and not jpg
    is_p3 = cs == 'display_p3' or (cs in ('edr_2_5', 'edr_4_0') and jpg)
    space_code = 2 if is_pq else (1 if is_p3 else 0)

    def encode_chunk(chunk):
        if not np.isfinite(chunk).all():raise ValueError('Output contains non-finite pixels')
        if is_pq:
            from . import display_output
            return display_output.encode_pq_st2084(chunk)
        return encode_srgb(chunk)

    def quantized(rows, levels):
        return np.rint(encode_chunk(rgb[rows])*levels).astype('uint16' if levels>255 else 'uint8')

    if (source_path is not None and preserve_metadata) or space_code != 0:
        io_lib = _export_io_library()
        if io_lib is not None and (space_code != 0 or io_lib.fc_source_has_metadata(os.fsencode(source_path))):
            fmt = 0 if jpg else (1 if png else 2)
            levels = 255 if jpg else 65535
            raster = np.empty((h, w, 3), dtype='u1' if jpg else 'u2')
            for start in range(0, h, 128):
                sl = slice(start, start + 128)
                raster[sl] = quantized(sl, levels)
            src_bytes = os.fsencode(source_path) if (source_path is not None and preserve_metadata) else None
            ok = io_lib.fc_write_image_metadata_space(
                src_bytes, os.fsencode(path), fmt,
                raster.ctypes.data, w, h, quality, 1 if preserve_metadata else 0, space_code
            )
            if not ok:
                raise OSError(f'Cannot create {path.name}')
            return

    if not png:
        icc=ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB')).tobytes()
        if jpg:
            raster=np.empty((h,w,3),dtype='u1')
            for start in range(0,h,128):
                sl=slice(start,start+128)
                raster[sl]=quantized(sl,255)
            save_kwargs = dict(quality=quality, subsampling=0, icc_profile=icc)
            if source_path is not None and preserve_metadata:
                try:
                    with Image.open(source_path) as src_im:
                        exif = src_im.getexif()
                        if exif:
                            exif[274] = 1  # Orientation = Normal
                            exif[305] = 'Film Computer'
                            save_kwargs['exif'] = exif.tobytes()
                except Exception:
                    pass
            Image.fromarray(raster).save(path, **save_kwargs)
        else:
            import tifffile
            # Stream strips to bound working memory at native resolution.
            def strips():
                for start in range(0,h,64):
                    yield quantized(slice(start,start+64),65535).tobytes()
            tifffile.imwrite(path,strips(),shape=(h,w,3),dtype='uint16',rowsperstrip=64,
                              photometric='rgb',iccprofile=icc,metadata=None)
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
