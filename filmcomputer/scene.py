"""Reusable scene evidence. All photometry is in scene-linear Rec.2020, after the base meter."""
from __future__ import annotations

from dataclasses import dataclass
import numpy as np
from scipy.ndimage import gaussian_filter
from . import fast_ops

LUMA = np.array([0.2627, 0.6780, 0.0593], dtype=np.float64)
ANALYSIS_VERSION = "regions-1"


def _immutable(a):
    """A read-only, unaliased snapshot, even when the caller retains the source."""
    a = np.ascontiguousarray(a, dtype=np.float32)
    return np.frombuffer(a.tobytes(), dtype=a.dtype).reshape(a.shape)


def _reduce(rgb, size=224):
    # Fixed stratified area quadrature keeps memory bounded with 45 MP originals.
    h, w, _ = rgb.shape
    scale = min(1., size / max(h, w))
    height, width = max(1, round(h*scale)), max(1, round(w*scale))
    n = min(6, int(np.ceil(1/scale)))
    if rgb.dtype == np.float32:
        fast = fast_ops.scene_reduce(rgb, height, width, n)
        if fast is not None:
            return fast
    p = np.zeros((height, width, 3), dtype=np.float64)
    for j in range(n):
        y = ((np.arange(height)+(j+.5)/n)*h/height).astype(int)
        for i in range(n):
            x = ((np.arange(width)+(i+.5)/n)*w/width).astype(int)
            p += rgb[y[:, None], x]
    if not np.isfinite(p).all():
        raise ValueError('Scene analysis needs finite linear RGB')
    return np.maximum(p/(n*n), 0.)


def _stop(y):
    return np.log2(np.maximum(y/.18, 2**-14))


def _box(r):
    x, y, w, h = map(float, r)
    if not (0 <= x < 1 and 0 <= y < 1 and 0 < w <= 1-x+1e-8 and 0 < h <= 1-y+1e-8):
        raise ValueError("A subject must be a nonempty normalized rectangle inside the photo")
    return x, y, w, h


def _chroma(rgb):
    r, g, b = np.moveaxis(np.log2(np.maximum(rgb, .0001)), -1, 0)
    return np.stack([r-b, .5*(r+b)-g], axis=-1)


@dataclass(frozen=True)
class ColorEvidence:
    warmth: float
    tint: float
    confidence: float
    support: float
    spread: float
    regional_disagreement: float
    edge_disagreement: float
    mixed: bool


def _illuminant(rgb, ev, grid):
    """Gray-edge agreement, low-chroma spread and spatial consensus. No skin neutralization."""
    ch = _chroma(rgb)
    norm = np.linalg.norm(ch, axis=-1)
    viable = (ev > -1.9) & (ev < 2.3)
    mask = viable & (norm < .43)
    support = float(mask.mean())
    if mask.sum() < 16:
        return ColorEvidence(0., 0., 0., support, 0., 0., 0., True), mask
    # Estimate on likely neutrals. Challenge that estimate against unrelated regions
    # and gray-edge derivatives. A dominant object color alone cannot earn a vote.
    neutral = np.median(ch[mask], axis=0)
    dist = np.linalg.norm(ch-neutral, axis=-1)
    spread = float(np.median(dist[mask]))
    regions = []
    for i in range(16):
        selected = mask & (grid == i)
        if selected.sum() >= max(4, mask.size//800):
            regions.append(np.median(ch[selected], axis=0))
    disagreement = float(np.percentile(np.linalg.norm(np.asarray(regions)-neutral, axis=-1), 80)) if regions else 1.
    derivative = np.hypot(gaussian_filter(rgb, (1,1,0), order=(1,0,0)),
                          gaussian_filter(rgb, (1,1,0), order=(0,1,0)))
    edge = viable & (norm < .65) & (derivative.max(axis=-1) > .0004)
    if edge.sum() >= 16:
        # Clipping the upper tail limits isolated saturated edges.
        d = derivative[edge]
        estimate = _chroma(np.minimum(d, np.percentile(d, 95, axis=0)).mean(axis=0))
        error = float(np.linalg.norm(estimate-neutral))
    else:
        error = 1.
    low = mask & (ev < 0)
    high = mask & (ev >= 0)
    tonal = float(np.linalg.norm(np.median(ch[low],axis=0) - np.median(ch[high],axis=0))) if min(low.sum(),high.sum())>16 else 0.
    mixed = bool(disagreement > .17 or tonal > .19 or spread > .19)
    diversity = float(np.mean(norm > .45))
    conf = np.clip(min(support/.14, len(regions)/8, diversity/.08, 1.),0.,1.)
    conf *= np.clip(1.-max(spread/.31, disagreement/.31, error/.44, tonal/.34),0.,1.)
    if mixed or np.linalg.norm(neutral) > .34:
        conf = 0.
    color = ColorEvidence(*map(float, neutral), float(conf), support, spread, disagreement, error, mixed)
    return color, mask & (dist < max(.035, 1.7*spread))


@dataclass(frozen=True, eq=False)
class Scene:
    shape: tuple[int, int]
    proxy: np.ndarray
    ev: np.ndarray
    center: np.ndarray
    subject_masks: tuple[np.ndarray, ...]
    detail: np.ndarray
    neutrals: np.ndarray
    subject: tuple[float, ...] | None
    faces: tuple[tuple[float, ...], ...]
    source: str
    quantiles: tuple[float, ...]
    color: ColorEvidence
    flags: tuple[str, ...]
    dark_fraction: float
    highlight_fraction: float

    def summary(self):
        return {
            'version': ANALYSIS_VERSION,
            'shape': list(self.shape), 'proxy_shape': list(self.ev.shape),
            'subject_source': self.source,
            'subject': None if self.subject is None else list(self.subject),
            'faces': [list(f) for f in self.faces],
            'subject_count': len(self.subject_masks),
            'ev_percentiles': dict(zip(('p01','p05','p25','p50','p75','p95','p99'),self.quantiles)),
            'below_minus_three_stops': self.dark_fraction,
            'above_two_stops': self.highlight_fraction,
            'color': dict(vars(self.color)),
            'flags': list(self.flags),
        }


def analyze(rgb, *, subject=None):
    """Measure once. The supplied subject is (left, top, width, height) in [0,1]."""
    rgb = np.asarray(rgb)
    if rgb.ndim != 3 or rgb.shape[-1] != 3 or min(rgb.shape[:2]) <= 0:
        raise ValueError('Expected a nonempty H x W x 3 image')
    roi = None if subject is None else _box(subject)
    p = _reduce(rgb)
    h,w = p.shape[:2]
    y,x = np.mgrid[:h,:w]
    x = (x+.5)/w
    y = (y+.5)/h
    center = .16 + np.exp(-((x-.5)**2+(y-.49)**2)/.125)
    ev = _stop(p@LUMA)
    q = np.percentile(ev,[1,5,25,50,75,95,99])
    dark = float((ev < -3).mean())
    bright = float((ev > 2).mean())
    sigma = max(.6, max(h,w)/110)
    mu = gaussian_filter(ev, sigma)
    texture = np.sqrt(np.maximum(gaussian_filter(ev*ev,sigma)-mu**2,0.))
    # Exclude hard object boundaries and near-flat clipped plates from detail budgets.
    detail = np.clip((texture-.015)/.15,0.,1.) * np.clip((1.25-texture)/.75,0.,1.)
    color, neutral = _illuminant(p, ev, np.floor(x*4) + 4*np.floor(y*4))
    faces = []
    flags = []
    if roi is None and min(rgb.shape[:2])>=24:
        try:
            from .faces import detect
        except ImportError:
            flags.append('face detector unavailable')
        else:
            for f in detect(rgb):
                if len(f)!=5 or not np.isfinite(f).all():
                    continue
                x0,y0,ww,hh,confidence = map(float, f)
                x1,y1 = max(x0,0.),max(y0,0.)
                ww,hh = min(1.,x0+ww)-x1,min(1.,y0+hh)-y1
                if ww>0 and hh>0 and .0<=confidence<=1:
                    faces.append((x1,y1,ww,hh,confidence))
    faces.sort(key=lambda r: r[4]*np.sqrt(r[2]*r[3]),reverse=True)
    masks = []
    if roi is not None:
        xx,yy,ww,hh = roi
        mask = (x>=xx)&(x<xx+ww)&(y>=yy)&(y<yy+hh)
        if not mask.any():
            mask.flat[np.argmin((x-xx-ww/2)**2+(y-yy-hh/2)**2)] = True
        masks.append(mask)
        source = 'user'
    else:
        for xx,yy,ww,hh,c in faces:
            if c < .65 or min(ww*w,hh*h)<4:
                continue
            # Broad elliptical weights suppress hair/background, without deciding
            # which pixels qualify as a particular complexion.
            d = ((x-xx-.5*ww)/(.46*ww))**2+((y-yy-.52*hh)/(.46*hh))**2
            masks.append(np.maximum(0.,1.-.8*d)*(d<=1.))
            if len(masks)==5:
                break
        source = 'face' if masks else 'scene'
    if not masks:
        # No inferred person. Gentle salience reweights the global meter, never
        # translates object or scene colour into a skin or gray target.
        chroma = np.linalg.norm(_chroma(p),axis=-1)
        salience = np.clip(np.abs(ev-gaussian_filter(ev, max(1,h/15)))/1.3,0.,1.)
        salience += np.clip(chroma/1.4,0.,1.)*.6
        masks.append(center*(.65+.75*detail+.5*salience))
    central = ev[center>.7]
    if not central.size:
        central=ev.ravel()
    if q[6] - q[0] < 1.90:
        flags.append('low contrast')
    if q[6] < -6. or q[0] > 5.:
        flags.append('outside usable range')
    if q[3] > 1.12 and q[1] > -.9:
        flags.append('possible high key')
    if q[3] < -1.5 and q[4] < -.35 and q[6] > 2.4:
        flags.append('possible low key')
    if (np.median(central) < -1.9 and bright > .019 and dark > .12 and q[6]-q[1]>5.3):
        flags.append('possible silhouette')
    if (np.mean(np.linalg.norm(_chroma(p),axis=-1)>1.45) > .4 and color.confidence < .25):
        flags.append('strong colored light or surface')
    if color.mixed:
        flags.append('uncertain illuminants')
    return Scene(rgb.shape[:2],_immutable(p),_immutable(ev),_immutable(center),
                 tuple(_immutable(m) for m in masks),_immutable(detail),_immutable(neutral),
                 roi,tuple(faces),source,tuple(map(float,q)),color,tuple(flags),dark,bright)
