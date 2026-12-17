"""Reproducible Phase 1 synthetic benchmark for spectral layered-transport halation."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import time
import tracemalloc

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from filmcomputer import darkroom, optics, photo, spectra as sp, stocks
from filmcomputer.types import Controls
from research import spectral_halation as sh


def _font(size: int):
    for p in ('/System/Library/Fonts/SFNSMono.ttf', '/System/Library/Fonts/Menlo.ttc',
              '/System/Library/Fonts/Helvetica.ttc'):
        if Path(p).is_file():
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


def _illuminant_rgb(kelvin: float) -> np.ndarray:
    """Rec. 2020 linear RGB of a Planckian blackbody under the D55-adapted observer."""
    d55 = sp._cie()[1]
    obs = sp.observer(d55, sp.RGB_TO_XYZ)
    spec = sh.stocks._planck(kelvin)
    rgb = (spec / d55) @ obs
    y = float(rgb @ sp.RGB_TO_XYZ[1])
    return np.clip(rgb / max(y, 1e-12), 0.0, None) * 0.18


def check_parity_and_flat_field() -> dict:
    rng = np.random.default_rng(7)
    patch = np.clip(rng.uniform(0.05, 0.45, (64, 64, 3)), 0.01, 1.0).astype(np.float32)
    ph = photo.Photo(Path('synthetic.raw'), '0' * 64, patch, {'latitude': 'raw'}, 0.0)

    # 1. Parity with stocks.accelerated for halation=0 and current halation=0.7.
    parity = {}
    for hal, mode in ((0.0, 'zero'), (0.0, 'spectral_tir'), (0.7, 'current')):
        s = darkroom.Settings(
            material='negative', negative_stock='cinestill800t', assist=False,
            finish=darkroom.Finish(grain=0.0, halation=hal, diffusion=1.0, gate_mm=36.0, seed=137),
        )
        r = darkroom.Darkroom(ph).resolve(s)
        ref = r.full_frame(ph, accelerated=True)
        got = sh.render(patch, mode=mode, halation=hal, diffusion=1.0, grain=0.0, gate_mm=36.0)
        parity[f'{mode}_h{hal}'] = float(np.max(np.abs(ref - got)))

    # 2. Flat-field invariance on uniform 3200 K and D55 patches.
    flat = {}
    for label, rgb in (('3200K', _illuminant_rgb(3200.0)), ('D55', np.array([0.18, 0.18, 0.18]))):
        img = np.broadcast_to(rgb.astype(np.float32), (64, 64, 3)).copy()
        base = sh.render(img, mode='zero', halation=0.0, diffusion=0.0, grain=0.0, return_exposure=True)
        base_c = base[32, 32]
        flat[label] = {}
        for mode in ('current', 'tir_rgb', 'spectral_gauss', 'spectral_tir'):
            for hal in (0.7, 1.0, 2.0):
                got = sh.render(img, mode=mode, halation=hal, diffusion=0.0, grain=0.0, return_exposure=True)
                rel = np.max(np.abs(got[32, 32] - base_c) / np.maximum(base_c, 1e-8))
                std = float(np.max(np.std(got[8:-8, 8:-8], axis=(0, 1)) / np.maximum(base_c, 1e-8)))
                flat[label][f'{mode}_h{hal}'] = {'max_rel_shift': float(rel), 'spatial_rel_std': std}

    # 3. Direct spectral 3200 K exactness (no RGB metamerism).
    r_tir, r_plate = sh.reference_return_ratios()
    r_tot = r_tir + r_plate
    film = stocks.process('cinestill800t').film
    ref32 = stocks.reference_white('cinestill800t')[:, None]
    w_tir, w_plate = sh.spectral_return_weights()
    denom = (ref32 * film.sensitivity).sum(0)
    direct = (ref32 * film.sensitivity).sum(0) / denom
    ret = (ref32 * (w_tir + w_plate) * film.sensitivity).sum(0) / denom
    exact_3200k = (direct + ret) / (1.0 + r_tot)

    # 4. Physical remjet-on (h=0) vs remjet-off (h=1) speed shift (preserve_uniform=False).
    img32 = np.broadcast_to(_illuminant_rgb(3200.0).astype(np.float32), (32, 32, 3)).copy()
    e_off = sh.render(img32, mode='spectral_tir', halation=1.0, diffusion=0.0, grain=0.0,
                      preserve_uniform=False, return_exposure=True)[16, 16]
    e_on = sh.render(img32, mode='spectral_tir', halation=0.0, diffusion=0.0, grain=0.0,
                     preserve_uniform=False, return_exposure=True)[16, 16]
    speed_stops = np.log2(e_off / np.maximum(e_on, 1e-12))

    return {
        'parity_max_abs': parity,
        'flat_field': flat,
        'exact_3200k_exposure': [float(v) for v in exact_3200k],
        'exact_3200k_max_err': float(np.max(np.abs(exact_3200k - 1.0))),
        'remjet_off_vs_on_stops_rgb': [float(v) for v in speed_stops],
        'r_tir_ref': [float(v) for v in r_tir],
        'r_plate_ref': [float(v) for v in r_plate],
        'f_tot_ref': [float(v) for v in r_tot / (1.0 + r_tot)],
    }


def check_linear_scaling() -> dict:
    sz = 257
    cy = cx = sz // 2
    img1 = np.zeros((sz, sz, 3), dtype=np.float32)
    img1[cy, cx] = np.array([1.0, 1.0, 1.0], dtype=np.float32)
    base = sh.render(img1, mode='spectral_tir', halation=1.0, diffusion=0.0, grain=0.0,
                     gate_mm=3.6, return_exposure=True)
    # Sample at r = 18 px (~252 um at pitch=14 um) — right on the TIR ring.
    ring_base = base[cy, cx + 18].astype(float)
    out = {}
    for scale in (2.0, 10.0, 50.0):
        got = sh.render(img1 * scale, mode='spectral_tir', halation=1.0, diffusion=0.0, grain=0.0,
                        gate_mm=3.6, return_exposure=True)
        ring = got[cy, cx + 18].astype(float)
        ratio = ring / np.maximum(ring_base, 1e-15)
        rel_err = np.max(np.abs(ratio - scale) / scale)
        out[f'{int(scale)}x'] = {'ratio_r': float(ratio[0]), 'ratio_g': float(ratio[1]), 'max_rel_err': float(rel_err)}
    return out


def check_chromaticity_and_filters() -> dict:
    # Unclipped point sources of distinct Rec. 2020 chromaticities (unit Y = 10.0).
    swatches = {
        'white_d55': np.array([1.0, 1.0, 1.0]),
        'tungsten_2800K': _illuminant_rgb(2800.0) / 0.18,
        'deep_red': np.array([1.0, 0.01, 0.01]),
        'orange_red': np.array([1.0, 0.18, 0.01]),
        'amber': np.array([1.0, 0.55, 0.02]),
        'green': np.array([0.02, 1.0, 0.02]),
        'cyan': np.array([0.02, 0.85, 1.0]),
        'blue': np.array([0.02, 0.05, 1.0]),
    }
    sz = 193
    c = sz // 2
    # pitch = 18.65 um -> r = 14 px is ~261 um (TIR peak)
    gate = 8.0  # pitch = 8000 / 193 = 41.45 um -> r = 6 px is ~249 um
    r_px = 6
    results = {}
    for name, rgb in swatches.items():
        rgb_norm = (rgb / max(float(rgb @ sp.RGB_TO_XYZ[1]), 1e-6) * 2.0).astype(np.float32)
        img = np.zeros((sz, sz, 3), dtype=np.float32)
        img[c, c] = rgb_norm
        row = {}
        for mode in ('current', 'tir_rgb', 'spectral_tir'):
            e = sh.render(img, mode=mode, halation=1.0, diffusion=0.0, grain=0.0,
                          gate_mm=gate, return_exposure=True)
            halo = e[c, c + r_px]
            center = e[c, c]
            row[mode] = {
                'halo_rgb': [float(v) for v in halo],
                'halo_to_center_r': float(halo[0] / max(center[0], 1e-12)),
                'halo_to_center_g': float(halo[1] / max(center[1], 1e-12)),
                'r_over_g_halo': float(halo[0] / max(halo[1], 1e-12)),
            }
        # Effective total return ratio H_tot / E_dir via spectral LUTs directly
        tbl_d, tbl_t, tbl_p = sh.exposure_tables()
        pt = rgb_norm[None, :]
        ed = sp.expose(pt, tbl_d[..., :3])[0]
        eh = sp.expose(pt, tbl_t[..., :3])[0] + sp.expose(pt, tbl_p[..., :3])[0]
        row['lut_return_ratio_rgb'] = [float(eh[k] / max(ed[k], 1e-12)) for k in range(3)]
        results[name] = row

    # Check 85B amber lens filter on white_d55
    tbl_d0, tbl_t0, tbl_p0 = sh.exposure_tables(None)
    tbl_d85, tbl_t85, tbl_p85 = sh.exposure_tables('85B')
    pt = np.array([[0.18, 0.18, 0.18]])
    r0 = (sp.expose(pt, tbl_t0[..., :3]) + sp.expose(pt, tbl_p0[..., :3]))[0] / sp.expose(pt, tbl_d0[..., :3])[0]
    r85 = (sp.expose(pt, tbl_t85[..., :3]) + sp.expose(pt, tbl_p85[..., :3]))[0] / sp.expose(pt, tbl_d85[..., :3])[0]
    results['filter_85B_return_ratio_shift'] = {
        'none': [float(v) for v in r0],
        '85B': [float(v) for v in r85],
    }

    # Check pure single-wavelength metamer/spectral separation: 610 nm vs 655 nm vs 680 nm
    wl = sp.WAVELENGTH
    wt = sum(sh.spectral_return_weights())
    results['monochromatic_return_R'] = {
        f'{l}nm': float(wt[int(np.where(wl == l)[0][0]), 0])
        for l in (590, 610, 635, 655, 675, 700)
    }
    return results


def check_gate_scaling_and_separable_fit() -> dict:
    # Check TIR peak radius stays at ~270 um across different resolutions / gate_mm.
    peaks = {}
    for gate, sz in ((16.0, 401), (36.0, 901), (60.0, 1501)):
        pitch = gate * 1000.0 / sz  # ~40 um/px
        k_tir, _, rad = sh.radial_kernels(pitch)
        prof = k_tir[rad, rad:]
        pk = int(np.argmax(prof))
        peaks[f'gate{int(gate)}_sz{sz}'] = {
            'pitch_um': round(pitch, 2),
            'peak_um': round(pk * pitch, 1),
            'peak_over_center': round(float(prof[pk] / max(prof[0], 1e-18)), 3),
        }

    # Signed-Gaussian separable approximation of k_tir for Metal/C++.
    fits = {}
    for n in (3, 4, 5):
        w, s, err = sh.fit_signed_gaussians(n_terms=n)
        fits[f'{n}_gaussians'] = {
            'weights': [round(float(v), 4) for v in w],
            'sigmas_um': [round(float(v), 1) for v in s],
            'rel_l2_err': round(err, 5),
        }
    return {'gate_peaks': peaks, 'signed_gaussian_fits': fits}


def check_performance() -> dict:
    rng = np.random.default_rng(42)
    img = rng.uniform(0.02, 0.4, (800, 1200, 3)).astype(np.float32)
    perf = {}
    for mode in sh.MODES:
        # Warm up caches.
        sh.render(img, mode=mode, halation=0.7, diffusion=1.0, grain=0.7, gate_mm=36.0)
        tracemalloc.start()
        t0 = time.perf_counter()
        for _ in range(3):
            sh.render(img, mode=mode, halation=0.7, diffusion=1.0, grain=0.7, gate_mm=36.0)
        dt = (time.perf_counter() - t0) / 3.0
        _, peak = tracemalloc.get_traced_memory()
        tracemalloc.stop()
        perf[mode] = {'ms': round(dt * 1000.0, 1), 'peak_mb': round(peak / (1024 * 1024), 1)}
    return perf


def plot_figures(out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    wl = sp.WAVELENGTH
    st = sh.DEFAULT_STACK
    w_tir, w_plate = sh.spectral_return_weights(st)
    wt = w_tir + w_plate
    opt = stocks.optic('cinestill800t')
    r_tir_ref, r_plate_ref = sh.reference_return_ratios(st)

    # 1. Combined 2-panel diagnostic figure: radial PSF & spectral return weights.
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(12.0, 4.6), dpi=160)
    fig.patch.set_facecolor('#111214')
    for ax in (ax1, ax2):
        ax.set_facecolor('#181a1f')
        ax.tick_params(colors='#d4d7de')
        ax.xaxis.label.set_color('#e6e8ec')
        ax.yaxis.label.set_color('#e6e8ec')
        ax.title.set_color('#f5f5f7')
        for spn in ax.spines.values():
            spn.set_color('#343740')
        ax.grid(True, color='#282b33', linewidth=0.7)

    pitch = 5.0
    k_tir, k_plate, rad = sh.radial_kernels(pitch, st)
    r_um = np.arange(0, rad + 1) * pitch
    # Normalize as 2-D density per mm^2
    scale = 1e6 / (pitch * pitch)
    p_tir = k_tir[rad, rad:] * scale
    p_plate = k_plate[rad, rad:] * scale
    f_r = r_tir_ref[0] / (r_tir_ref[0] + r_plate_ref[0])
    p_comb = f_r * p_tir + (1 - f_r) * p_plate

    s1, s2 = opt.return_um, opt.return_um * 2.6
    p_v1 = (0.76 * np.exp(-0.5 * (r_um / s1) ** 2) / (2 * np.pi * s1 * s1)
            + 0.24 * np.exp(-0.5 * (r_um / s2) ** 2) / (2 * np.pi * s2 * s2)) * 1e6

    mask = r_um <= 700
    ax1.plot(r_um[mask], p_v1[mask], color='#9aa1b0', lw=2.0, ls='--', label='Current v1 (2-Gaussian, σ=105/273 µm)')
    ax1.plot(r_um[mask], p_comb[mask], color='#ff5c4d', lw=2.4, label='Candidate Red (TIR + plate)')
    ax1.plot(r_um[mask], p_tir[mask], color='#ff9e64', lw=1.3, alpha=0.8, label='TIR + Fresnel component')
    ax1.plot(r_um[mask], p_plate[mask], color='#7aa2f7', lw=1.3, alpha=0.8, label='Pressure-plate bounce (σ=285 µm)')
    ax1.axvline(st.critical_radius_um, color='#e0af68', lw=1.0, ls=':', label=f'r_c = {st.critical_radius_um:.0f} µm (θ_c={np.degrees(st.critical_angle_rad):.1f}°)')
    ax1.set_yscale('log')
    ax1.set_ylim(1e-2, 3e1)
    ax1.set_xlabel('Radius from point source (µm)')
    ax1.set_ylabel('Normalized 2-D PSF density (mm⁻²)')
    ax1.set_title('Radial Halation PSF (log density)')
    ax1.legend(facecolor='#181a1f', edgecolor='#343740', labelcolor='#e6e8ec', fontsize=8.0)

    ax2.plot(wl, wt[:, 0], color='#ff5c4d', lw=2.2, label=f'Red return W_R(λ)  [3200K f={r_tir_ref[0]+r_plate_ref[0]:.2f}/(1+r)={((r_tir_ref[0]+r_plate_ref[0])/(1+r_tir_ref[0]+r_plate_ref[0])):.3f}]')
    ax2.plot(wl, wt[:, 1], color='#73daca', lw=2.2, label=f'Green return W_G(λ) [3200K f={((r_tir_ref[1]+r_plate_ref[1])/(1+r_tir_ref[1]+r_plate_ref[1])):.3f}]')
    ax2.plot(wl, wt[:, 2], color='#7aa2f7', lw=2.2, label=f'Blue return W_B(λ)  [3200K f={((r_tir_ref[2]+r_plate_ref[2])/(1+r_tir_ref[2]+r_plate_ref[2])):.4f}]')
    ax2.set_xlim(390, 720)
    ax2.set_xlabel('Wavelength (nm)')
    ax2.set_ylabel('Returned / direct exposure ratio W_k(λ)')
    ax2.set_title('Spectral Layered-Transport Return Factor')
    ax2.legend(facecolor='#181a1f', edgecolor='#343740', labelcolor='#e6e8ec', fontsize=8.0)

    fig.tight_layout()
    fig.savefig(out_dir / '00_psf_and_spectra.png', facecolor=fig.get_facecolor())
    plt.close(fig)

    # 2. Synthetic point-source chromaticity + brightness grid (08_synthetic_points.jpg).
    cols_spec = [
        ('White D55', np.array([1.0, 1.0, 1.0])),
        ('Tungsten 2800K', _illuminant_rgb(2800.0) / 0.18),
        ('Deep Red', np.array([1.0, 0.01, 0.01])),
        ('Orange-Red', np.array([1.0, 0.18, 0.01])),
        ('Green', np.array([0.02, 1.0, 0.02])),
        ('Cyan', np.array([0.02, 0.85, 1.0])),
        ('Blue', np.array([0.02, 0.05, 1.0])),
    ]
    rows_mode = [
        ('Zero return', 'zero', 0.0),
        ('Current v1 (2-Gauss RGB)', 'current', 1.0),
        ('TIR PSF only (RGB)', 'tir_rgb', 1.0),
        ('Spectral + 2-Gauss', 'spectral_gauss', 1.0),
        ('Spectral + TIR (Candidate)', 'spectral_tir', 1.0),
    ]
    sz = 181
    c = sz // 2
    crop_r = 34  # show ±1.5 mm around the spot at pitch=44 um so the TIR ring is clear
    yy, xx = np.ogrid[:sz, :sz]
    dot = (xx - c) ** 2 + (yy - c) ** 2 <= 4  # r = 2 px (~88 um pinpoint spot)
    pad = 10
    left_w = 270
    top_h = 56
    tile = 160
    W = left_w + len(cols_spec) * (tile + pad) + pad
    H = top_h + len(rows_mode) * (tile + pad) + pad
    canvas = Image.new('RGB', (W, H), (17, 18, 20))
    draw = ImageDraw.Draw(canvas)
    f_hdr = _font(15)
    f_row = _font(14)
    draw.text((14, 10), 'Synthetic 50× Pinpoint Sources (±1.5 mm crop · Halation 1.0 · Grain 0 · pitch 44 µm)', fill=(230, 232, 236), font=_font(17))
    for j, (cname, _) in enumerate(cols_spec):
        draw.text((left_w + j * (tile + pad) + 6, 36), cname, fill=(195, 200, 210), font=f_hdr)

    for i, (rname, mode, hal) in enumerate(rows_mode):
        y0 = top_h + i * (tile + pad)
        draw.text((14, y0 + tile // 2 - 8), rname, fill=(235, 237, 240), font=f_row)
        for j, (_, rgb) in enumerate(cols_spec):
            rgb_n = (rgb / max(float(rgb @ sp.RGB_TO_XYZ[1]), 1e-6) * 50.0).astype(np.float32)
            img = np.full((sz, sz, 3), 0.002, dtype=np.float32)
            img[dot] = rgb_n
            lin = sh.render(img, mode=mode, halation=hal, diffusion=1.0, grain=0.0, gate_mm=8.0)
            lin = lin[c - crop_r : c + crop_r + 1, c - crop_r : c + crop_r + 1]
            srgb = np.rint(photo.encode_srgb(np.clip(lin, 0, 1)) * 255).astype(np.uint8)
            im = Image.fromarray(srgb).resize((tile, tile), Image.Resampling.LANCZOS)
            x0 = left_w + j * (tile + pad)
            canvas.paste(im, (x0, y0))
            draw.rectangle([x0, y0, x0 + tile - 1, y0 + tile - 1], outline=(48, 50, 56), width=1)
    canvas.save(out_dir / '08_synthetic_points.jpg', quality=94, subsampling=0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out-dir', type=Path, required=True)
    args = ap.parse_args()
    report = {
        'parity_and_flat': check_parity_and_flat_field(),
        'linear_scaling': check_linear_scaling(),
        'chromaticity': check_chromaticity_and_filters(),
        'geometry_and_fits': check_gate_scaling_and_separable_fit(),
        'performance_1200x800': check_performance(),
    }
    args.out_dir.mkdir(parents=True, exist_ok=True)
    (args.out_dir / 'benchmark.json').write_text(json.dumps(report, indent=2))
    plot_figures(args.out_dir)
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
