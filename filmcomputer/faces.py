"""Local face boxes for metering. No identities or pixels are retained."""
import atexit
import functools
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
from threading import Lock
import numpy as np
from PIL import Image

EXE = Path(__file__).resolve().parents[1]/'.work/face-detector'
VISION_DISABLED = False
_vision_lock = Lock()
_vision_proc = None


def _close_vision():
    global _vision_proc
    proc = _vision_proc
    _vision_proc = None
    if proc is not None:
        try:
            if proc.stdin:
                proc.stdin.close()
        except OSError:
            pass
        try:
            proc.terminate()
            proc.wait(timeout=1)
        except (OSError, subprocess.SubprocessError):
            pass


atexit.register(_close_vision)


def _rect(x,y,w,h,c):
    x0,y0,x1,y1=np.clip([x,y,x+w,y+h],0.,1.)
    return (float(x0),float(y0),float(x1-x0),float(y1-y0),float(c))


def warm():
    """Pre-spawn the local Vision face-detection daemon off the critical path."""
    global _vision_proc
    if VISION_DISABLED or not EXE.is_file() or os.getenv('FC_DETECTOR') == 'cascade':
        return
    with _vision_lock:
        if _vision_proc is None or _vision_proc.poll() is not None:
            try:
                _vision_proc = subprocess.Popen(
                    [EXE, '--daemon'],
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                )
            except (subprocess.SubprocessError, OSError):
                _vision_proc = None


def _vision(a):
    global VISION_DISABLED, _vision_proc
    if VISION_DISABLED or not EXE.is_file() or os.getenv('FC_DETECTOR')=='cascade': return None
    h,w=a.shape[:2]
    payload=a.tobytes()
    with _vision_lock:
        for attempt in range(2):
            try:
                if _vision_proc is None or _vision_proc.poll() is not None:
                    _vision_proc=subprocess.Popen(
                        [EXE,'--daemon'],
                        stdin=subprocess.PIPE,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.DEVNULL,
                    )
                _vision_proc.stdin.write(struct.pack('<II',w,h))
                _vision_proc.stdin.write(payload)
                _vision_proc.stdin.flush()
                line=_vision_proc.stdout.readline()
                if not line:
                    raise EOFError('Vision helper exited')
                return [_rect(*b) for b in json.loads(line) if b[4]>.50]
            except (subprocess.SubprocessError, OSError, ValueError, EOFError):
                _close_vision()
                if attempt == 0:
                    continue
        # Fall back once to single-shot invocation (e.g. if an older binary is present).
        try:
            p=subprocess.run([EXE,str(w),str(h)],input=payload,capture_output=True,timeout=7,check=True)
            return [_rect(*b) for b in json.loads(p.stdout) if b[4]>.50]
        except (subprocess.SubprocessError, OSError, ValueError):
            VISION_DISABLED=True
            return None

@functools.lru_cache(maxsize=1)
def _cascade():
    from skimage import data, feature
    return feature.Cascade(data.lbp_frontal_face_cascade_filename())

def _overlap(a,b):
    u,v,w,h=a[:4]
    x,y,s,t=b[:4]
    intersect=max(0,min(x+s,u+w)-max(x,u))*max(0,min(y+t,v+h)-max(y,v))
    return intersect/max(1e-8,w*h+s*t-intersect)

def _sample_square(y, box, pixels, fill=1., angle=0.):
    """Resample the proposal and some context, preserving exposure ratios."""
    from scipy.ndimage import map_coordinates, gaussian_filter
    h,w = y.shape
    x,v,width,height = box[:4]
    x0,y0 = (x+.5*width)*w,(v+.5*height)*h
    diameter = .5*(width*w+height*h)
    step = diameter/(pixels*fill)
    radius = (pixels*.5+3)*step*1.18
    top,left = max(0,int(y0-radius)),max(0,int(x0-radius))
    src = y[top:int(y0+radius+1),left:int(x0+radius+1)]
    if step>1.:
        src = gaussian_filter(src,step*.42)
    axis = (np.arange(pixels)+.5-pixels/2)*step
    u,v = np.meshgrid(axis,axis)
    c,s = np.cos(angle), np.sin(angle)
    xx = c*u+s*v+x0-left-.5
    yy = c*v-s*u+y0-top-.5
    return map_coordinates(src,[yy,xx],order=1,mode='reflect')


def _structure(y, box):
    """Independent, color-blind checks of texture and coarse facial structure."""
    from scipy.ndimage import gaussian_filter
    patch = _sample_square(y,box,32)
    p = np.log2(.08 + np.maximum(patch,0.)/max(1e-7,float(patch.mean())))
    # A tiny, powerful light source at the centre would dominate the face
    # meter even on a genuine detection. Skip that proposal.
    middle = p[5:27,6:26]
    if np.percentile(middle,99.5)-np.median(middle)>3.5:
        return False
    smooth = gaussian_filter(p,.85)
    # Exclude textureless bokeh, noise and repetitive grids. A wall edge can
    # trigger a cascade but lacks fine two-dimensional detail in both eye zones.
    if smooth.std()<.16 or (p-smooth).std()>.32*smooth.std():
        return False
    dy,dx = np.gradient(smooth)
    for span in (slice(3,15),slice(17,29)):
        x = dx[7:18,span]
        v = dy[7:18,span]
        a,b,c = np.mean(x*x),np.mean(v*v),np.mean(x*v)
        minor = .5*(a+b-np.hypot(a-b,2.*c))
        if minor < .055**2:
            return False
    # Require two dark details separated by a brighter bridge. Retain a
    # broad range of lateral placements, pitch and small rotations.
    delta = gaussian_filter(p,3.)-smooth
    z = delta/(np.sqrt(gaussian_filter(delta*delta,4.))+.08)
    for row in range(9,16):
        bridge = z[row-1:row+2,14:18].mean()
        mouth = z[row+8:min(row+16,30),11:21].mean(axis=1).max()
        if not (-1.5<bridge<.2 and mouth>.12):
            continue
        for tilt in (-2,-1,0,1,2):
            left = z[row+tilt-1:row+tilt+2,5:13].mean(axis=0).max()
            right = z[row-tilt-1:row-tilt+2,19:27].mean(axis=0).max()
            if min(left,right)>.4 and min(left,right)-bridge>.85:
                return True
    return False


def _verify(y, box, detector):
    # Retest each proposal in local light with a different scale pyramid.
    # Both mirror orientations and multiple scales must confirm the box.
    if not _structure(y,box):
        return 0.
    n = 88
    agreement = []
    for fill,angle in ((.54,0.),(.66,0.),(.6,-.13),(.6,.13)):
        crop = _sample_square(y,box,n,fill,angle)
        mean = float(crop[25:64,25:64].mean())
        crop = (crop/(crop+.55*mean+1e-7))**.75
        target = ((1-fill)/2,(1-fill)/2,fill,fill)
        for a in (crop,crop[:,::-1]):
            boxes = detector.detect_multi_scale(np.ascontiguousarray(a*255,dtype='u1'),
                                                1.07,1.,(35,35),(74,74),3,.5)
            agreement.append(max((_overlap(target,(b['c']/n,b['r']/n,b['width']/n,b['height']/n))
                                  for b in boxes),default=0.))
    votes = np.array(agreement).reshape(4,2)
    if ((votes>.70).sum(axis=0)<3).any() or ((votes[:2]>.70).sum(axis=1)==0).any():
        return 0.
    return float(np.median(votes))


def _consensus(y):
    # Two global exposures plus mirrored views produce initial proposals.
    # No score here is calibrated as a probability.
    detector=_cascade()
    h,w=y.shape
    if min(w,h)<46 or float(y.std())<.012: return []
    hits=[]
    for i,(gamma,reverse) in enumerate(((.45,False),(.45,True),(.30,False),(.30,True))):
        u8=(np.clip(y if not reverse else y[:,::-1],0,1)**gamma*255).astype('u1')
        boxes=detector.detect_multi_scale(np.ascontiguousarray(u8),1.12,1.15,
            (32,32),(min(h,w),min(h,w)),3,.50)
        for r in boxes:
            s,t=r['width']/w,r['height']/h
            x=r['c']/w
            hits.append((_rect(1-x-s if reverse else x,r['r']/h,s,t,0),i))
    candidates=[]
    for box,_ in hits:
        votes={}
        # Adjacent pyramid levels can both fire in one presentation.
        # Keep the best overlap per presentation, never the last hit.
        for other,channel in hits:
            agreement=_overlap(box,other)
            if agreement>.32 and (channel not in votes or agreement>votes[channel][0]):
                votes[channel]=agreement,other
        if len(votes)<2:continue
        rect=np.median([v[1] for v in votes.values()],axis=0)[:4]
        candidates.append(_rect(*rect,len(votes)))
    found=[]
    for r in sorted(candidates,key=lambda a:a[4],reverse=True):
        if all(_overlap(r,q)<.90 for q in found):found.append(r)
    verified = []
    # An unsupported neighboring proposal cannot suppress a supported one.
    for r in found[:24]:
        score = _verify(y,r,detector)
        if score:
            verified.append(_rect(*r[:4],score))
    detected=[]
    for r in sorted(verified,key=lambda a:a[4],reverse=True):
        if all(_overlap(r,q)<.25 for q in detected):detected.append(r)
    return detected[:12]

_cache={}
def detect(rgb):
    """Return normalized top-left xywh and strength, or an empty list on weak evidence."""
    h,w=rgb.shape[:2]
    if min(h,w)<36:return []
    scale=min(1,720/max(h,w))
    size=(round(w*scale),round(h*scale))
    if min(size)<32:return []
    def shrink(channel):
        return np.asarray(Image.fromarray(channel.astype('f')).resize(size,Image.Resampling.LANCZOS))
    a=np.maximum(np.stack([shrink(rgb[...,i]) for i in range(3)],axis=2),0)
    y=a@np.array([.2627,.678,.0593],dtype='f')
    q=float(np.percentile(y,95))
    if q<1e-6:return []
    key=(a.shape,os.getenv('FC_DETECTOR'),hashlib.sha256(a.tobytes()).digest())
    if key in _cache:
        result=_cache.pop(key)
        _cache[key]=result
        return list(result[0])
    srgb=a@np.array([[1.66049,-.58764,-.07285],[-.12455,1.13290,-.00835],[-.01815,-.10058,1.11873]],dtype='f').T
    boxes=_vision((np.clip(srgb/q,0,1)**.45*255).astype('u1'))
    backend='Vision' if boxes is not None else 'LBP + structure'
    if boxes is None:boxes=_consensus(y/q)
    if len(_cache)>=64:_cache.pop(next(iter(_cache)))
    _cache[key]=(tuple(boxes),backend)
    return list(boxes)

def backend():
    if not _cache:return 'none'
    return next(reversed(_cache.values()))[1]
