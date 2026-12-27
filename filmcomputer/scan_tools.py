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
