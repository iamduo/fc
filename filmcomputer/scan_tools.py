"""Non-fingerprinted Scan analysis helpers: clipping stats, overlays, tone curve,
neutral sampling, suggested balance, scopes, and lighting-group roll analysis.

Kept separate from filmcomputer/scan.py so scan.implementation() hashes remain
stable across Milestones 2-9.
"""
import numpy as np

from . import scan as scan_mod


def clipping_stats(pregamut_rgb: np.ndarray, finish: scan_mod.ScanFinish | None = None,
                   *, final_rgb: np.ndarray | None = None) -> dict:
    """Compute separate input-range clipping and final output-channel clipping percentages."""
    pre = np.asarray(pregamut_rgb, dtype=np.float32)
    f = finish or scan_mod.IDENTITY
    # Input after scan gain & global balance, before tone curve clipping
    rgb_in = pre
    if f.exposure != 0.0:
        rgb_in = rgb_in * np.float32(2.0 ** f.exposure)
    y_in = rgb_in[..., 0] * np.float32(scan_mod.WR) + rgb_in[..., 1] * np.float32(scan_mod.WG) + rgb_in[..., 2] * np.float32(scan_mod.WB)
    b_in = np.float32(f.black_clip * 0.01)
    w_in = np.float32(f.white_clip * 0.01)
    n = max(1, int(y_in.size))

    in_low_mask = (y_in < b_in) if f.black_clip > 0.0 else (y_in <= 0.0)
    in_high_mask = y_in > w_in

    if final_rgb is None:
        out = scan_mod.apply_scan_reference(pre, f, apply_gamut=True) if not f.is_identity else scan_mod._gamut(pre.astype(np.float64)).astype(np.float32)
    else:
        out = np.asarray(final_rgb, dtype=np.float32)

    eps_lo = np.float32(0.002)
    eps_hi = np.float32(0.998)
    r_lo = float(np.count_nonzero(out[..., 0] <= eps_lo)) * 100.0 / n
    g_lo = float(np.count_nonzero(out[..., 1] <= eps_lo)) * 100.0 / n
    b_lo = float(np.count_nonzero(out[..., 2] <= eps_lo)) * 100.0 / n
    r_hi = float(np.count_nonzero(out[..., 0] >= eps_hi)) * 100.0 / n
    g_hi = float(np.count_nonzero(out[..., 1] >= eps_hi)) * 100.0 / n
    b_hi = float(np.count_nonzero(out[..., 2] >= eps_hi)) * 100.0 / n

    any_out_lo = (out[..., 0] <= eps_lo) | (out[..., 1] <= eps_lo) | (out[..., 2] <= eps_lo)
    any_out_hi = (out[..., 0] >= eps_hi) | (out[..., 1] >= eps_hi) | (out[..., 2] >= eps_hi)

    return {
        'input_low_pct': round(float(np.count_nonzero(in_low_mask)) * 100.0 / n, 2),
        'input_high_pct': round(float(np.count_nonzero(in_high_mask)) * 100.0 / n, 2),
        'output_low_pct': round(float(np.count_nonzero(any_out_lo)) * 100.0 / n, 2),
        'output_high_pct': round(float(np.count_nonzero(any_out_hi)) * 100.0 / n, 2),
        'r_low_pct': round(r_lo, 2),
        'g_low_pct': round(g_lo, 2),
        'b_low_pct': round(b_lo, 2),
        'r_high_pct': round(r_hi, 2),
        'g_high_pct': round(g_hi, 2),
        'b_high_pct': round(b_hi, 2),
    }


def paint_clipping_overlay(final_rgb: np.ndarray, pregamut_rgb: np.ndarray | None = None,
                           finish: scan_mod.ScanFinish | None = None) -> np.ndarray:
    """Paint high-contrast shadow (blue) and highlight (coral-red) clipping indicators onto preview RGB."""
    out = np.array(final_rgb, dtype=np.float32, copy=True)
    eps_lo = np.float32(0.002)
    eps_hi = np.float32(0.998)
    lo_mask = (out[..., 0] <= eps_lo) | (out[..., 1] <= eps_lo) | (out[..., 2] <= eps_lo)
    hi_mask = (out[..., 0] >= eps_hi) | (out[..., 1] >= eps_hi) | (out[..., 2] >= eps_hi)

    if pregamut_rgb is not None and finish is not None and (finish.black_clip > 0.0 or finish.white_clip != 100.0):
        pre = np.asarray(pregamut_rgb, dtype=np.float32)
        if finish.exposure != 0.0:
            pre = pre * np.float32(2.0 ** finish.exposure)
        y_in = pre[..., 0] * np.float32(scan_mod.WR) + pre[..., 1] * np.float32(scan_mod.WG) + pre[..., 2] * np.float32(scan_mod.WB)
        if finish.black_clip > 0.0:
            in_lo = y_in < np.float32(finish.black_clip * 0.01)
            out[in_lo] = np.array([0.05, 0.45, 0.95], dtype=np.float32)
        if finish.white_clip < 100.0:
            in_hi = y_in > np.float32(finish.white_clip * 0.01)
            out[in_hi] = np.array([1.0, 0.55, 0.08], dtype=np.float32)

    out[lo_mask] = np.array([0.08, 0.28, 1.0], dtype=np.float32)
    out[hi_mask] = np.array([1.0, 0.16, 0.12], dtype=np.float32)
    return out


def tone_curve_samples(finish: scan_mod.ScanFinish, count: int = 129) -> dict:
    """Evaluate active scan tone curve on [0, 1] for live curve display and checks."""
    xs = np.linspace(0.0, 1.0, count, dtype=np.float64)
    ys = scan_mod.eval_tone_curve_array(xs, finish)
    pivot_y = float(scan_mod.eval_tone_curve_array(np.array([0.18]), finish)[0])
    return {
        'x': [round(float(v), 5) for v in xs],
        'y': [round(float(v), 5) for v in ys],
        'pivot': [0.18, round(pivot_y, 5)],
        'black_clip': finish.black_clip * 0.01,
        'white_clip': finish.white_clip * 0.01,
        'blacks': finish.blacks * 0.01,
        'whites': finish.whites * 0.01,
    }


def linked_color_readouts(warmth: float, tint: float) -> dict:
    """Linked Red-Cyan, Green-Magenta, and Blue-Yellow readouts from Warmth/Tint."""
    w = float(warmth)
    t = float(tint)
    return {
        'red_cyan': round(0.5 * w + 0.35 * t, 3),
        'green_magenta': round(0.65 * t, 3),
        'blue_yellow': round(-0.5 * w + 0.35 * t, 3),
    }


def sample_neutral(pregamut_rgb: np.ndarray, x: float, y: float, radius: float = 0.025) -> dict:
    """Sample a small area of developed output BEFORE scan correction and solve exact neutrality.

    Rejects tiny, overly dark, or clipped areas with an explicit photographer-facing reason.
    """
    arr = np.asarray(pregamut_rgb, dtype=np.float64)
    h, w = arr.shape[:2]
    nx = float(np.clip(x, 0.0, 1.0))
    ny = float(np.clip(y, 0.0, 1.0))
    rad = float(np.clip(radius, 0.005, 0.15))
    rx = max(2, int(round(rad * w)))
    ry = max(2, int(round(rad * h)))
    cx = int(np.clip(round(nx * (w - 1)), 0, w - 1))
    cy = int(np.clip(round(ny * (h - 1)), 0, h - 1))
    x0, x1 = max(0, cx - rx), min(w, cx + rx + 1)
    y0, y1 = max(0, cy - ry), min(h, cy + ry + 1)
    patch = arr[y0:y1, x0:x1]
    count = int(patch.shape[0] * patch.shape[1])
    box = [round(x0 / max(1, w), 4), round(y0 / max(1, h), 4),
           round((x1 - x0) / max(1, w), 4), round((y1 - y0) / max(1, h), 4)]

    if count < 16:
        return dict(ok=False, reason='Sampled area is too small. Pick a larger neutral surface.', box=box, count=count)
    mean_rgb = np.mean(patch, axis=(0, 1))
    if not np.all(np.isfinite(mean_rgb)):
        return dict(ok=False, reason='Sampled area contains non-finite pixels.', box=box, count=count)
    luma_val = float(mean_rgb @ scan_mod.LUMA)
    if luma_val < 0.015 or float(np.min(mean_rgb)) < 0.005:
        return dict(ok=False, reason='Sampled area is too dark for reliable neutral balance.', box=box, count=count)
    clipped_frac = float(np.mean(np.max(patch, axis=-1) >= 0.96))
    if float(np.max(mean_rgb)) >= 0.96 or clipped_frac > 0.25:
        return dict(ok=False, reason='Sampled area is clipped near white. Pick a midtone neutral surface.', box=box, count=count)

    r, g, b = float(mean_rgb[0]), float(mean_rgb[1]), float(mean_rgb[2])
    # Exact closed-form inverse of scan_mod._apply_balance:
    # kR/kB = 2^warmth = B/R => warmth = log2(B/R)
    # kR/kG = 2^(0.5*warmth + tint) = G/R => tint = log2(G/sqrt(R*B))
    req_w = float(np.log2(b / r))
    req_t = float(np.log2(g / np.sqrt(r * b)))
    lo_w, hi_w, _ = scan_mod.BOUNDS['warmth']
    lo_t, hi_t, _ = scan_mod.BOUNDS['tint']
    full_w = round(float(np.clip(req_w, lo_w, hi_w)), 2)
    full_t = round(float(np.clip(req_t, lo_t, hi_t)), 2)
    half_w = round(float(np.clip(0.5 * req_w, lo_w, hi_w)), 2)
    half_t = round(float(np.clip(0.5 * req_t, lo_t, hi_t)), 2)
    limited = (abs(req_w - full_w) > 0.015) or (abs(req_t - full_t) > 0.015)
    reason = ('Cast exceeds safe scan correction limits; showing clamped correction.' if limited else '')
    return {
        'ok': True,
        'reason': reason,
        'limited': limited,
        'box': box,
        'count': count,
        'sampled_rgb': [round(r, 5), round(g, 5), round(b, 5)],
        'requested': {'warmth': round(req_w, 3), 'tint': round(req_t, 3)},
        'full': {'warmth': full_w, 'tint': full_t},
        'half': {'warmth': half_w, 'tint': half_t},
    }


def suggest_balance(pregamut_rgb: np.ndarray) -> dict:
    """Estimate conservative Original, Neutral, Warmer, and Cooler proofs on explicit request.

    Withholds Neutral suggestion when neutral evidence is weak, mixed across regions,
    or dominated by strong colored/sunset/neon lighting.
    """
    arr = np.asarray(pregamut_rgb, dtype=np.float64)
    h, w = arr.shape[:2]
    # Downsample smoothly for deterministic 4x4 grid consensus analysis
    step_y = max(1, h // 128)
    step_x = max(1, w // 128)
    sub = arr[::step_y, ::step_x]
    sh, sw = sub.shape[:2]
    y = sub @ scan_mod.LUMA
    r = np.maximum(sub[..., 0], 1e-6)
    g = np.maximum(sub[..., 1], 1e-6)
    b = np.maximum(sub[..., 2], 1e-6)
    maxc = np.max(sub, axis=-1)
    minc = np.min(sub, axis=-1)

    # Log-chroma in exact scan warmth/tint coordinates (cast of pixel relative to neutral)
    cw = np.log2(r / b)            # positive = warm pixel
    ct = np.log2(np.sqrt(r * b) / g)  # positive = magenta pixel
    chroma_mag = np.hypot(cw, ct)

    viable = (y > 0.03) & (y < 0.85) & (minc > 0.01) & (maxc < 0.94)
    low_chroma = viable & (chroma_mag < 0.45)
    viable_count = int(np.count_nonzero(viable))
    low_frac = float(np.count_nonzero(low_chroma)) / max(1, viable_count)

    # Regional 4x4 agreement check for mixed illumination
    reg_w, reg_t = [], []
    for gy in range(4):
        y0, y1 = (gy * sh) // 4, ((gy + 1) * sh) // 4
        for gx in range(4):
            x0, x1 = (gx * sw) // 4, ((gx + 1) * sw) // 4
            m = low_chroma[y0:y1, x0:x1]
            if int(np.count_nonzero(m)) >= 6:
                reg_w.append(float(np.median(cw[y0:y1, x0:x1][m])))
                reg_t.append(float(np.median(ct[y0:y1, x0:x1][m])))

    # Also check shadow vs highlight cast disagreement
    sh_mask = low_chroma & (y < 0.20)
    hi_mask = low_chroma & (y > 0.45)
    tonal_split = 0.0
    if int(np.count_nonzero(sh_mask)) >= 12 and int(np.count_nonzero(hi_mask)) >= 12:
        tonal_split = float(np.hypot(
            np.median(cw[sh_mask]) - np.median(cw[hi_mask]),
            np.median(ct[sh_mask]) - np.median(ct[hi_mask]),
        ))

    withheld = False
    reason = ''
    neutral_w, neutral_t = 0.0, 0.0
    confidence = 0.0

    if viable_count < 32 or low_frac < 0.08 or len(reg_w) < 2:
        withheld = True
        reason = 'Insufficient neutral midtones (dominant colored light or sunset). Keeping original.'
    else:
        spread = float(np.hypot(np.std(reg_w), np.std(reg_t)))
        med_w = float(np.median(reg_w))
        med_t = float(np.median(reg_t))
        cast_norm = float(np.hypot(med_w, med_t))
        if spread > 0.14 or tonal_split > 0.22:
            withheld = True
            reason = 'Conflicting mixed illumination across regions. Use manual balance or Color by tone.'
        elif cast_norm > 0.55:
            withheld = True
            reason = 'Strong deliberate color light (sunset/neon). Keeping original selectable.'
        else:
            # Conservative 80% neutralization clamped to scan bounds
            lo_w, hi_w, _ = scan_mod.BOUNDS['warmth']
            lo_t, hi_t, _ = scan_mod.BOUNDS['tint']
            neutral_w = round(float(np.clip(-0.80 * med_w, lo_w, hi_w)), 2)
            neutral_t = round(float(np.clip(-0.80 * med_t, lo_t, hi_t)), 2)
            confidence = round(float(np.clip(1.0 - spread / 0.16, 0.0, 1.0)), 2)

    lo_w, hi_w, _ = scan_mod.BOUNDS['warmth']
    base_w = 0.0 if withheld else neutral_w
    base_t = 0.0 if withheld else neutral_t
    warmer_w = round(float(np.clip(base_w + 0.08, lo_w, hi_w)), 2)
    cooler_w = round(float(np.clip(base_w - 0.08, lo_w, hi_w)), 2)

    return {
        'withheld': withheld,
        'reason': reason,
        'confidence': confidence,
        'candidates': [
            {'id': 'original', 'title': 'Original', 'warmth': 0.0, 'tint': 0.0, 'available': True},
            {'id': 'neutral', 'title': 'Neutral', 'warmth': neutral_w, 'tint': neutral_t, 'available': not withheld},
            {'id': 'warmer', 'title': 'Warmer', 'warmth': warmer_w, 'tint': base_t, 'available': True},
            {'id': 'cooler', 'title': 'Cooler', 'warmth': cooler_w, 'tint': base_t, 'available': True},
        ],
    }


def paint_tonal_mask(final_rgb: np.ndarray, finish: scan_mod.ScanFinish, zone: str = 'all') -> np.ndarray:
    """Visualize continuous tonal color masks (shadows=blue, midtones=green, highlights=amber) over grayscale."""
    rgb = np.asarray(final_rgb, dtype=np.float64)
    y = np.clip(rgb @ scan_mod.LUMA, 0.0, 1.0)
    w_sh, w_mid, w_hi = scan_mod.tonal_weights_array(y, finish)
    gray = np.clip(y * 0.45 + 0.08, 0.0, 1.0)[..., None]
    blue = np.array([0.12, 0.42, 0.96])
    green = np.array([0.18, 0.78, 0.44])
    amber = np.array([0.98, 0.62, 0.14])
    if zone == 'shadows':
        out = gray * (1.0 - 0.85 * w_sh[..., None]) + blue * (0.85 * w_sh[..., None])
    elif zone == 'midtones':
        out = gray * (1.0 - 0.85 * w_mid[..., None]) + green * (0.85 * w_mid[..., None])
    elif zone == 'highlights':
        out = gray * (1.0 - 0.85 * w_hi[..., None]) + amber * (0.85 * w_hi[..., None])
    else:
        tint_rgb = w_sh[..., None] * blue + w_mid[..., None] * green + w_hi[..., None] * amber
        out = 0.25 * gray + 0.75 * tint_rgb
    return np.clip(out, 0.0, 1.0).astype(np.float32)


def dye_study_deltas(dye_saturation: float = 0.0, purity: float = 0.0, overlap: float = 0.0,
                     *, axes: dict | None = None) -> dict:
    """Map experimental Dye saturation, Purity, and Overlap (-100..+100) onto clamped Stock Lab deltas.

    Preserves exact zero restoration (all zeros -> empty dict) and stays strictly
    within existing Stock Lab parameter bounds so VirtualStock hashes and iPad bridges
    require no breaking schema change.
    """
    s = max(-100.0, min(100.0, float(dye_saturation))) / 100.0
    p = max(-100.0, min(100.0, float(purity))) / 100.0
    o = max(-100.0, min(100.0, float(overlap))) / 100.0
    if s == 0.0 and p == 0.0 and o == 0.0:
        return {}

    raw = {
        'interaction': 0.22 * s,
        'r.strength': 6.0 * s,
        'g.strength': 6.0 * s,
        'b.strength': 6.0 * s,
        'r.spread': -18.0 * s - 28.0 * p,
        'g.spread': -18.0 * s - 28.0 * p + 18.0 * o,
        'b.spread': -18.0 * s - 28.0 * p + 18.0 * o,
        'r.width': -18.0 * p,
        'g.width': -18.0 * p,
        'b.width': -18.0 * p,
        'r.peak': 8.0 * p,
        'b.peak': -8.0 * p,
        'g.dye': 12.0 * o,
        'b.dye': 14.0 * o,
    }
    # Clamp to exact Stock Lab axis limits & steps when axes are supplied
    default_limits = {
        'peak': (-40.0, 40.0, 1.0),
        'width': (-40.0, 60.0, 1.0),
        'dye': (-40.0, 40.0, 1.0),
        'spread': (-40.0, 55.0, 1.0),
        'strength': (-45.0, 45.0, 1.0),
        'interaction': (-0.35, 0.45, 0.01),
    }
    resolved = {}
    for k, val in raw.items():
        if axes is not None and k in axes:
            ax = axes[k]
            lo, hi, step = float(ax['lo']), float(ax['hi']), float(ax['step'])
        else:
            suffix = k.split('.')[-1]
            lo, hi, step = default_limits[suffix]
        snapped = round(round(val / step) * step, 4)
        clamped = max(lo, min(hi, snapped))
        if abs(clamped) > 1e-9:
            resolved[k] = float(clamped)
    return resolved


def compute_scopes(final_rgb: np.ndarray, pregamut_rgb: np.ndarray | None = None,
                   finish: scan_mod.ScanFinish | None = None, *,
                   cropped: bool = False, settled: bool = False,
                   bins: int = 64, wf_cols: int = 64, wf_rows: int = 32,
                   vec_size: int = 40) -> dict:
    """Compute labeled RGB histogram, tone response, waveform/parade, and vectorscope.

    Read-only observation of the active proof; never alters image pixels or recipes.
    """
    f = finish or scan_mod.IDENTITY
    rgb = np.clip(np.asarray(final_rgb, dtype=np.float32), 0.0, 1.0)
    # Encode display sRGB [0, 1] for perceptual histogram, waveform & vectorscope axes
    srgb = np.where(rgb <= 0.0031308, 12.92 * rgb, 1.055 * np.power(np.maximum(rgb, 0.0031308), 1.0 / 2.4) - 0.055)
    srgb = np.clip(srgb, 0.0, 1.0)
    y_disp = (0.2126 * srgb[..., 0] + 0.7152 * srgb[..., 1] + 0.0722 * srgb[..., 2]).astype(np.float32)

    def _hist(channel):
        counts, _ = np.histogram(channel, bins=bins, range=(0.0, 1.0))
        peak = max(1, int(counts.max()))
        return [round(float(c) / peak, 4) for c in counts]

    # Input luminance distribution for Tone Response overlay
    if pregamut_rgb is not None:
        pre = np.asarray(pregamut_rgb, dtype=np.float32)
        if f.exposure != 0.0:
            pre = pre * np.float32(2.0 ** f.exposure)
        y_in_lin = np.clip(pre[..., 0] * np.float32(scan_mod.WR)
                           + pre[..., 1] * np.float32(scan_mod.WG)
                           + pre[..., 2] * np.float32(scan_mod.WB), 0.0, 1.0)
    else:
        y_in_lin = np.clip(rgb[..., 0] * np.float32(scan_mod.WR)
                           + rgb[..., 1] * np.float32(scan_mod.WG)
                           + rgb[..., 2] * np.float32(scan_mod.WB), 0.0, 1.0)
    input_hist = _hist(y_in_lin)

    # Waveform & RGB Parade (columns = horizontal spatial position, rows = bottom-to-top intensity)
    h, w = srgb.shape[:2]
    step_y = max(1, h // 128)
    step_x = max(1, w // 256)
    sub = srgb[::step_y, ::step_x]
    sub_y = y_disp[::step_y, ::step_x]
    sh, sw = sub.shape[:2]
    col_idx = np.clip((np.arange(sw) * wf_cols) // max(1, sw), 0, wf_cols - 1)
    col_grid = np.broadcast_to(col_idx[None, :], (sh, sw)).ravel()

    def _wave(plane):
        row_idx = np.clip((plane.ravel() * (wf_rows - 1)).astype(np.int32), 0, wf_rows - 1)
        grid = np.zeros((wf_rows, wf_cols), dtype=np.float32)
        np.add.at(grid, (row_idx, col_grid), 1.0)
        peak = max(1.0, float(np.percentile(grid[grid > 0], 98)) if np.any(grid > 0) else 1.0)
        grid = np.clip(grid / peak, 0.0, 1.0)
        return [round(float(v), 3) for v in grid.ravel()]

    # Vectorscope (Cb, Cr in [-0.5, 0.5] mapped to vec_size x vec_size; neutral -> exact center!)
    cb = (sub[..., 2] - sub_y) * 0.5389   # BT.709 Cb in [-0.5, 0.5]
    cr = (sub[..., 0] - sub_y) * 0.6350   # BT.709 Cr in [-0.5, 0.5]
    vx = np.clip(((cb.ravel() + 0.5) * (vec_size - 1) + 0.5).astype(np.int32), 0, vec_size - 1)
    vy = np.clip(((cr.ravel() + 0.5) * (vec_size - 1) + 0.5).astype(np.int32), 0, vec_size - 1)
    vgrid = np.zeros((vec_size, vec_size), dtype=np.float32)
    np.add.at(vgrid, (vy, vx), 1.0)
    vpeak = max(1.0, float(np.max(vgrid)))
    vgrid = np.sqrt(vgrid / vpeak)

    # Color by brightness (mean Cb, Cr in shadows / midtones / highlights)
    by_zone = {}
    for zname, lo, hi in (('shadows', 0.0, 0.30), ('midtones', 0.30, 0.70), ('highlights', 0.70, 1.01)):
        mask = (sub_y >= lo) & (sub_y < hi)
        if np.any(mask):
            by_zone[zname] = {
                'cb': round(float(np.mean(cb[mask])), 4),
                'cr': round(float(np.mean(cr[mask])), 4),
                'chroma': round(float(np.hypot(np.mean(cb[mask]), np.mean(cr[mask]))), 4),
            }
        else:
            by_zone[zname] = {'cb': 0.0, 'cr': 0.0, 'chroma': 0.0}

    return {
        'input_label': 'Output · sRGB',
        'scope_label': 'Crop' if cropped else 'Frame',
        'status_label': 'Settled' if settled else 'Draft',
        'bins': bins,
        'hist_r': _hist(srgb[..., 0]),
        'hist_g': _hist(srgb[..., 1]),
        'hist_b': _hist(srgb[..., 2]),
        'hist_luma': _hist(y_disp),
        'hist_input': input_hist,
        'clipping': clipping_stats(pregamut_rgb if pregamut_rgb is not None else rgb, f, final_rgb=rgb),
        'tone_curve': tone_curve_samples(f, count=65),
        'wf_cols': wf_cols,
        'wf_rows': wf_rows,
        'wf_luma': _wave(sub_y),
        'wf_r': _wave(sub[..., 0]),
        'wf_g': _wave(sub[..., 1]),
        'wf_b': _wave(sub[..., 2]),
        'vec_size': vec_size,
        'vec_grid': [round(float(v), 3) for v in vgrid.ravel()],
        'color_by_brightness': by_zone,
    }
