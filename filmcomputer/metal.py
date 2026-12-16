"""Optional Metal transport and preview parity gate. No device is required for replay."""
import ctypes as C
from dataclasses import replace
from functools import lru_cache
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from threading import Lock

import numpy as np
from . import fast, optics, spectra

_HERE = Path(__file__).parent
_HOST = _HERE/'metal_preview.mm'
_SHADER = _HERE/'preview.metal'
_U, _F = C.c_uint32, C.c_float
_lock = Lock()
_checked = set()
_disabled = False
startup_error = None


class Params(C.Structure):
    _fields_ = [('w', _U), ('h', _U), ('mesh', _U), ('lampSize', _U), ('viewSize', _U),
                ('keys', _U*4), ('shift', _F*3), ('strength', _F), ('paperEV', _F),
                ('invFilm', _F*3), ('invPaper', _F*3), ('matrix', _F*9),
                ('gain', _F), ('common', _F), ('independent', _F)]


class Pass(C.Structure):
    _fields_ = [('kind', _U), ('channel', _U), ('radius', _U), ('horizontal', _U),
                ('initial', _U), ('combine', _U), ('amount', _F), ('taps', _F*25)]


def _bind(path):
    lib = C.CDLL(str(path))
    lib.fc_run.argtypes = [C.POINTER(Params), C.POINTER(Pass), _U, C.c_void_p, C.c_void_p,
                           C.POINTER(C.c_void_p), C.POINTER(C.c_size_t)]
    lib.fc_run.restype = C.c_int
    return lib


@lru_cache(maxsize=1)
def _device():
    global startup_error
    if sys.platform != 'darwin' or os.getenv('FC_METAL') == '0':
        return None
    try:
        folder = _HERE.parent/'.work/kernels'
        folder.mkdir(exist_ok=True, parents=True)
        key = hashlib.sha256(_HOST.read_bytes()).hexdigest()[:20]
        path = folder/f'metal-{key}.dylib'
        if not path.exists():
            with tempfile.TemporaryDirectory(dir=folder) as tmp:
                built = Path(tmp)/path.name
                subprocess.run(['clang++', '-std=c++17', '-O3', '-dynamiclib', '-fobjc-arc',
                                '-framework', 'Metal', '-framework', 'Foundation', str(_HOST),
                                '-o', str(built)], check=True, capture_output=True, timeout=40)
                os.replace(built, path)
        lib = _bind(path)
        lib.fc_start.argtypes = [C.c_char_p]
        lib.fc_start.restype = C.c_int
        status = lib.fc_start(_SHADER.read_bytes())
        if status < 0:
            startup_error = 'Could not create the Metal preview pipeline'
        return lib if status > 0 else None
    except (OSError, subprocess.SubprocessError, AttributeError) as error:
        startup_error = f'Metal host unavailable: {error}'
        print(startup_error, file=sys.stderr)
        return None


def available():
    with _lock:
        return not _disabled and _device() is not None


def _plan(h, w, cfg, t):
    # ABI shared with preview.metal and checked by tests/PreviewKernel.cpp.
    f = cfg.finish
    optic = optics.PROPERTIES[cfg.stock]
    pitch = f.gate_mm*1000./max(h, w)
    p = Params(w, h, spectra.N, fast._GRID_LIGHT if t.light is not None else 0, t.grid)
    p.shift[:], p.strength, p.paperEV = t.shift, t.strength, t.paper_ev
    p.invFilm[:], p.invPaper[:], p.matrix[:] = t.inverse, t.paper_inverse, t.matrix.ravel()
    passes = [Pass(0)]  # exposure

    def blur(c, sigma, amount, inhibit=False):
        if not amount or (not inhibit and sigma <= .001):
            return
        radius, taps = fast._kernel(sigma)
        # Wide kernels are four uniform boxes. Use one weight per box.
        boxes = radius < 0
        radii = [int(x) for x in taps] if boxes else [radius]
        for i, r in enumerate(radii):
            weights = (_F*25)(1./(2*r+1)) if boxes else (_F*25)(*taps)
            kind = 6 if boxes else 3
            combine = (2 if inhibit else 1) if i == len(radii)-1 else 0
            passes.append(Pass(kind, c, r, 1, i == 0, 0, amount, weights))
            passes.append(Pass(kind, c, r, 0, 0, combine, amount, weights))

    for c in range(3):
        if f.diffusion:
            width = np.sqrt(f.diffusion)/pitch
            blur(c, optic.scatter_um[c]*width, 1.)
            blur(c, optic.tail_um[c]*width, optic.tail_fraction[c])
        if f.halation:
            energy = optic.return_fraction[c]*f.halation
            blur(c, optic.return_um/pitch, .76*energy)
            blur(c, optic.return_um*2.6/pitch, .24*energy/(1.-.76*energy))
    passes.append(Pass(1))  # development
    if f.diffusion:
        for c in range(3):
            blur(c, optic.inhibition_um/pitch, optic.inhibition[c]*f.diffusion, True)
    if f.grain:
        if cfg.use_area_grain:
            from . import grain_v2
            weights = grain_v2.kernel(optic.grain_um, pitch)
            r = len(weights)//2
            scale = grain_v2.SCALE.get(cfg.stock, 1.) if cfg.use_stock_grain else 1.
            p.gain = f.grain*optic.concentration_rms*scale
        else:
            sigma = np.sqrt((optic.grain_um/pitch)**2 + 1./12.)
            r = int(4*sigma+.5)
            weights = np.exp(-.5*(np.arange(-r, r+1)/sigma)**2)
            rms = optics._integrated_rms(optic.grain_um, pitch)
            p.gain = weights.sum()**2/(weights@weights)*f.grain*optic.concentration_rms*rms
            weights = weights/weights.sum()
        if r > 24:
            raise OverflowError('Grain filter exceeds Metal tap capacity')
        taps = (_F*25)(*weights[r:])
        p.common, p.independent = np.sqrt(optic.correlation), np.sqrt(1.-optic.correlation)
        p.keys[:] = np.random.Philox(seed=f.seed).state['state']['key'].view(np.uint32)
        passes.extend([Pass(4), Pass(5, radius=r, taps=taps), Pass(5, radius=r, horizontal=1, taps=taps)])
    passes.append(Pass(2))  # printing and viewing
    return p, (Pass*len(passes))(*passes)


def _run(lib, rgb, cfg, t):
    x = fast._f(rgb)
    h, w, channels = x.shape
    if channels != 3 or not h*w or 3*h*w > 2**31-1:
        raise RuntimeError('Invalid Metal frame size')
    params, steps = _plan(h, w, cfg, t)
    data = (t.exposure, t.film, t.light if t.light is not None else t.exposure, t.paper, t.view)
    pointers = (C.c_void_p*5)(*(v.ctypes.data for v in data))
    lengths = (C.c_size_t*5)(*(v.nbytes for v in data))
    out = np.empty_like(x)
    if not lib.fc_run(params, steps, len(steps), x.ctypes.data, out.ctypes.data, pointers, lengths):
        raise RuntimeError('Metal command failed')
    if not np.isfinite(out).all():
        raise RuntimeError('Non-finite Metal result')
    return out


def checked_render(rgb, cfg, tables, checkpoint):
    """Gate each stock and filter on this device before displaying GPU pixels."""
    global _disabled
    from .preview import cpu
    key = cfg.stock, cfg.extra_filter or cfg.filtered, bool(getattr(cfg, 'virtual', None)), cfg.use_area_grain, cfg.use_stock_grain
    lib = _device()
    if lib is None or _disabled:
        return None
    try:
        if key not in _checked:
            probe = np.random.default_rng(137).random((13, 761, 3), dtype='f')**3
            probe[0, :3] = np.eye(3, dtype='f')
            test = replace(cfg, finish=replace(cfg.finish, gate_mm=8., grain=1., diffusion=1., halation=1.))
            expected = cpu(probe, test, tables, checkpoint)
            candidate = _run(lib, probe, test, tables)
            if np.max(np.abs(expected-candidate)) > 2.e-4:
                raise RuntimeError('Metal preview parity check failed')
            _checked.add(key)
        checkpoint()
        return _run(lib, rgb, cfg, tables)
    except OverflowError:
        return None  # This frame needs the CPU filter, leave other sizes enabled.
    except RuntimeError as error:
        _disabled = True
        print(f'{error}. Using CPU previews.', file=sys.stderr)
        return None
