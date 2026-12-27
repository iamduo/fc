"""Prepare preview-only tables for either device. Export and replay never import this module."""
import ctypes as C
from dataclasses import dataclass, replace
from functools import lru_cache
import math
import os
import numpy as np

from . import balance, catalog, fast, fast_ops, halation, material, optics, slide_view, spectra
from .types import MATERIALS


@dataclass(frozen=True)
class Tables:
    exposure: np.ndarray
    film: np.ndarray
    inverse: np.ndarray
    paper: np.ndarray
    paper_inverse: np.ndarray
    light: np.ndarray | None
    view: np.ndarray
    matrix: np.ndarray
    shift: np.ndarray
    strength: float
    paper_ev: float
    grid: int
    keys: tuple = ()
    halation_tir: np.ndarray | None = None
    halation_plate: np.ndarray | None = None
    halation_ratios: np.ndarray | None = None


@lru_cache(maxsize=12)
def _variation_grid(name, dye_bytes, ceiling, size, bias, one_light=False, scene_wb=None, paper_code=None):
    """Only a dye or density range change requires a new transmission grid."""
    p = catalog.balance_process(name, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
    dye = np.frombuffer(dye_bytes, np.float64).reshape(3, -1)
    weights = (p.lamp * 10.**(p.filters @ bias)[:, None] if p.paper
               else p.view @ spectra.SRGB_TO_XYZ.T)
    fast_res = fast_ops.build_spectral_lut(dye, np.asarray(ceiling), weights, size, 1 if p.paper else 0)
    if fast_res is not None:
        return fast_res
    layer = replace(p.film, dye=dye)
    result = np.empty((size**3, 3))
    for start, slab in fast._transmission(layer, size, np.asarray(ceiling)):
        light = slab @ weights
        result[start:start+len(slab)] = (np.log10(np.maximum(light, 1.e-15))
                                         if p.paper else np.log2(light))
    if not np.isfinite(result).all():
        raise RuntimeError('Invalid preview table')
    return fast._quad(result)


def prepare(recipe):
    cfg, ctl = recipe.settings, recipe.final
    name = cfg.stock
    bias = np.array([ctl.warmth, ctl.tint])
    one_light = bool(getattr(cfg, 'one_light', False)) and catalog.has_one_light_enlarger(name)
    scene_wb = balance.canonical_wb(getattr(recipe, 'scene_wb', None)) if (not one_light and catalog.uses_lab_timing(name)) else None
    paper_code = getattr(cfg, 'active_paper', None)
    custom_lamp = one_light or scene_wb is not None or bool(paper_code)
    grid = 81 if (cfg.filtered or cfg.extra_filter or catalog.uses_scanner(name, paper_code)) or name not in MATERIALS else fast._GRID_VIEW
    base = catalog.paper_prepared(name, grid, paper_code) if paper_code else catalog.prepared(name, grid)
    p, exposure, film, inv, ceiling, _, paper, pinv, view, matrix = base
    if custom_lamp:
        p = catalog.balance_process(name, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
    if cfg.filtered and not cfg.extra_filter:
        exposure = fast._quad(catalog.table(name, 0, True)) if catalog.is_review(name) else fast._filtered_table(name)
    light = None
    variation = getattr(cfg, 'virtual', None)
    if variation and variation.changes:
        # Stock Lab is optional. Its process contains the draft's own curves,
        # sensitometry, interlayer interaction and dye data, never a parent fit.
        from . import stock_lab
        vp = stock_lab.process(variation)
        p = replace(p, film=vp.film, strength=vp.strength) if custom_lamp else vp
        if not cfg.extra_filter:
            exposure = fast._quad(catalog.exposure_table(name, p.film.sensitivity, 0, cfg.filtered))
        film, maximum = fast._curves(p.film)
        if np.any(maximum <= 0):
            raise RuntimeError('Invalid preview density range')
        inv = fast._f(1. / maximum)
        if not (np.array_equal(ceiling, maximum) and np.array_equal(p.film.dye, base[0].film.dye)):
            dye = np.asarray(p.film.dye, np.float64).tobytes()
            if p.paper:
                light = _variation_grid(name, dye, tuple(maximum), fast._GRID_LIGHT, tuple(bias), one_light, scene_wb, paper_code)
            else:
                view = _variation_grid(name, dye, tuple(maximum), grid, (), False, None, None)
    if getattr(cfg, 'lightbox', False):
        matrix = fast._f(slide_view.matrix(p))
    if cfg.extra_filter:
        exposure = fast._quad(catalog.balance_exposure(name, p.film.sensitivity, cfg.extra_filter))
    if p.paper and light is None:
        light = catalog.balance_print_lut(name, *bias, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
    shift = fast._f(p.offsets + material._LOG2 * ctl.film_ev + (0 if p.paper else p.correction @ bias))
    vkey = tuple(sorted(variation.changes.items())) if (variation and variation.changes) else ()
    exp_key = (name, cfg.extra_filter or cfg.filtered, vkey)
    film_key = (name, vkey)
    lamp_key = (name, float(ctl.warmth), float(ctl.tint), vkey, one_light, scene_wb, paper_code) if p.paper else exp_key
    paper_key = (name, paper_code)
    view_key = (name, grid, vkey, paper_code)
    hal_tir = hal_plate = hal_ratios = None
    if halation.has_spectral(name):
        sens = p.film.sensitivity if (variation and variation.changes) else None
        ht, hp = halation.exposure_tables(name, sens, cfg.active_filter)
        hal_tir, hal_plate = fast._quad(ht), fast._quad(hp)
        hal_ratios = fast._f(halation.reference_ratios(name))
    return Tables(exposure, film, inv, paper, pinv, light, view, matrix, shift,
                  p.strength, material._LOG2 * ctl.print_ev, grid,
                  (exp_key, film_key, lamp_key, paper_key, view_key),
                  hal_tir, hal_plate, hal_ratios)


class ExposureCache:
    """One immutable pre-development field, owned by one decoded original."""

    def __init__(self):
        self.entry = None
        try:
            ram = os.sysconf('SC_PHYS_PAGES') * os.sysconf('SC_PAGE_SIZE')
        except (AttributeError, ValueError, OSError):
            ram = 0
        self.limit = min(768 << 20, ram // 48)

    def lookup(self, rgb, key):
        entry = self.entry
        if entry and entry[0] is rgb and entry[1] == key:
            return entry[2].copy()
        self.entry = None
        return None

    def store(self, rgb, key, field):
        if field.nbytes <= self.limit:
            try:
                saved = field.copy()
            except MemoryError:
                return
            saved.setflags(write=False)
            self.entry = (rgb, key, saved)


def _fast_scatter(ops, field, h, w, pitch, optic, hal_amt, diff_amt, *, inhibit, sa=0, sb=0):
    if inhibit:
        amts = (C.c_float * 3)(*(float(optic.inhibition[c] * diff_amt) for c in range(3)))
        if amts[0] or amts[1] or amts[2]:
            r, taps = fast._kernel(optic.inhibition_um / pitch)
            ops.fc_fast_mix_rgb(field.ctypes.data, field.ctypes.data, h, w, r, taps.ctypes.data, amts, 1, sa, sb)
        return
    if diff_amt:
        width = math.sqrt(diff_amt) / pitch
        # Scatter (all 3 channels packed!)
        rads_s = (C.c_int * 3)()
        taps_s = []
        ptrs_s = (C.c_void_p * 3)()
        amts_s = (C.c_float * 3)()
        for c in range(3):
            sig = optic.scatter_um[c] * width
            if sig <= 0.001:
                rads_s[c] = 0; ptrs_s[c] = 0; amts_s[c] = 0.0
            else:
                r, tp = fast._kernel(sig)
                taps_s.append(tp)
                rads_s[c] = r; ptrs_s[c] = tp.ctypes.data; amts_s[c] = 1.0
        if amts_s[0] or amts_s[1] or amts_s[2]:
            ops.fc_fast_mix_per_ch(field.ctypes.data, h, w, rads_s, ptrs_s, amts_s, 0, sa, sb)
        # Tail (all 3 channels packed!)
        rads_t = (C.c_int * 3)()
        taps_t = []
        ptrs_t = (C.c_void_p * 3)()
        amts_t = (C.c_float * 3)()
        for c in range(3):
            sig = optic.tail_um[c] * width
            amt = optic.tail_fraction[c]
            if amt == 0.0 or sig <= 0.001:
                rads_t[c] = 0; ptrs_t[c] = 0; amts_t[c] = 0.0
            else:
                r, tp = fast._kernel(sig)
                taps_t.append(tp)
                rads_t[c] = r; ptrs_t[c] = tp.ctypes.data; amts_t[c] = float(amt)
        if amts_t[0] or amts_t[1] or amts_t[2]:
            ops.fc_fast_mix_per_ch(field.ctypes.data, h, w, rads_t, ptrs_t, amts_t, 0, sa, sb)
    if hal_amt:
        near = [0.76 * optic.return_fraction[c] * hal_amt for c in range(3)]
        far = [0.24 * optic.return_fraction[c] * hal_amt / (1.0 - near[c]) for c in range(3)]
        if any(near) and optic.return_um / pitch > 0.001:
            r, tp = fast._kernel(optic.return_um / pitch)
            amts = (C.c_float * 3)(*(float(v) for v in near))
            ops.fc_fast_mix_rgb(field.ctypes.data, field.ctypes.data, h, w, r, tp.ctypes.data, amts, 0, sa, sb)
        if any(far) and optic.return_um * 2.6 / pitch > 0.001:
            r, tp = fast._kernel(optic.return_um * 2.6 / pitch)
            amts = (C.c_float * 3)(*(float(v) for v in far))
            ops.fc_fast_mix_rgb(field.ctypes.data, field.ctypes.data, h, w, r, tp.ctypes.data, amts, 0, sa, sb)


def _fast_spectral_halation(ops, field, x, hal_tir, hal_plate, pitch, hal_amt, ratios, sa=0, sb=0):
    h, w = field.shape[:2]
    n = h * w
    eff = halation.effective_amount(hal_amt)
    hbuf = np.empty_like(x)
    ops.fc_fast_expose(n, x.ctypes.data, hbuf.ctypes.data, spectra.N, hal_tir.ctypes.data)
    for weight, sigma_um in zip(halation.TIR_WEIGHTS, halation.TIR_SIGMAS_UM):
        g = float(eff * weight)
        if g == 0.0:
            continue
        sigma = sigma_um / pitch
        if sigma <= 0.001:
            field += g * hbuf
            continue
        r, tp = fast._kernel(sigma)
        amts = (C.c_float * 3)(g, g, g)
        ops.fc_fast_mix_rgb(hbuf.ctypes.data, field.ctypes.data, h, w, r, tp.ctypes.data, amts, 2, sa, sb)
    ops.fc_fast_expose(n, x.ctypes.data, hbuf.ctypes.data, spectra.N, hal_plate.ctypes.data)
    sigma_p = halation.PLATE_SIGMA_UM / pitch
    ge = float(eff)
    if sigma_p <= 0.001:
        field += ge * hbuf
    else:
        r, tp = fast._kernel(sigma_p)
        amts = (C.c_float * 3)(ge, ge, ge)
        ops.fc_fast_mix_rgb(hbuf.ctypes.data, field.ctypes.data, h, w, r, tp.ctypes.data, amts, 2, sa, sb)
    del hbuf
    inv_d = np.asarray(1.0 / (1.0 + eff * ratios), dtype=np.float32)
    np.maximum(field, 0.0, out=field)
    field *= inv_d


def cpu(rgb, cfg, tables, checkpoint, cache=None):
    """Use the accelerated SIMD CPU kernels with a draft's tables or cancellable full-size pass."""
    x = fast._f(rgb)
    h, w, channels = x.shape
    n = h*w
    if not n or channels != 3 or n > 2**31-1:
        raise RuntimeError('Unexpected preview dimensions')
    native = fast._library()
    ops = fast_ops.library()
    t, f = tables, cfg.finish
    optic = catalog.optic(cfg.stock)
    pitch = f.gate_mm*1000./max(w, h)
    if ops is not None:
        sa = sb = 0
        try:
            if f.diffusion or f.halation:
                sa = ops.fc_alloc(n * 16)
                sb = ops.fc_alloc(n * 16)
            key = (cfg.stock, f.gate_mm, f.halation, f.diffusion, t.exposure.tobytes()) if cache else None
            field = cache.lookup(rgb, key) if cache else None
            if field is None:
                field = np.empty_like(x)
                ops.fc_fast_expose(n, x.ctypes.data, field.ctypes.data, spectra.N, t.exposure.ctypes.data)
                checkpoint()
                if f.diffusion or f.halation:
                    if f.halation and t.halation_tir is not None:
                        if f.diffusion:
                            _fast_scatter(ops, field, h, w, pitch, optic, 0., f.diffusion, inhibit=False, sa=sa, sb=sb)
                        _fast_spectral_halation(ops, field, x, t.halation_tir, t.halation_plate,
                                                pitch, f.halation, t.halation_ratios, sa=sa, sb=sb)
                    else:
                        _fast_scatter(ops, field, h, w, pitch, optic, f.halation, f.diffusion, inhibit=False, sa=sa, sb=sb)
                if cache:
                    cache.store(rgb, key, field)
            checkpoint()
            out = field.ctypes.data
            ops.fc_fast_develop(n, out, t.shift.ctypes.data, t.strength, t.film.ctypes.data)
            if f.diffusion:
                _fast_scatter(ops, field, h, w, pitch, optic, f.halation, f.diffusion, inhibit=True, sa=sa, sb=sb)
        finally:
            if sa: ops.fc_free(sa)
            if sb: ops.fc_free(sb)
        checkpoint()
        if f.grain:
            keys = np.random.Philox(seed=int(f.seed)).state['state']['key']
            if cfg.use_area_grain:
                from . import grain_v2
                weights = grain_v2.kernel(optic.grain_um, pitch)
                radius = len(weights) // 2
                taps = fast._f(weights[radius:])
                scale = grain_v2.SCALE.get(cfg.stock, 1.) if cfg.use_stock_grain else 1.
                ops.fc_fast_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                                  f.grain * optic.concentration_rms * scale, optic.correlation, t.inverse.ctypes.data)
            else:
                sigma = math.sqrt((optic.grain_um / pitch) ** 2 + 1. / 12.)
                r = int(4. * sigma + .5)
                wt = np.exp(-.5 * (np.arange(-r, r + 1) / sigma) ** 2)
                taps = fast._f(wt[r:] / wt.sum())
                normalize = float(wt.sum() ** 2 / (wt @ wt))
                strength = f.grain * optic.concentration_rms * optics._integrated_rms(optic.grain_um, pitch)
                ops.fc_fast_grain(out, h, w, keys.ctypes.data, r, taps.ctypes.data,
                                  normalize * strength, optic.correlation, t.inverse.ctypes.data)
            checkpoint()
        ops.fc_fast_finish(n, out, t.inverse.ctypes.data, fast._GRID_LIGHT if t.light is not None else 0,
                           t.light.ctypes.data if t.light is not None else None, t.paper_ev,
                           t.paper.ctypes.data, t.paper_inverse.ctypes.data, t.grid,
                           t.view.ctypes.data, t.matrix.ctypes.data)
        return field
    native = fast._library()
    # Light spread precedes exposure offsets, film curves and grain. Reuse
    # only if the original, sensitivity (including filter) and optics agree.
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
                    fast._scatter(field, plane, temp, pitch, optic, 0., f.diffusion, inhibit=False)
                halation.apply_fast(field, x, t.halation_tir, t.halation_plate, pitch,
                                    f.halation, t.halation_ratios, plane, temp)
            else:
                fast._scatter(field, plane, temp, pitch, optic, f.halation, f.diffusion, inhibit=False)
        if cache:
            cache.store(rgb, key, field)
    checkpoint()
    out = field.ctypes.data
    native.fc_develop(n, out, t.shift.ctypes.data, t.strength, t.film.ctypes.data)
    if f.diffusion:
        fast._scatter(field, plane, temp, pitch, optic, f.halation, f.diffusion, inhibit=True)
    if f.diffusion or f.halation:
        del plane, temp
    checkpoint()
    if f.grain:
        if cfg.use_area_grain:
            from . import grain_v2
            weights = grain_v2.kernel(optic.grain_um, pitch)
            radius = len(weights)//2
            taps = fast._f(weights[radius:])
            keys = np.random.Philox(seed=f.seed).state['state']['key']
            scale = grain_v2.SCALE.get(cfg.stock, 1.) if cfg.use_stock_grain else 1.
            native.fc_grain(out, h, w, keys.ctypes.data, radius, taps.ctypes.data,
                            f.grain*optic.concentration_rms*scale, optic.correlation, t.inverse.ctypes.data)
        else:
            fast._grain(field, pitch, optic, f.seed, f.grain, t.inverse)
        checkpoint()
    native.fc_finish(n, out, t.inverse.ctypes.data, fast._GRID_LIGHT if t.light is not None else 0,
                     t.light.ctypes.data if t.light is not None else None, t.paper_ev,
                     t.paper.ctypes.data, t.paper_inverse.ctypes.data, t.grid,
                     t.view.ctypes.data, t.matrix.ctypes.data)
    return field


def render(recipe, display, settled, checkpoint, cache=None, *, crop=None, target_edge=None, rgba16=False):
    from . import metal
    cfg = recipe.settings
    if display.digest != recipe.source or display.anchor != recipe.anchor or not recipe.matches_profile(display):
        raise ValueError('Preview source differs from the recipe')
    variant = getattr(cfg, 'virtual', None)
    current = cfg.renderer_for(recipe.scene_wb)
    if current != recipe.model:
        raise ValueError('Material changed since resolution')
    if cfg.stock_variant:
        from . import variants
        return variants.render(display.rgb, recipe, checkpoint=checkpoint), 'cpu'
    if cfg.stock == 'neutral':
        return recipe.full_frame(display, accelerated=True), 'cpu'
    device = metal.available()
    if not device and not settled and not variant:
        return recipe.full_frame(display, accelerated=True), 'cpu'
    tables = prepare(recipe)
    checkpoint()
    if device:
        rgb = display.rgb
        h, w = rgb.shape[:2]
        crop_box = None
        out_size = None
        if target_edge and max(h, w) > target_edge:
            from .framing import bounds
            cx, cy, cw, ch = bounds(crop, w, h)
            if max(cw, ch) > target_edge:
                scale = target_edge / max(cw, ch)
                out_size = (max(1, round(cw * scale)), max(1, round(ch * scale)))
                crop_box = (cx, cy, cw, ch)
        if rgba16 and crop is not None and crop_box is None:
            from .framing import bounds
            crop_box = bounds(crop, w, h)
        flat = rgb.ravel()
        sample = (flat[:3].tobytes(), flat[-3:].tobytes()) if flat.size >= 3 else ()
        source_key = (id(rgb), display.digest, display.anchor, cfg.raw_exposure, cfg.auto_exposure,
                      cfg.raw_profile_version, rgb.shape, display.info.get('decoder'), sample)
        result = metal.checked_render(rgb, cfg, tables, checkpoint,
                                      source_key=source_key, crop=crop_box, out_size=out_size,
                                      rgba16=rgba16)
        if result is not None:
            if not rgba16 and target_edge and out_size is None:
                from .framing import frame as framed
                result = framed(result, crop)
            return result, 'metal'
    return cpu(display.rgb, cfg, tables, checkpoint, cache if settled else None), 'cpu'


def detail(recipe, photo, x, y, width, height, checkpoint, *, rgba16=False):
    """Render a native-resolution inspection tile on Metal GPU with full-frame coordinates."""
    from . import metal
    cfg = recipe.settings
    if (photo.digest != recipe.source or photo.anchor != recipe.anchor or not recipe.matches_profile(photo)
            or cfg.renderer_for(recipe.scene_wb) != recipe.model):
        raise ValueError('The source and material must match the recipe')
    h, w = photo.rgb.shape[:2]
    if not (0 <= x < x + width <= w and 0 <= y < y + height <= h):
        raise ValueError('A crop must be inside the frame')
    if cfg.stock_variant:
        from . import variants
        return variants.render(photo.rgb, recipe, (x, y, width, height), checkpoint)
    if cfg.stock == 'neutral' or not metal.available():
        return None
    f = cfg.finish
    optic = catalog.optic(cfg.stock)
    pitch = f.gate_mm * 1000. / max(h, w)
    pad = 0
    if f.diffusion or f.halation:
        from .detail import _margin
        pad = _margin(optic, pitch, f, cfg.stock)
    if f.grain:
        if cfg.use_area_grain:
            from . import grain_v2
            grain_pad = len(grain_v2.kernel(optic.grain_um, pitch)) // 2
        else:
            grain_pad = int(4 * math.sqrt((optic.grain_um / pitch) ** 2 + 1. / 12.) + 0.5)
        if grain_pad > 24:
            return None
        pad = max(pad, grain_pad)
    top, left = max(y - pad, 0), max(x - pad, 0)
    bottom, right = min(h, y + height + pad), min(w, x + width + pad)
    tables = prepare(recipe)
    # Build exact 81-band spectral weights so 1:1 inspection matches the
    # computational reference without 3D LUT interpolation error.
    one_light = bool(getattr(cfg, 'one_light', False)) and catalog.has_one_light_enlarger(cfg.stock)
    scene_wb = balance.canonical_wb(getattr(recipe, 'scene_wb', None)) if (not one_light and catalog.uses_lab_timing(cfg.stock)) else None
    paper_code = getattr(cfg, 'active_paper', None)
    if catalog.uses_scanner(cfg.stock, paper_code):
        return None
    custom_lamp = one_light or scene_wb is not None or bool(paper_code)
    variation = getattr(cfg, 'virtual', None)
    if variation and variation.changes:
        from . import stock_lab
        vp = stock_lab.process(variation)
        proc = replace(catalog.balance_process(cfg.stock, one_light=one_light, scene_wb=scene_wb, paper=paper_code), film=vp.film, strength=vp.strength) if custom_lamp else vp
    else:
        proc = catalog.balance_process(cfg.stock, one_light=one_light, scene_wb=scene_wb, paper=paper_code)
    if cfg.lightbox:
        proc = slide_view.for_view(proc, cfg.slide_view)
    ctl = recipe.final
    bias = np.array([ctl.warmth, ctl.tint])
    ln10 = math.log(10.)
    if proc.paper:
        spectral = np.zeros((324, 4), dtype=np.float32)
        spectral[0:81, :3] = (-ln10) * proc.film.dye.T
        spectral[81:162, :3] = proc.lamp * 10.**(proc.filters @ bias)[:, None]
        spectral[162:243, :3] = (-ln10) * proc.paper.dye.T
        spectral[243:324, :3] = proc.view
    else:
        spectral = np.zeros((162, 4), dtype=np.float32)
        spectral[0:81, :3] = (-ln10) * proc.film.dye.T
        spectral[81:162, :3] = proc.view
    vkey = tuple(sorted(variation.changes.items())) if (variation and variation.changes) else ()
    exp_key, film_key, _, paper_key, view_key = tables.keys
    exact_lamp_key = ('exact', cfg.stock, float(ctl.warmth), float(ctl.tint), vkey, one_light, scene_wb, paper_code, cfg.lightbox)
    exact_tables = replace(tables, light=spectral, keys=(exp_key, film_key, exact_lamp_key, paper_key, view_key))
    checkpoint()
    tile = np.ascontiguousarray(photo.rgb[top:bottom, left:right], dtype=np.float32)
    source_key = (id(photo.rgb), photo.digest, photo.anchor, cfg.raw_exposure, cfg.auto_exposure,
                  cfg.raw_profile_version, photo.rgb.shape, left, top, right, bottom)
    return metal.checked_render(
        tile, cfg, exact_tables, checkpoint,
        source_key=source_key,
        crop=(x - left, y - top, width, height),
        region=(left, top, w, h),
        exact_finish=True,
        rgba16=rgba16,
    )
