"""Separately versioned pre-gamut rendering path for Scan finishes.

Whenever Scan is inactive (absent, identity, Lightbox, or unsupported material),
callers route directly to the unmodified legacy renderers. When Scan is active,
this module stops before display gamut compression so floating-point values
outside [0, 1] remain available to the Scan transform and optional native detail,
ending with one final display gamut compression.
"""
import ctypes as C
from dataclasses import replace
from functools import lru_cache
from hashlib import sha256
import math
import os
from pathlib import Path
import subprocess
import sys

import numpy as np

from . import balance, catalog, fast, halation, material, negative_fidelity, optics, papers, review, slide_view, spectra
from .detail import _add_noise, _margin
from .scan import ScanFinish, apply_scan_reference

HERE = Path(__file__).resolve().parent
_KERNEL_SOURCES = ('ScanKernel.hpp', 'ScanIndependent.hpp', 'IndependentGrain.hpp', 'scan_kernel.cpp')


class CScanParams(C.Structure):
    _fields_ = [(name, C.c_float) for name in (
        'exposure', 'midtones', 'contrast', 'shadows', 'highlights',
        'black_clip', 'white_clip', 'blacks', 'whites',
        'shadow_rolloff', 'highlight_rolloff',
        'warmth', 'tint', 'saturation',
        'shadows_warmth', 'shadows_tint',
        'midtones_warmth', 'midtones_tint',
        'highlights_warmth', 'highlights_tint',
        'shadow_end', 'highlight_start', 'feather',
        'sharpen_amount', 'sharpen_radius', 'sharpen_threshold',
        'grain_smooth', 'chroma_smooth',
    )]


def _to_cparams(s: ScanFinish) -> CScanParams:
    return CScanParams(*s.params28())


@lru_cache(maxsize=1)
def _library():
    h = sha256()
    for name in _KERNEL_SOURCES:
        h.update((HERE / name).read_bytes())
    digest = h.hexdigest()[:20]
    root = HERE.parent / '.work' / 'kernels'
    root.mkdir(parents=True, exist_ok=True)
    ext = '.dylib' if sys.platform == 'darwin' else '.so'
    target = root / f'scan-{digest}{ext}'
    if not target.is_file():
        tmp = target.with_name(f'{target.name}.{os.getpid()}.tmp')
        cmd = [
            'clang++', '-std=c++17', '-O3', '-fPIC', '-fno-math-errno',
            '-dynamiclib' if sys.platform == 'darwin' else '-shared',
            str(HERE / 'scan_kernel.cpp'), '-o', str(tmp),
        ]
        if sys.platform == 'darwin':
            cmd.extend(['-framework', 'Accelerate'])
        subprocess.run(cmd, check=True)
        os.replace(tmp, target)
    lib = C.CDLL(str(target))
    lib.fc_finish_pregamut.argtypes = [
        C.c_size_t, C.c_void_p, C.c_void_p,
        C.c_int, C.c_void_p, C.c_float,
        C.c_void_p, C.c_void_p, C.c_int, C.c_void_p, C.c_void_p,
    ]
    lib.fc_scan_apply.argtypes = [C.c_size_t, C.c_void_p, C.POINTER(CScanParams), C.c_int]
    lib.fc_scan_detail.argtypes = [C.c_void_p, C.c_int, C.c_int, C.POINTER(CScanParams), C.c_int]
    lib.fc_scan_slide_open.argtypes = [C.c_char_p]
    lib.fc_scan_slide_open.restype = C.c_void_p
    lib.fc_scan_slide_close.argtypes = [C.c_void_p]
    lib.fc_scan_slide_pad.argtypes = [C.c_void_p, C.c_int, C.POINTER(C.c_double)]
    lib.fc_scan_slide_pad.restype = C.c_int
    lib.fc_scan_slide_render.argtypes = [
        C.c_void_p, C.c_void_p, C.c_int, C.c_int,
        C.POINTER(C.c_double), C.c_uint32, C.c_int, C.c_int,
        C.c_void_p, C.c_int, C.c_int, C.c_int,
    ]
    lib.fc_scan_slide_render.restype = C.c_int
    return lib


@lru_cache(maxsize=8)
def _slide_handle(path_str: str):
    lib = _library()
    handle = lib.fc_scan_slide_open(path_str.encode())
    if not handle:
        raise RuntimeError(f'Could not open independent slide pack {path_str}')
    return handle


def _pregamut_paper_finish(d, p, controls, bias, stock, code, *, use_asym=False):
    """Exact pre-gamut linear sRGB after paper viewing, slide viewing, or Lab Scan M."""
    if p.paper is not None:
        lamp = p.lamp * 10.0 ** (p.filters @ bias)[:, None]
        paper_x = material._transmit(d, p.film.dye, lamp)
        e = np.log10(np.maximum(paper_x, 1e-15)) + material._LOG2 * controls.print_ev
        if catalog.uses_scanner(stock, code):
            if use_asym:
                spec = negative_fidelity.scan_spec_asym(stock, 'lab_scan_m')
            else:
                spec = review.scan_spec(stock, 'lab_scan_m') if stock in review.DEFAULTS else papers.scan_spec(stock, 'lab_scan_m')
            return papers.scan_eval(e, spec)
        return material._transmit(p.paper.develop(e), p.paper.dye, p.view)
    return material._transmit(d, p.film.dye, p.view)


def apply_scan_cpu(pregamut_rgb: np.ndarray, scan: ScanFinish, *, apply_gamut: bool = True) -> np.ndarray:
    """Apply Tone + Color (+ optional Detail) + single gamut compression in compiled C++."""
    arr = np.array(pregamut_rgb, dtype=np.float32, copy=True, order='C')
    h, w = arr.shape[:2]
    lib = _library()
    cp = _to_cparams(scan)
    if scan.has_detail:
        lib.fc_scan_apply(h * w, arr.ctypes.data, C.byref(cp), 0)
        lib.fc_scan_detail(arr.ctypes.data, w, h, C.byref(cp), 1 if apply_gamut else 0)
    else:
        lib.fc_scan_apply(h * w, arr.ctypes.data, C.byref(cp), 1 if apply_gamut else 0)
    return arr


def pregamut_variant(rgb: np.ndarray, recipe, region=None, checkpoint=lambda: None) -> np.ndarray:
    """Render pre-gamut linear sRGB for an independent E100 .fcv variant."""
    from . import filters, variants
    cfg = recipe.settings
    path, _ = variants.resolve(cfg.stock_variant)
    handle = _slide_handle(str(path))
    lib = _library()
    f = cfg.finish
    ctl = recipe.final
    controls = (C.c_double * 8)(
        ctl.film_ev, ctl.print_ev, ctl.warmth, ctl.tint,
        f.grain, f.halation, f.diffusion, f.gate_mm,
    )
    filt = filters.CODES.index(cfg.active_filter) if cfg.active_filter else 0
    h, w = rgb.shape[:2]
    full_edge = max(h, w)
    pad = lib.fc_scan_slide_pad(handle, full_edge, controls)
    if region is None:
        rx, ry, rw, rh = 0, 0, w, h
    else:
        rx, ry, rw, rh = region
    out = np.empty((rh, rw, 3), dtype=np.float32)
    stripe_h = max(32, min(rh, (4 * 1024 * 1024) // max(1, rw)))
    for y0 in range(0, rh, stripe_h):
        checkpoint()
        sh = min(stripe_h, rh - y0)
        top = max(0, ry + y0 - pad)
        left = max(0, rx - pad)
        bottom = min(h, ry + y0 + sh + pad)
        right = min(w, rx + rw + pad)
        tile_in = np.ascontiguousarray(rgb[top:bottom, left:right], dtype=np.float32)
        tile_out = np.empty_like(tile_in)
        ok = lib.fc_scan_slide_render(
            handle, tile_in.ctypes.data, right - left, bottom - top,
            controls, f.seed, filt, 1 if cfg.lightbox else 0,
            tile_out.ctypes.data, full_edge, left, top,
        )
        if not ok:
            raise RuntimeError('Independent E100 pre-gamut render failed')
        cy0 = (ry + y0) - top
        cx0 = rx - left
        out[y0:y0 + sh] = tile_out[cy0:cy0 + sh, cx0:cx0 + rw]
    return out


def pregamut_reference_crop(photo, recipe, x: int, y: int, width: int, height: int) -> np.ndarray:
    """Reference 81-band pre-gamut linear sRGB crop (float32, unclipped)."""
    cfg = recipe.settings
    film = cfg.stock
    f = cfg.finish
    a = photo.rgb
    h, w = a.shape[:2]
    if cfg.independent_variant:
        return pregamut_variant(a, recipe, (x, y, width, height))
    ctl = recipe.final
    spatial = bool(f.grain or f.diffusion or f.halation)
    one_light = bool(cfg.use_one_light)
    scene_wb = balance.canonical_wb(recipe.scene_wb) if (not one_light and catalog.uses_lab_timing(film)) else None
    paper_code = cfg.active_paper
    use_asym = bool(getattr(cfg, 'use_asymmetric_dir', False))
    use_twopop = bool(getattr(cfg, 'use_two_pop_grain', False))
    custom_lamp = one_light or scene_wb is not None or bool(paper_code)
    pitch = f.gate_mm * 1000.0 / max(h, w)
    optic = catalog.optic(film)
    pad = _margin(optic, pitch, f, film) if spatial else 0
    top, left = max(y - pad, 0), max(x - pad, 0)
    bottom, right = min(h, y + height + pad), min(w, x + width + pad)
    tile = a[top:bottom, left:right]
    base_proc = (negative_fidelity.process_asym(film, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
                 if use_asym else catalog.balance_process(film, one_light=one_light, scene_wb=scene_wb, paper=paper_code))
    if cfg.extra_filter:
        from . import stock_lab
        if cfg.virtual:
            vp = stock_lab.process(cfg.virtual)
            process = replace(base_proc, film=vp.film, strength=vp.strength) if (custom_lamp or use_asym) else vp
        else:
            process = base_proc
        exposure = catalog.balance_exposure(film, process.film.sensitivity, cfg.extra_filter)
    elif cfg.virtual:
        from . import stock_lab
        vp = stock_lab.process(cfg.virtual)
        process = replace(base_proc, film=vp.film, strength=vp.strength) if (custom_lamp or use_asym) else vp
        exposure = catalog.exposure_table(film, process.film.sensitivity, 0, cfg.filtered)
    else:
        exposure = catalog.table(film, 0, cfg.filtered)
        process = base_proc
    if cfg.lightbox:
        process = slide_view.for_view(process, cfg.slide_view)
    dir_k = negative_fidelity.dir_matrix(film, scale=negative_fidelity.dir_scale_for_process(film, process)) if use_asym else None
    bias = np.array([ctl.warmth, ctl.tint])
    step = max(1, material._TILE // max(1, tile.shape[1]))
    if not spatial:
        result = np.empty(tile.shape, dtype=np.float32)
        for start in range(0, len(tile), step):
            block = tile[start:start + step].reshape(-1, 3)
            incident = spectra.expose(np.maximum(block.astype(float), 0.0), exposure)
            density = (negative_fidelity.density_asym(incident, process, ctl, dir_k)
                       if dir_k is not None else material._density(incident, process, ctl, bias))
            result[start:start + step].reshape(-1, 3)[:] = _pregamut_paper_finish(
                density, process, ctl, bias, film, paper_code, use_asym=use_asym)
        return result
    field = np.empty(tile.shape, 'f')
    for start in range(0, len(tile), step):
        block = tile[start:start + step].reshape(-1, 3)
        field[start:start + step].reshape(-1, 3)[:] = spectra.expose(np.maximum(block.astype(float), 0.0), exposure)
    temp = np.empty(field.shape[:2], 'f')
    if f.halation and halation.has_spectral(film):
        if f.diffusion:
            optics._optical(field, pitch, optic, 0.0, f.diffusion, temp)
        ht, hp = halation.exposure_tables(film, process.film.sensitivity if cfg.virtual else None, cfg.active_filter)
        halation.apply_reference(field, tile, ht, hp, pitch, f.halation, halation.reference_ratios(film), temp)
    else:
        optics._optical(field, pitch, optic, f.halation, f.diffusion, temp)
    for start in range(0, len(tile), step):
        cell = field[start:start + step].reshape(-1, 3)
        cell[:] = (negative_fidelity.density_asym(cell.astype(float), process, ctl, dir_k)
                   if dir_k is not None else material._density(cell.astype(float), process, ctl, bias))
    if f.diffusion:
        optics._adjacency(field, pitch, optic, f.diffusion, temp)
    del temp
    central = field if field.shape[:2] == (height, width) else field[y - top:y - top + height, x - left:x - left + width].copy()
    maximum = process.film.develop(np.full((1, 3), process.film.hi if process.paper else process.film.lo))[0]
    if f.grain and use_twopop:
        tp = (negative_fidelity.compute_two_pop_params(process.film, process.offsets, optic)
              if cfg.virtual else negative_fidelity.two_pop_params(film))
        negative_fidelity.add_noise_two_pop(central, (y, x), (h, w), film, f.seed, f.grain, pitch, maximum, tp)
    elif f.grain and cfg.use_area_grain:
        if catalog.is_custom(film):
            catalog.add_noise(central, (y, x), (h, w), film, f.seed, f.grain, pitch, maximum)
        else:
            cfg.grain_renderer.add_noise(central, (y, x), (h, w), film, f.seed, f.grain, pitch, maximum)
    elif f.grain:
        _add_noise(central, (y, x), (h, w), optic, f, pitch, maximum)
    pixels = central.reshape(-1, 3)
    for start in range(0, len(pixels), material._TILE):
        block = pixels[start:start + material._TILE]
        block[:] = _pregamut_paper_finish(np.clip(block.astype(float), 0.0, maximum), process, ctl, bias, film, paper_code, use_asym=use_asym)
    return central


def pregamut_accelerated(rgb: np.ndarray, cfg, t, checkpoint, cache=None) -> np.ndarray:
    """Accelerated CPU pre-gamut linear sRGB matching preview.cpu up to viewing."""
    x = fast._f(rgb)
    h, w, channels = x.shape
    n = h * w
    if not n or channels != 3 or n > 2**31 - 1:
        raise RuntimeError('Unexpected preview dimensions')
    native = fast._library()
    scan_lib = _library()
    f = cfg.finish
    optic = catalog.optic(cfg.stock)
    pitch = f.gate_mm * 1000.0 / max(w, h)
    if f.diffusion or f.halation:
        plane = np.empty((h, w), np.float32)
        temp = np.empty_like(plane)
    key = (cfg.stock, f.gate_mm, f.halation, f.diffusion, t.exposure.tobytes()) if cache else None
    field = cache.lookup(rgb, key) if cache else None
    if field is None:
        field = np.empty_like(x)
        native.fc_expose(n, x.ctypes.data, field.ctypes.data, spectra.N, t.exposure.ctypes.data)
        checkpoint()
        if f.diffusion or f.halation:
            if f.halation and t.halation_tir is not None:
                if f.diffusion:
                    fast._scatter(field, plane, temp, pitch, optic, 0.0, f.diffusion, inhibit=False)
                halation.apply_fast(field, x, t.halation_tir, t.halation_plate,
                                    pitch, f.halation, t.halation_ratios, plane, temp)
            else:
                fast._scatter(field, plane, temp, pitch, optic, f.halation, f.diffusion, inhibit=False)
        if cache:
            cache.store(rgb, key, field)
    checkpoint()
    out = field.ctypes.data
    if getattr(t, 'dir_k', None) is not None:
        negative_fidelity.apply_develop_asym_cpu(field, t.shift, t.dir_k, t.film)
    else:
        native.fc_develop(n, out, t.shift.ctypes.data, t.strength, t.film.ctypes.data)
    if f.diffusion:
        fast._scatter(field, plane, temp, pitch, optic, f.halation, f.diffusion, inhibit=True)
    if f.diffusion or f.halation:
        del plane, temp
    checkpoint()
    if f.grain:
        if getattr(t, 'two_pop', None) is not None:
            negative_fidelity.apply_grain_twopop_cpu(field, cfg.stock, int(f.seed), f.grain, pitch, t.inverse, t.two_pop)
        elif cfg.use_area_grain:
            from . import grain_v2
            weights = grain_v2.kernel(optic.grain_um, pitch)
            radius = len(weights) // 2
            taps = fast._f(weights[radius:])
            keys = np.random.Philox(seed=f.seed).state['state']['key']
            scale = grain_v2.SCALE.get(cfg.stock, 1.0) if cfg.use_stock_grain else 1.0
            native.fc_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                            f.grain * optic.concentration_rms * scale, optic.correlation, t.inverse.ctypes.data)
        else:
            fast._grain(field, pitch, optic, f.seed, f.grain, t.inverse)
        checkpoint()
    scan_lib.fc_finish_pregamut(
        n, out, t.inverse.ctypes.data,
        fast._GRID_LIGHT if t.light is not None else 0,
        t.light.ctypes.data if t.light is not None else None,
        t.paper_ev, t.paper.ctypes.data, t.paper_inverse.ctypes.data,
        t.grid, t.view.ctypes.data, t.matrix.ctypes.data,
    )
    return field


def render_accelerated_cpu(rgb: np.ndarray, cfg, t, checkpoint, cache=None) -> np.ndarray:
    """Accelerated CPU render with active Scan finish."""
    pre = pregamut_accelerated(rgb, cfg, t, checkpoint, cache)
    return apply_scan_cpu(pre, cfg.active_scan, apply_gamut=True)


def render_full_frame(photo, recipe, edge=None, *, accelerated: bool = False, checkpoint=lambda: None) -> np.ndarray:
    """Full-frame render when recipe.settings.active_scan is active."""
    from .photo import resize
    cfg = recipe.settings
    scan = cfg.active_scan
    assert scan is not None
    rgb = photo.rgb if edge is None else resize(photo.rgb, edge)
    if cfg.independent_variant:
        pre = pregamut_variant(rgb, recipe, None, checkpoint)
        return apply_scan_cpu(pre, scan, apply_gamut=True)
    if accelerated:
        from . import preview
        t = preview.prepare(recipe)
        return render_accelerated_cpu(rgb, cfg, t, checkpoint)
    ph = replace(photo, rgb=rgb)
    pre = pregamut_reference_crop(ph, recipe, 0, 0, rgb.shape[1], rgb.shape[0])
    if scan.has_detail:
        # Apply Tone+Color in float64 reference, then exact native-scale detail + gamut.
        toned = apply_scan_reference(pre, scan, apply_gamut=False)
        arr = np.ascontiguousarray(toned, dtype=np.float32)
        h, w = arr.shape[:2]
        cp = _to_cparams(scan)
        _library().fc_scan_detail(arr.ctypes.data, w, h, C.byref(cp), 1)
        return arr
    return apply_scan_reference(pre, scan, apply_gamut=True)


def render_native_crop(photo, recipe, x: int, y: int, width: int, height: int, *, checkpoint=lambda: None) -> np.ndarray:
    """Native-resolution reference crop with automatic detail padding before cropping."""
    cfg = recipe.settings
    scan = cfg.active_scan
    if scan is None:
        from .detail import native_crop
        return native_crop(photo, recipe, x, y, width, height)
    h, w = photo.rgb.shape[:2]
    if not (0 <= x < x + width <= w and 0 <= y < y + height <= h):
        raise ValueError('A crop must be inside the frame')
    pad = scan.detail_margin
    top, left = max(y - pad, 0), max(x - pad, 0)
    bottom, right = min(h, y + height + pad), min(w, x + width + pad)
    pre = pregamut_reference_crop(photo, recipe, left, top, right - left, bottom - top)
    checkpoint()
    if scan.has_detail:
        toned = apply_scan_reference(pre, scan, apply_gamut=False)
        arr = np.ascontiguousarray(toned, dtype=np.float32)
        cp = _to_cparams(scan)
        _library().fc_scan_detail(arr.ctypes.data, right - left, bottom - top, C.byref(cp), 1)
        return arr[y - top:y - top + height, x - left:x - left + width].copy()
    return apply_scan_reference(pre, scan, apply_gamut=True)
