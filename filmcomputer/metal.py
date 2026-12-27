"""Optional Metal transport and preview parity gate. No device is required for replay."""
import ctypes as C
from dataclasses import replace
from functools import lru_cache
import hashlib
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from threading import Lock

import numpy as np
from . import catalog, fast, halation, optics, spectra

_HERE = Path(__file__).parent
_HOST = _HERE/'metal_preview.mm'
_SHADER = _HERE/'preview.metal'
_U, _F, _U64, _I = C.c_uint32, C.c_float, C.c_uint64, C.c_int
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


def _hash64(*parts):
    h = hashlib.blake2b(digest_size=8)
    for part in parts:
        if isinstance(part, bytes):
            h.update(part)
        else:
            h.update(repr(part).encode())
        h.update(b'\0')
    v = int.from_bytes(h.digest(), 'little')
    return v or 1


def _bind(path):
    lib = C.CDLL(str(path))
    lib.fc_run.argtypes = [C.POINTER(Params), C.POINTER(Pass), _U, C.c_void_p, C.c_void_p,
                           C.POINTER(C.c_void_p), C.POINTER(C.c_size_t)]
    lib.fc_run.restype = C.c_int
    if hasattr(lib, 'fc_run_cached'):
        lib.fc_run_cached.argtypes = [
            _U64, _U64, _U64, C.POINTER(_U64), C.POINTER(Params),
            C.c_void_p, _U, C.c_void_p, _U, C.c_void_p, _U, C.c_void_p, _U,
            C.c_void_p, C.c_void_p, C.POINTER(C.c_void_p), C.POINTER(C.c_size_t),
            _I, _I, _I, _I, _I, _I
        ]
        lib.fc_run_cached.restype = C.c_int
    if hasattr(lib, 'fc_run_cached_v2'):
        lib.fc_run_cached_v2.argtypes = [
            _U64, _U64, _U64, _U64, C.POINTER(_U64), C.POINTER(Params),
            C.c_void_p, _U, C.c_void_p, _U, C.c_void_p, _U, C.c_void_p, _U,
            C.c_void_p, C.c_void_p, _I, C.POINTER(C.c_void_p), C.POINTER(C.c_size_t),
            _I, _I, _I, _I, _I, _I
        ]
        lib.fc_run_cached_v2.restype = _I
    if hasattr(lib, 'fc_trim'):
        lib.fc_trim.argtypes = []
        lib.fc_trim.restype = None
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


def trim():
    """Release large Metal scratch slots and cached LUT buffers without initializing Metal."""
    if _device.cache_info().currsize == 0:
        return
    lib = _device()
    if lib is not None and hasattr(lib, 'fc_trim'):
        lib.fc_trim()


@lru_cache(maxsize=64)
def _plan_cached(h, w, stock, gate_mm, diffusion, halation_amt, grain_amt, use_area_grain,
                 use_stock_grain, seed, region, use_spectral_hal, hal_ratios_bytes,
                 split_grain):
    optic = catalog.optic(stock)
    if region is not None:
        ox, oy, full_w, full_h = region
        pitch = gate_mm * 1000. / max(full_h, full_w)
    else:
        ox = oy = full_w = 0
        pitch = gate_mm * 1000. / max(h, w)

    opt_passes = [Pass(12), Pass(0)] if use_spectral_hal else [Pass(0)]

    def blur(target, c, sigma, amount, inhibit=False, *, source=1, mode=None):
        if not amount or (not inhibit and sigma <= .001):
            return
        radius, taps = fast._kernel(sigma)
        boxes = radius < 0
        radii = [int(x) for x in taps] if boxes else [radius]
        final_combine = mode if mode is not None else (2 if inhibit else 1)
        for i, r in enumerate(radii):
            weights = (_F*25)(1./(2*r+1)) if boxes else (_F*25)(*taps)
            kind = 6 if boxes else 3
            combine = final_combine if i == len(radii)-1 else 0
            target.append(Pass(kind, c, r, 1, source if i == 0 else 0, 0, amount, weights))
            target.append(Pass(kind, c, r, 0, 0, combine, amount, weights))

    def blur_rgb(target, sigma, amounts, inhibit=False, *, source=1, mode=None):
        if not any(amounts) or (not inhibit and sigma <= .001):
            return
        radius, taps = fast._kernel(sigma)
        final_combine = mode if mode is not None else (2 if inhibit else 1)
        if radius < 0:
            radii = [int(x) for x in taps]
            for i, r in enumerate(radii):
                weights = (_F*25)(1./(2*r+1), amounts[0], amounts[1], amounts[2])
                combine = final_combine if i == len(radii)-1 else 0
                target.append(Pass(7, 0, r, 1, source if i == 0 else 0, 0, 0., weights))
                target.append(Pass(7, 0, r, 0, 0, combine, 0., weights))
        elif radius <= 21:
            weights = (_F*25)(*taps)
            weights[22], weights[23], weights[24] = amounts[0], amounts[1], amounts[2]
            target.append(Pass(8, 0, radius, 1, source, 0, 0., weights))
            target.append(Pass(8, 0, radius, 0, 0, final_combine, 0., weights))
        else:
            for c in range(3):
                blur(target, c, sigma, amounts[c], inhibit, source=source, mode=mode)

    if diffusion:
        width = np.sqrt(diffusion)/pitch
        for c in range(3):
            blur(opt_passes, c, optic.scatter_um[c]*width, 1.)
        for c in range(3):
            blur(opt_passes, c, optic.tail_um[c]*width, optic.tail_fraction[c])
    if use_spectral_hal:
        eff_hal = halation.effective_amount(halation_amt)
        def accum(sigma_um, gain):
            sigma = sigma_um / pitch
            if sigma <= .001:
                opt_passes.append(Pass(15, amount=float(gain)))
            else:
                blur_rgb(opt_passes, sigma, [float(gain)]*3, source=2, mode=3)
        opt_passes.append(Pass(13, channel=1))
        for weight, sigma_um in zip(halation.TIR_WEIGHTS, halation.TIR_SIGMAS_UM):
            accum(sigma_um, eff_hal * weight)
        opt_passes.append(Pass(13, channel=2))
        accum(halation.PLATE_SIGMA_UM, eff_hal)
        hal_ratios = np.frombuffer(hal_ratios_bytes, dtype=np.float32)
        inv_denom = (_F*25)(*(1.0 / (1.0 + eff_hal * float(r)) for r in hal_ratios))
        opt_passes.append(Pass(14, taps=inv_denom))
    elif halation_amt:
        near = [.76*optic.return_fraction[c]*halation_amt for c in range(3)]
        far = [.24*(optic.return_fraction[c]*halation_amt)/(1.-.76*(optic.return_fraction[c]*halation_amt))
               for c in range(3)]
        blur_rgb(opt_passes, optic.return_um/pitch, near)
        blur_rgb(opt_passes, optic.return_um*2.6/pitch, far)

    den_passes = [Pass(1)]
    if diffusion:
        inh = [optic.inhibition[c]*diffusion for c in range(3)]
        blur_rgb(den_passes, optic.inhibition_um/pitch, inh, True)

    grain_passes = []
    grain_meta = None
    gain_val = 0.0
    common_val = 0.0
    indep_val = 0.0
    keys_tuple = (0, 0, 0, 0)
    if grain_amt:
        if use_area_grain:
            from . import grain_v2
            weights = grain_v2.kernel(optic.grain_um, pitch)
            r = len(weights)//2
            scale = grain_v2.SCALE.get(stock, 1.) if use_stock_grain else 1.
            gain_val = float(grain_amt*optic.concentration_rms*scale)
        else:
            sigma = np.sqrt((optic.grain_um/pitch)**2 + 1./12.)
            r = int(4*sigma+.5)
            weights = np.exp(-.5*(np.arange(-r, r+1)/sigma)**2)
            rms = optics._integrated_rms(optic.grain_um, pitch)
            gain_val = float(weights.sum()**2/(weights@weights)*grain_amt*optic.concentration_rms*rms)
            weights = weights/weights.sum()
        if r > 24:
            raise OverflowError('Grain filter exceeds Metal tap capacity')
        taps = (_F*25)(*weights[r:])
        common_val = float(np.sqrt(optic.correlation))
        indep_val = float(np.sqrt(1.-optic.correlation))
        keys = np.random.Philox(seed=seed).state['state']['key'].view(np.uint32)
        keys_tuple = tuple(int(k) for k in keys)
        grain_meta = (r, bytes(taps), bytes(keys), ox, oy, full_w)
        noise_pass = Pass(4, channel=ox, radius=oy, initial=full_w)
        if split_grain:
            grain_passes.extend([noise_pass, Pass(5, radius=r, taps=taps), Pass(9, radius=r, horizontal=1, taps=taps)])
        else:
            grain_passes.extend([noise_pass, Pass(5, radius=r, taps=taps), Pass(5, radius=r, horizontal=1, taps=taps)])

    def to_arr(ops):
        return (Pass * len(ops))(*ops) if ops else None

    return (to_arr(opt_passes), len(opt_passes),
            to_arr(den_passes), len(den_passes),
            to_arr(grain_passes), len(grain_passes),
            opt_passes, den_passes, grain_passes,
            grain_meta, gain_val, common_val, indep_val, keys_tuple)


def _plan_stages(h, w, cfg, t, *, split_grain=False, region=None, exact_finish=False):
    f = cfg.finish
    if exact_finish:
        has_paper = t.light is not None and len(t.light) >= 324
        lamp_size = 1 if has_paper else 0
    else:
        lamp_size = fast._GRID_LIGHT if t.light is not None else 0
    use_spectral_hal = bool(f.halation and getattr(t, 'halation_tir', None) is not None)
    hal_ratios_bytes = t.halation_ratios.tobytes() if use_spectral_hal else b''
    (opt_arr, n_opt, den_arr, n_den, grain_arr, n_grain,
     opt_p, den_p, grain_p, grain_meta, gain_val, common_val, indep_val, keys_tuple) = _plan_cached(
        h, w, cfg.stock, float(f.gate_mm), float(f.diffusion), float(f.halation), float(f.grain),
        bool(cfg.use_area_grain), bool(cfg.use_stock_grain), int(f.seed), region,
        use_spectral_hal, hal_ratios_bytes, split_grain)
    p = Params(w, h, spectra.N, lamp_size, t.grid)
    p.shift[:], p.strength, p.paperEV = t.shift, t.strength, t.paper_ev
    p.invFilm[:], p.invPaper[:], p.matrix[:] = t.inverse, t.paper_inverse, t.matrix.ravel()
    if f.grain:
        p.gain, p.common, p.independent = gain_val, common_val, indep_val
        p.keys[:] = keys_tuple
    fin_p = ([Pass(10)] if (f.grain and split_grain) else []) + [Pass(11 if exact_finish else 2)]
    fin_arr = (Pass * len(fin_p))(*fin_p)
    return p, opt_arr, n_opt, den_arr, n_den, grain_arr, n_grain, fin_arr, len(fin_p), opt_p, den_p, grain_p, fin_p, grain_meta


def _plan(h, w, cfg, t):
    p, _, _, _, _, _, _, _, _, opt_p, den_p, grain_p, fin_p, _ = _plan_stages(h, w, cfg, t, split_grain=False)
    passes = opt_p + den_p + grain_p + fin_p
    return p, (Pass*len(passes))(*passes)


_exp_buf_cache = {}


def _exposure_buffer(t):
    ht = getattr(t, 'halation_tir', None)
    if ht is None:
        return t.exposure
    key = (id(t.exposure), id(ht), id(t.halation_plate))
    cached = _exp_buf_cache.get(key)
    if cached is not None:
        return cached
    buf = np.ascontiguousarray(np.concatenate(
        [t.exposure.reshape(-1, 4), ht.reshape(-1, 4), t.halation_plate.reshape(-1, 4)], axis=0))
    if len(_exp_buf_cache) >= 32:
        _exp_buf_cache.clear()
    _exp_buf_cache[key] = buf
    return buf


def _run(lib, rgb, cfg, t):
    x = fast._f(rgb)
    h, w, channels = x.shape
    if channels != 3 or not h*w or 3*h*w > 2**31-1:
        raise RuntimeError('Invalid Metal frame size')
    params, steps = _plan(h, w, cfg, t)
    exp_buf = _exposure_buffer(t)
    data = (exp_buf, t.film, t.light if t.light is not None else t.exposure, t.paper, t.view)
    pointers = (C.c_void_p*5)(*(v.ctypes.data for v in data))
    lengths = (C.c_size_t*5)(*(v.nbytes for v in data))
    out = np.empty_like(x)
    if not lib.fc_run(params, steps, len(steps), x.ctypes.data, out.ctypes.data, pointers, lengths):
        raise RuntimeError('Metal command failed')
    if not np.isfinite(out).all():
        raise RuntimeError('Non-finite Metal result')
    return out


def _run_cached(lib, rgb, cfg, t, *, source_key=None, crop=None, out_size=None, region=None,
                exact_finish=False, rgba16=False, out_buf=None):
    if not hasattr(lib, 'fc_run_cached') or (source_key is None and crop is None and out_size is None and region is None and not exact_finish and not rgba16):
        return _run(lib, rgb, cfg, t)
    x = fast._f(rgb)
    h, w, channels = x.shape
    if channels != 3 or not h*w or 3*h*w > 2**31-1:
        raise RuntimeError('Invalid Metal frame size')
    (params, opt_arr, n_opt, den_arr, n_den, grain_arr, n_grain, fin_arr, n_fin,
     _, _, _, _, grain_meta) = _plan_stages(
        h, w, cfg, t, split_grain=True, region=region, exact_finish=exact_finish)
    exp_buf = _exposure_buffer(t)
    data = (exp_buf, t.film, t.light if t.light is not None else t.exposure, t.paper, t.view)
    pointers = (C.c_void_p*5)(*(v.ctypes.data for v in data))
    lengths = (C.c_size_t*5)(*(v.nbytes for v in data))
    tkeys = getattr(t, 'keys', None)
    if tkeys and len(tkeys) == 5:
        lut_keys = (_U64*5)(*(_hash64(i, k) for i, k in enumerate(tkeys)))
    else:
        lut_keys = (_U64*5)(0, 0, 0, 0, 0)
    f = cfg.finish
    src_key = _hash64('src', source_key, w, h, region) if source_key is not None else 0
    opt_key = _hash64('opt', src_key, lut_keys[0], cfg.stock, f.gate_mm, f.diffusion, f.halation) if src_key else 0
    den_key = _hash64('den', opt_key, lut_keys[1], bytes(params.shift), params.strength) if opt_key else 0
    grain_key = _hash64('grain', w, h, grain_meta) if grain_meta else 0

    if out_size is not None:
        out_w, out_h = out_size
        cx, cy, cw, ch = crop if crop is not None else (0, 0, w, h)
        final_h, final_w = out_h, out_w
    elif crop is not None:
        cx, cy, cw, ch = crop
        out_w = out_h = 0
        final_h, final_w = ch, cw
    else:
        cx = cy = cw = ch = out_w = out_h = 0
        final_h, final_w = h, w

    if rgba16:
        if out_buf is not None:
            out = out_buf
            out_ptr = out_buf if isinstance(out_buf, int) else out_buf.ctypes.data
        else:
            out = np.empty((final_h, final_w, 4), dtype='<u2')
            out_ptr = out.ctypes.data
    else:
        out = np.empty((final_h, final_w, 3), dtype=np.float32)
        out_ptr = out.ctypes.data

    if hasattr(lib, 'fc_run_cached_v2'):
        ok = lib.fc_run_cached_v2(
            src_key, opt_key, den_key, grain_key, lut_keys, params,
            opt_arr, n_opt, den_arr, n_den, grain_arr, n_grain, fin_arr, n_fin,
            x.ctypes.data, out_ptr, 1 if rgba16 else 0, pointers, lengths,
            cx, cy, cw, ch, out_w, out_h
        )
    else:
        if rgba16:
            raise RuntimeError('Direct RGBA16 requires fc_run_cached_v2')
        ok = lib.fc_run_cached(
            opt_key, den_key, grain_key, lut_keys, params,
            opt_arr, n_opt, den_arr, n_den, grain_arr, n_grain, fin_arr, n_fin,
            x.ctypes.data, out_ptr, pointers, lengths,
            cx, cy, cw, ch, out_w, out_h
        )
    if ok == 2:
        raise OverflowError('Frame exceeds Metal working set')
    if not ok:
        raise RuntimeError('Metal command failed')
    if not hasattr(lib, 'fc_run_cached_v2') and not np.isfinite(out).all():
        raise RuntimeError('Non-finite Metal result')
    return out


def checked_render(rgb, cfg, tables, checkpoint, *, source_key=None, crop=None, out_size=None,
                   region=None, exact_finish=False, rgba16=False, out_buf=None):
    """Gate each stock and filter on this device before displaying GPU pixels."""
    global _disabled
    from .preview import cpu
    key = cfg.stock, cfg.extra_filter or cfg.filtered, bool(getattr(cfg, 'virtual', None)), cfg.use_area_grain, cfg.use_stock_grain, bool(getattr(cfg, 'use_one_light', False)), getattr(cfg, 'active_paper', None)
    lib = _device()
    if lib is None or _disabled:
        return None
    try:
        if key not in _checked and not exact_finish:
            probe = np.random.default_rng(137).random((13, 761, 3), dtype='f')**3
            probe[0, :3] = np.eye(3, dtype='f')
            test = replace(cfg, finish=replace(cfg.finish, gate_mm=8., grain=1., diffusion=1., halation=1.))
            expected = cpu(probe, test, tables, checkpoint)
            candidate = _run(lib, probe, test, tables)
            if np.max(np.abs(expected-candidate)) > 2.e-4:
                raise RuntimeError('Metal preview parity check failed')
            _checked.add(key)
        checkpoint()
        if source_key is not None or out_size is not None or crop is not None or region is not None or exact_finish or rgba16:
            return _run_cached(lib, rgb, cfg, tables, source_key=source_key, crop=crop,
                               out_size=out_size, region=region, exact_finish=exact_finish,
                               rgba16=rgba16, out_buf=out_buf)
        return _run(lib, rgb, cfg, tables)
    except OverflowError:
        return None  # This frame needs the CPU filter, leave other sizes enabled.
    except RuntimeError as error:
        _disabled = True
        print(f'{error}. Using CPU previews.', file=sys.stderr)
        return None
