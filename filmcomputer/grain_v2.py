"""Opt-in stock grain. Sample dye noise over the area of each film pixel."""
from functools import lru_cache
import hashlib
import math
from pathlib import Path

import numpy as np
from scipy.ndimage import convolve1d
from scipy.special import erfc

from . import material, optics

# Full-strength fits to diffuse granularity. See research/grain_resolution.py.
SCALE = {'reversal': 1.16147, 'provia100f': 1.10270, 'velvia100': 1.33603, 'kodachrome64': 1.69589}


@lru_cache(maxsize=None)
def fingerprint(stock, accelerated=False):
    if accelerated:
        from . import fast
        base = fast.fingerprint(stock)
    else:
        base = material.fingerprint(stock)
    return hashlib.sha256(base.encode() + Path(__file__).read_bytes()).hexdigest()


@lru_cache(maxsize=64)
def kernel(sigma_um, pitch_um):
    """Symmetric 1D filter. Its autocorrelation is the pixel-averaged covariance.

    In pixel units the underlying covariance is exp(-x²/(4r²)). Averaging
    *both* pixels makes the covariance at lag k a second difference of its
    second primitive at k. Subtract the asymptotic linear term for stability.
    """
    r = sigma_um / pitch_um
    extent = max(12, math.ceil(10*r) + 2)
    x = np.arange(extent + 2) / (2*r)
    primitive = 2*r*r * (np.exp(-x*x) - math.sqrt(math.pi)*x*erfc(x))
    cov = np.zeros(8 * extent)
    cov[0] = optics._integrated_rms(sigma_um, pitch_um)
    cov[1:extent+1] = np.diff(primitive, n=2)
    cov[-extent:] = cov[1:extent+1][::-1]

    # Spectral factorization of the even sequence. Clamp roundoff at Nyquist.
    taps = np.fft.irfft(np.sqrt(np.maximum(0., np.fft.rfft(cov).real)))
    keep = np.flatnonzero(np.abs(taps[:2*extent+1]) > taps[0]*1e-7)
    radius = max(1, int(keep[-1]))
    weights = np.r_[taps[radius:0:-1], taps[:radius+1]]
    # Two separable passes already include the loss of RMS due to pixel area.
    weights *= math.sqrt(cov[0] / (weights @ weights))
    weights.flags.writeable = False
    return weights


def add_noise(region, origin, shape, stock, seed, amount, pitch, maximum, *, scale=None):
    """Keep the Philox sequence in full-frame coordinates, even for proof crops."""
    optic = optics.PROPERTIES[stock]
    weights = kernel(optic.grain_um, pitch)
    pad = len(weights)//2
    y, x = origin
    height, width = shape
    if scale is None:
        scale = SCALE.get(stock, 1.)
    amplitude = amount * optic.concentration_rms * scale
    step = max(1, 262144//width)
    for start in range(0, len(region), step):
        end = min(start+step, len(region))
        y0, y1 = max(0, y+start-pad), min(height, y+end+pad)
        noise = optics._random_field(seed, width, y0, y1-y0, 0.)
        for axis in (0, 1):
            convolve1d(noise, weights, axis=axis, mode='reflect', output=noise)
        noise = noise[y+start-y0:y+end-y0, x:x+region.shape[1]]
        shared = math.sqrt(optic.correlation) * noise[:, :, 3]
        for c in range(3):
            layer = region[start:end, :, c]
            combined = shared + math.sqrt(1.-optic.correlation) * noise[:, :, c]
            p = np.clip(layer/maximum[c], 0., 1.)
            layer += amplitude * np.sqrt(4*p*(1-p)) * combined


def accelerated(rgb, recipe):
    """Run the existing compiled stages, supplying the area filter to fc_grain.

    The v1 accelerated renderer is hashed as source for replay. Reuse its
    immutable native interface and LUTs without changing that implementation.
    """
    from . import fast
    from .types import MATERIALS
    cfg, controls = recipe.settings, recipe.final
    stock, finish = cfg.stock, cfg.finish
    x = fast._f(material._inputs(rgb, stock, controls, 0))
    h, w, _ = x.shape
    n = h*w
    if n > 2**31-1:
        raise ValueError('Preview exceeds kernel dimensions')
    field = np.empty_like(x)
    if not n:
        return field
    out = field.ctypes.data
    native = fast._library()
    grid = 81 if cfg.filtered or stock not in MATERIALS else fast._GRID_VIEW
    tables = fast._prepared(stock, grid) if grid != fast._GRID_VIEW else fast._prepared(stock)
    p, table, curve, inverse, _, _, paper, paper_inv, view, matrix = tables
    if cfg.filtered:
        table = fast._filtered_table(stock)
    native.fc_expose(n, x.ctypes.data, out, fast.sp.N, table.ctypes.data)
    pitch = finish.gate_mm * 1000 / max(h, w)
    optic = optics.PROPERTIES[stock]
    if finish.diffusion or finish.halation:
        plane = np.empty((h, w), np.float32)
        scatter = (field, plane, np.empty_like(plane), pitch, optic, finish.halation, finish.diffusion)
        fast._scatter(*scatter, inhibit=False)
    bias = np.array([controls.warmth, controls.tint])
    correction = 0. if p.paper else p.correction @ bias
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev + correction)
    native.fc_develop(n, out, shift.ctypes.data, p.strength, curve.ctypes.data)
    if finish.diffusion:
        fast._scatter(*scatter, inhibit=True)
    if finish.diffusion or finish.halation:
        del scatter, plane

    weights = kernel(optic.grain_um, pitch)
    radius = len(weights)//2
    taps = fast._f(weights[radius:])
    keys = np.random.Philox(seed=finish.seed).state['state']['key']
    gain = finish.grain * optic.concentration_rms * SCALE.get(stock, 1.)
    native.fc_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                    gain, optic.correlation, inverse.ctypes.data)
    light = fast._print_lut(stock, *bias) if p.paper else None
    native.fc_finish(n, out, inverse.ctypes.data, fast._GRID_LIGHT if p.paper else 0,
                     light.ctypes.data if p.paper else None, material._LOG2*controls.print_ev,
                     paper.ctypes.data, paper_inv.ctypes.data, grid, view.ctypes.data, matrix.ctypes.data)
    return field
