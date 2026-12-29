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


def _plan_stages(h, w, cfg, t, *, split_grain=False, region=None, exact_finish=False):
    # ABI shared with preview.metal and checked by tests/PreviewKernel.cpp.
    f = cfg.finish
    optic = catalog.optic(cfg.stock)
    if region is not None:
        ox, oy, full_w, full_h = region
        pitch = f.gate_mm*1000./max(full_h, full_w)
    else:
        ox = oy = full_w = 0
        pitch = f.gate_mm*1000./max(h, w)
    if exact_finish:
        has_paper = t.light is not None and len(t.light) >= 324
        lamp_size = 1 if has_paper else 0
    else:
        lamp_size = fast._GRID_LIGHT if t.light is not None else 0
    p = Params(w, h, spectra.N, lamp_size, t.grid)
    p.shift[:], p.strength, p.paperEV = t.shift, t.strength, t.paper_ev
    p.invFilm[:], p.invPaper[:], p.matrix[:] = t.inverse, t.paper_inverse, t.matrix.ravel()

    use_spectral_hal = bool(f.halation and getattr(t, 'halation_tir', None) is not None)
    opt_passes = [Pass(12), Pass(0)] if use_spectral_hal else [Pass(0)]  # save raw RGB if spectral halation, then expose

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

    if f.diffusion:
        width = np.sqrt(f.diffusion)/pitch
        for c in range(3):
            blur(opt_passes, c, optic.scatter_um[c]*width, 1.)
            blur(opt_passes, c, optic.tail_um[c]*width, optic.tail_fraction[c])
    if use_spectral_hal:
        eff_hal = halation.effective_amount(f.halation)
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
        inv_denom = (_F*25)(*(1.0 / (1.0 + eff_hal * float(r)) for r in t.halation_ratios))
        opt_passes.append(Pass(14, taps=inv_denom))
    elif f.halation:
        near = [.76*optic.return_fraction[c]*f.halation for c in range(3)]
        far = [.24*(optic.return_fraction[c]*f.halation)/(1.-.76*(optic.return_fraction[c]*f.halation))
               for c in range(3)]
        blur_rgb(opt_passes, optic.return_um/pitch, near)
        blur_rgb(opt_passes, optic.return_um*2.6/pitch, far)

    if getattr(t, 'dir_k', None) is not None:
        k9 = (_F*25)(*t.dir_k.reshape(9))
        den_passes = [Pass(19, taps=k9)]
    else:
        den_passes = [Pass(1)]  # development
    if f.diffusion:
        inh = [optic.inhibition[c]*f.diffusion for c in range(3)]
        blur_rgb(den_passes, optic.inhibition_um/pitch, inh, True)

    grain_passes = []
    fin_passes = []
    grain_meta = None
    if f.grain:
        tp = getattr(t, 'two_pop', None)
        if tp is not None:
            from . import grain_v2, negative_fidelity as _nf
            wf = grain_v2.kernel(tp.sigma_fine, pitch)
            wc = grain_v2.kernel(tp.sigma_coarse, pitch)
            rf, rc = len(wf)//2, len(wc)//2
            if rf > 24 or rc > 24:
                raise OverflowError('Two-population grain filter exceeds Metal tap capacity')
            taps_f = (_F*25)(*wf[rf:])
            taps_c = (_F*25)(*wc[rc:])
            keys_f = np.random.Philox(seed=int(f.seed) & 0xFFFFFFFF).state['state']['key'].view(np.uint32)
            keys_c = np.random.Philox(seed=(int(f.seed) + _nf.COARSE_SEED_OFFSET) & 0xFFFFFFFF).state['state']['key'].view(np.uint32)
            p.keys[:] = keys_f
            c_key_taps = (_F*25)(
                float(int(keys_c[0]) & 0xFFFF), float(int(keys_c[0]) >> 16),
                float(int(keys_c[1]) & 0xFFFF), float(int(keys_c[1]) >> 16),
                float(int(keys_c[2]) & 0xFFFF), float(int(keys_c[2]) >> 16),
                float(int(keys_c[3]) & 0xFFFF), float(int(keys_c[3]) >> 16),
            )
            base_amp = float(f.grain * optic.concentration_rms)
            pix_rms_c = float(optics._integrated_rms(tp.sigma_coarse, pitch))
            inv_pix_c = 1.0 / max(pix_rms_c, 1e-6)
            blend_taps = (_F*25)(
                base_amp * float(tp.cal_gain[0]), base_amp * float(tp.cal_gain[1]), base_amp * float(tp.cal_gain[2]),
                float(tp.p_lo[0]), float(tp.p_lo[1]), float(tp.p_lo[2]),
                1.0 / max(float(tp.p_hi[0] - tp.p_lo[0]), 1e-6),
                1.0 / max(float(tp.p_hi[1] - tp.p_lo[1]), 1e-6),
                1.0 / max(float(tp.p_hi[2] - tp.p_lo[2]), 1e-6),
                float(np.sqrt(tp.rho_fine)), float(np.sqrt(1.0 - tp.rho_fine)),
                float(np.sqrt(tp.rho_coarse)), float(np.sqrt(1.0 - tp.rho_coarse)),
                pix_rms_c, inv_pix_c, float(tp.skew_max),
            )
            grain_meta = ('twopop', rf, rc, bytes(taps_f), bytes(taps_c), bytes(keys_f), bytes(keys_c), ox, oy, full_w)
            grain_passes.extend([
                Pass(4, channel=ox, radius=oy, initial=full_w),
                Pass(5, radius=rf, taps=taps_f),
                Pass(9, radius=rf, horizontal=1, taps=taps_f),
                Pass(20, channel=ox, radius=oy, initial=full_w, taps=c_key_taps),
                Pass(21, radius=rc, taps=taps_c),
                Pass(21, radius=rc, horizontal=1, taps=taps_c),
            ])
            fin_passes.append(Pass(22, taps=blend_taps))
        else:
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
            keys = np.random.Philox(seed=f.seed).state['state']['key'].view(np.uint32)
            p.keys[:] = keys
            grain_meta = (r, bytes(taps), bytes(keys), ox, oy, full_w)
            noise_pass = Pass(4, channel=ox, radius=oy, initial=full_w)
            if split_grain:
                grain_passes.extend([noise_pass, Pass(5, radius=r, taps=taps), Pass(9, radius=r, horizontal=1, taps=taps)])
                fin_passes.append(Pass(10))
            else:
                grain_passes.extend([noise_pass, Pass(5, radius=r, taps=taps), Pass(5, radius=r, horizontal=1, taps=taps)])
    active_scan = getattr(cfg, 'active_scan', None)
    if active_scan is not None:
        if active_scan.has_detail:
            raise OverflowError('Scan detail runs on native CPU')
        fin_passes.append(Pass(17 if exact_finish else 16))
        fin_passes.append(Pass(18, taps=(_F*25)(*active_scan.taps25())))
    else:
        fin_passes.append(Pass(11 if exact_finish else 2))  # printing and viewing
    return p, opt_passes, den_passes, grain_passes, fin_passes, grain_meta


def _plan(h, w, cfg, t):
    p, opt_p, den_p, grain_p, fin_p, _ = _plan_stages(h, w, cfg, t, split_grain=False)
    passes = opt_p + den_p + grain_p + fin_p
    return p, (Pass*len(passes))(*passes)


def _exposure_buffer(t):
    ht = getattr(t, 'halation_tir', None)
    if ht is None:
        return t.exposure
    return np.ascontiguousarray(np.concatenate(
        [t.exposure.reshape(-1, 4), ht.reshape(-1, 4), t.halation_plate.reshape(-1, 4)], axis=0))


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


def _run_cached(lib, rgb, cfg, t, *, source_key=None, crop=None, out_size=None, region=None, exact_finish=False):
    if not hasattr(lib, 'fc_run_cached') or (source_key is None and crop is None and out_size is None and region is None and not exact_finish):
        return _run(lib, rgb, cfg, t)
    x = fast._f(rgb)
    h, w, channels = x.shape
    if channels != 3 or not h*w or 3*h*w > 2**31-1:
        raise RuntimeError('Invalid Metal frame size')
    params, opt_p, den_p, grain_p, fin_p, grain_meta = _plan_stages(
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
    opt_key = _hash64('opt', source_key, w, h, region, lut_keys[0], cfg.stock, f.gate_mm, f.diffusion, f.halation)
    dir_k_bytes = t.dir_k.tobytes() if getattr(t, 'dir_k', None) is not None else b''
    den_key = _hash64('den', opt_key, lut_keys[1], bytes(params.shift), params.strength, dir_k_bytes)
    grain_key = _hash64('grain', w, h, grain_meta) if grain_meta else 0

    def arr(ops):
        return (Pass*len(ops))(*ops) if ops else None

    opt_arr, den_arr, grain_arr, fin_arr = arr(opt_p), arr(den_p), arr(grain_p), arr(fin_p)
    if out_size is not None:
        out_w, out_h = out_size
        cx, cy, cw, ch = crop if crop is not None else (0, 0, w, h)
        out = np.empty((out_h, out_w, 3), dtype=np.float32)
    elif crop is not None:
        cx, cy, cw, ch = crop
        out_w = out_h = 0
        out = np.empty((ch, cw, 3), dtype=np.float32)
    else:
        cx = cy = cw = ch = out_w = out_h = 0
        out = np.empty_like(x)
    ok = lib.fc_run_cached(
        opt_key, den_key, grain_key, lut_keys, params,
        opt_arr, len(opt_p), den_arr, len(den_p), grain_arr, len(grain_p), fin_arr, len(fin_p),
        x.ctypes.data, out.ctypes.data, pointers, lengths,
        cx, cy, cw, ch, out_w, out_h
    )
    if ok == 2:
        raise OverflowError('Frame exceeds Metal working set')
    if not ok:
        raise RuntimeError('Metal command failed')
    if not np.isfinite(out).all():
        raise RuntimeError('Non-finite Metal result')
    return out


def checked_render(rgb, cfg, tables, checkpoint, *, source_key=None, crop=None, out_size=None, region=None, exact_finish=False):
    """Gate each stock and filter on this device before displaying GPU pixels."""
    global _disabled
    from .preview import cpu
    active_scan = getattr(cfg, 'active_scan', None)
    key = (cfg.stock, cfg.extra_filter or cfg.filtered, bool(getattr(cfg, 'virtual', None)),
           cfg.use_area_grain, cfg.use_stock_grain, bool(getattr(cfg, 'use_one_light', False)),
           getattr(cfg, 'active_paper', None), active_scan is not None,
           bool(getattr(cfg, 'use_asymmetric_dir', False)), bool(getattr(cfg, 'use_two_pop_grain', False)))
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
        if source_key is not None or out_size is not None or crop is not None or region is not None or exact_finish:
            return _run_cached(lib, rgb, cfg, tables, source_key=source_key, crop=crop,
                               out_size=out_size, region=region, exact_finish=exact_finish)
        return _run(lib, rgb, cfg, tables)
    except OverflowError:
        return None  # This frame needs the CPU filter, leave other sizes enabled.
    except RuntimeError as error:
        _disabled = True
        print(f'{error}. Using CPU previews.', file=sys.stderr)
        return None
