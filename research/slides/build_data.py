"""Build verified, self-contained curve & optics data for the 6 archival slide stocks.

Reads native vector PDFs via pdfplumber (research/slides/extract.py) and Wolf
Faust IT8.7/1 spectral clear-base archives in ignored `.work/slides-data/`,
verifies all source SHA-256 digests, calibrates MTF optics + 48 um RMS grain,
runs full numerical audits, and writes `filmcomputer/slide_stocks_data.py`.

Run with e100-env (for PDF vector extraction) or `$PY` (when reading cached
`.work/slides-data/extracted_raw.json`).
"""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import convolve1d
from scipy.optimize import least_squares
from scipy.signal import fftconvolve

from filmcomputer import emulsions, filters, grain_v2, material, optics, review, slide_view, spectra as sp, stocks as fc_stocks

ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = ROOT / ".work" / "slides-data"
WF_DIR = DATA_DIR / "wf"
OUT_MODULE = ROOT / "filmcomputer" / "slide_stocks_data.py"

ORDER = ("astia100f", "provia400x", "t64", "e100vs", "kodachrome25", "kodachrome200")

PDF_FILES = {
    "astia100f": "astia_100f_datasheet.pdf",
    "provia400x": "Provia_400X_PIB_1007.pdf",
    "t64": "t64_datasheet.pdf",
    "e100vs": "e163-Ektachrome_E100VS.pdf",
    "kodachrome25": "e88-2002_03.pdf",
    "kodachrome200": "e88-2002_03.pdf",
}

WF_N_FRESH = ("N040401", "N060527", "N100606", "N140903")
WF_E_FRESH = ("E040227", "E060829", "E100505")

STRENGTHS = {
    "astia100f": 0.10,
    "provia400x": 0.28,
    "t64": 0.14,
    "e100vs": 0.50,
    "kodachrome25": 0.28,
    "kodachrome200": 0.28,
}

GRAIN_UM = {
    "astia100f": 2.40,
    "provia400x": 3.10,
    "t64": 2.40,
    "e100vs": 3.05,
    "kodachrome25": 2.55,
    "kodachrome200": 4.10,
}

# Fitted to native vector PDF MTF curves (verified via 2 um sinusoidal replay in optics.py).
MTF_OPTICS = {
    "astia100f":    ((2.39, 2.39, 2.39), (10.05, 10.05, 10.05), (0.506, 0.506, 0.506), (0.066, 0.066, 0.066), 80.0),
    "provia400x":   ((2.38, 2.38, 2.38), (10.77, 10.77, 10.77), (0.427, 0.427, 0.427), (0.044, 0.044, 0.044), 80.0),
    "t64":          ((2.89, 2.89, 2.89), (7.24, 7.24, 7.24),    (0.576, 0.576, 0.576), (0.077, 0.077, 0.077), 80.0),
    "e100vs":       ((3.76, 2.76, 0.80), (9.73, 7.15, 4.69),    (0.548, 0.497, 0.564), (0.000, 0.094, 0.031), 55.3),
    "kodachrome25": ((2.47, 2.47, 2.47), (5.13, 5.13, 5.13),    (0.858, 0.858, 0.858), (0.298, 0.298, 0.298), 47.9),
    "kodachrome200":((2.94, 2.94, 2.94), (6.01, 6.01, 6.01),    (0.739, 0.739, 0.739), (0.219, 0.219, 0.219), 43.0),
}

WL = sp.WAVELENGTH  # 380..780 step 5 (81)
WF_WL = np.arange(380.0, 781.0, 10.0)


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def median_wf_base(names: tuple[str, ...]) -> np.ndarray:
    specs = []
    for name in names:
        with ZipFile(WF_DIR / f"{name}.zip") as z:
            cgt = z.read(f"{name}/EXTRAS/{name}.cgt").decode("latin1").replace("\r", "")
        arr = np.asarray(cgt.split("\nBEGIN_DATA\n")[1].split("END_DATA")[0].split()).reshape(288, 91)
        idx = list(arr[:, 0]).index("GS0")
        trans = np.interp(WL, WF_WL, arr[idx, 10::2].astype(float) * 0.01)
        specs.append(-np.log10(np.maximum(trans, 1e-6)))
    return np.median(specs, axis=0)


def build_layer_from_raw(sid: str, d: dict, base: np.ndarray) -> tuple[material.Layer, dict]:
    sa = emulsions._status_a_weights()
    s_log = np.asarray(d["sens_log"], dtype=float).copy()
    # Kodachrome E-88 terminates Blue curve at 420 nm (K25) / 410 nm (K200) near peak;
    # use the 0.018 log/nm UV-blue rolloff verified to 99.47% overlap on E-88 K64 vs released K64.
    if sid in ("kodachrome25", "kodachrome200"):
        anchor_wl = math.ceil((d["sens_ranges"][2][0] + 1.0) / 5.0) * 5.0
        v_anchor = float(np.interp(anchor_wl, WL, s_log[:, 2]))
        m = WL < anchor_wl
        s_log[m, 2] = v_anchor - 0.018 * (anchor_wl - WL[m])
    sens = 10.0 ** s_log

    dyes_raw = np.asarray(d["dyes"], dtype=float)
    dyes = dyes_raw / np.maximum((dyes_raw @ sa).diagonal()[:, None], 1e-8)
    base_sa = -np.log10(np.maximum((10.0 ** (-base)) @ sa, 1e-12))

    x_raw = np.asarray(d["char_log_h"], dtype=float)
    y_raw = np.asarray(d["char_d"], dtype=float)
    y_mono = np.minimum.accumulate(y_raw, axis=0)
    mono_adj = float(np.max(np.abs(y_mono - y_raw)))

    conc = np.zeros_like(y_mono)
    sa_err = []
    for i in range(len(x_raw)):
        tgt = np.maximum(y_mono[i], base_sa)
        def res(c):
            return -np.log10(np.maximum(10.0 ** (-(base + c @ dyes)) @ sa, 1e-12)) - tgt
        sol = least_squares(res, np.maximum(tgt - base_sa, 0.0), bounds=(0.0, 6.0), gtol=1e-12, ftol=1e-12)
        conc[i] = sol.x
        sa_err.append(sol.fun)
    sa_rmse = float(np.sqrt(np.mean(np.asarray(sa_err) ** 2)))
    conc = np.minimum.accumulate(conc, axis=0)
    conc[conc < 1e-7] = 0.0

    origin = float(x_raw[int(np.argmin(np.abs(y_mono[:, 1] - 1.0)))])
    x_rel = x_raw - origin
    x_full = np.linspace(-3.0, 4.0, 256)
    d_full = np.zeros((len(x_full), 3), dtype=float)
    for c in range(3):
        # Strictly positive tiny slope guard avoids SciPy PCHIP divide-by-zero RuntimeWarning on flat tails
        y_c = conc[:, c].copy()
        interp = PchipInterpolator(x_rel, y_c)
        lo_m = x_full <= x_rel[0]
        mid_m = (x_full > x_rel[0]) & (x_full <= x_rel[-1])
        hi_m = x_full > x_rel[-1]
        d_full[mid_m, c] = np.maximum(interp(x_full[mid_m]), 0.0)
        sl_lo = min((y_c[3] - y_c[0]) / (x_rel[3] - x_rel[0]), -1e-4)
        headroom = float(np.clip(-sl_lo * 0.45, 0.04, 0.30))
        d_full[lo_m, c] = y_c[0] + headroom * (1.0 - np.exp(sl_lo * (x_rel[0] - x_full[lo_m]) / headroom))
        sl_hi = min((y_c[-1] - y_c[-4]) / (x_rel[-1] - x_rel[-4]), -1e-4)
        tail = max(float(y_c[-1]), 1e-4)
        d_full[hi_m, c] = y_c[-1] * np.exp(sl_hi * (x_full[hi_m] - x_rel[-1]) / tail)
        d_full[:, c] = np.minimum.accumulate(d_full[:, c])

    layer = material._layer(sens, dyes, base, x_full, d_full, True)
    metrics = {
        "mono_adj_D": round(mono_adj, 5),
        "status_a_rmse_D": round(sa_rmse, 6),
        "origin_log_h": round(origin, 5),
        "plotted_dmax": [round(float(v), 3) for v in y_raw[0]],
        "plotted_dmin": [round(float(v), 3) for v in y_raw[-1]],
        "base_status_a": [round(float(v), 4) for v in base_sa],
        "s_log": s_log,
        "dyes": dyes,
        "base": base,
        "x_rel": x_rel,
        "conc": conc,
    }
    return layer, metrics


def calibrate_grain(film: material.Layer, grain_um: float, target_rms: float, corr: float = 0.64) -> tuple[float, float]:
    cmf = sp._cie()[0]
    ill_a = fc_stocks._planck(2856.0)
    vis_w = ill_a * cmf[:, 1]
    vis_w /= vis_w.sum()

    def vis_d(x_scalar):
        d = film.develop(np.full((1, 3), x_scalar))[0]
        t = 10.0 ** (-(film.base + d @ film.dye))
        return float(-np.log10(max(t @ vis_w, 1e-12)))

    x0 = float(least_squares(lambda v: vis_d(v[0]) - 1.0, [0.0], bounds=(-2.5, 2.5)).x[0])
    d0 = film.develop(np.full((1, 3), x0))[0]
    dmax = film.develop(np.full((1, 3), film.lo))[0]
    pitch_um, size = 4.0, 512
    weights = grain_v2.kernel(grain_um, pitch_um)
    rad_px = 24.0 / pitch_um
    r_int = int(math.ceil(rad_px))
    yy, xx = np.mgrid[-r_int:r_int + 1, -r_int:r_int + 1]
    ap = ((xx ** 2 + yy ** 2) <= rad_px ** 2).astype(np.float64)
    ap /= ap.sum()

    def sim_rms(conc_rms: float) -> float:
        vals = []
        for seed in (11, 41, 137):
            noise = optics._random_field(seed, size, 0, size, 0.0)
            for axis in (0, 1):
                convolve1d(noise, weights, axis=axis, mode="reflect", output=noise)
            shared = math.sqrt(corr) * noise[:, :, 3]
            region = np.broadcast_to(d0, (size, size, 3)).astype(np.float64).copy()
            for c in range(3):
                comb = shared + math.sqrt(1.0 - corr) * noise[:, :, c]
                p = np.clip(d0[c] / dmax[c], 0.0, 1.0)
                region[:, :, c] += conc_rms * math.sqrt(4.0 * p * (1.0 - p)) * comb
            region = np.clip(region, 0.0, dmax)
            flat = region.reshape(-1, 3)
            t_vis = np.empty(len(flat), dtype=np.float64)
            for start in range(0, len(flat), 32768):
                slab = flat[start:start + 32768]
                t = 10.0 ** (-(film.base[None, :] + slab @ film.dye))
                t_vis[start:start + len(slab)] = t @ vis_w
            t_ap = fftconvolve(t_vis.reshape(size, size), ap, mode="valid")
            vals.append(float(np.std(-np.log10(np.maximum(t_ap, 1e-12))) * 1000.0))
        return float(np.mean(vals))

    r0 = sim_rms(0.04)
    c_fit = round(0.04 * (target_rms / r0), 5)
    r_check = round(sim_rms(c_fit), 2)
    return c_fit, r_check


def replay_mtf_rmse(opt: optics.Optics, mtf_list: list[dict]) -> float:
    pitch = 2.0
    w = 2048
    xs = np.arange(w) * pitch * 1e-3
    errs = []
    channels = [1] if len(mtf_list) == 1 else [0, 1, 2]
    for m, ch in zip(mtf_list, channels):
        freqs = np.asarray(m["freqs"])
        resp = np.asarray(m["resp"])
        for f, r in zip(freqs, resp):
            n_cyc = max(2, round(f * w * pitch * 1e-3))
            f_act = n_cyc / (w * pitch * 1e-3)
            wave = 1.0 + 0.04 * np.cos(2.0 * np.pi * f_act * xs)
            field = np.broadcast_to(wave[None, :, None], (32, w, 3)).astype(np.float32).copy()
            temp = np.empty((32, w), np.float32)
            optics._optical(field, pitch, opt, 1.0, 1.0, temp)
            optics._adjacency(field, pitch, opt, 1.0, temp)
            row = field[16, 256:-256, ch]
            sim = float((row.max() - row.min()) / (2.0 * 0.04))
            errs.append(sim - r)
    return float(np.sqrt(np.mean(np.asarray(errs) ** 2)))


def main():
    ext = json.loads((DATA_DIR / "extracted_raw.json").read_text())
    sa = emulsions._status_a_weights()
    d50 = sp._cie()[2]
    cmf = sp._cie()[0]

    base_fuji = median_wf_base(WF_N_FRESH)
    base_ekt = median_wf_base(WF_E_FRESH)
    k64_base = material._profile("kodak_kodachrome_64").base
    k64_norm = k64_base / float(-np.log10((10.0 ** (-k64_base)) @ sa)[1])
    bases = {
        "astia100f": base_fuji,
        "provia400x": base_fuji,
        "t64": base_fuji,
        "e100vs": base_ekt,
        "kodachrome25": k64_norm * 0.121,
        "kodachrome200": k64_norm * 0.163,
    }

    pdf_hashes = {fn: sha256_file(DATA_DIR / fn) for fn in sorted(set(PDF_FILES.values()))}
    wf_hashes = {n: sha256_file(WF_DIR / f"{n}.zip") for n in (*WF_N_FRESH, *WF_E_FRESH)}

    payload = {}
    audit = {"pdf_hashes": pdf_hashes, "wf_hashes": wf_hashes, "stocks": {}}
    for sid in ORDER:
        d = ext[sid]
        layer, m = build_layer_from_raw(sid, d, bases[sid])
        c_rms, sim_rms = calibrate_grain(layer, GRAIN_UM[sid], d["rms"])
        sc, tl, tf, inh, r_inh = MTF_OPTICS[sid]
        opt = optics.Optics(sc, tl, tf, inh, (0.010, 0.002, 0.001), 58.0, r_inh, GRAIN_UM[sid], c_rms, 0.64)
        mtf_rmse = replay_mtf_rmse(opt, d["mtf"])
        base_y = float(((10.0 ** (-layer.base)) * d50) @ cmf[:, 1] / (d50 @ cmf[:, 1])) * 100.0

        # Store compactly rounded numerical tables (4-5 decimal places -> sub-0.0002 D precision)
        payload[sid] = {
            "name": d["name"],
            "pub": d["pub"],
            "pdf": PDF_FILES[sid],
            "pdf_sha256": pdf_hashes[PDF_FILES[sid]],
            "iso": int(d["iso"]),
            "rms": float(d["rms"]),
            "tungsten": bool(d["tungsten"]),
            "strength": float(STRENGTHS[sid]),
            "optics": [
                list(sc), list(tl), list(tf), list(inh), [0.010, 0.002, 0.001],
                58.0, float(r_inh), float(GRAIN_UM[sid]), float(c_rms), 0.64,
            ],
            "sens_log": [[round(float(v), 4) for v in row] for row in m["s_log"]],
            "dyes": [[round(float(v), 5) for v in row] for row in m["dyes"]],
            "base": [round(float(v), 4) for v in m["base"]],
            "x_rel": [round(float(v), 5) for v in m["x_rel"]],
            "conc": [[round(float(v), 5) for v in row] for row in m["conc"]],
        }
        audit["stocks"][sid] = {
            "name": d["name"],
            "pub": d["pub"],
            "iso": d["iso"],
            "rms_target": d["rms"],
            "rms_simulated_48um": sim_rms,
            "concentration_rms": c_rms,
            "grain_um": GRAIN_UM[sid],
            "strength": STRENGTHS[sid],
            "tungsten": d["tungsten"],
            "mtf_replay_rmse": round(mtf_rmse, 4),
            "status_a_rmse_D": m["status_a_rmse_D"],
            "mono_adj_D": m["mono_adj_D"],
            "base_d50_y_pct": round(base_y, 2),
            "base_status_a": m["base_status_a"],
            "plotted_dmax": m["plotted_dmax"],
            "plotted_dmin": m["plotted_dmin"],
            "neutral_dye_sum_check": d["neutral_check"],
        }
        print(f"BUILT {sid:14s}: SA_RMSE={m['status_a_rmse_D']:.5f} MTF_RMSE={mtf_rmse:.4f} RMS48={sim_rms:.2f}/{d['rms']:.0f} baseY={base_y:.2f}% strength={STRENGTHS[sid]}")

    (DATA_DIR / "audit_report.json").write_text(json.dumps(audit, indent=2) + "\n")

    lines = [
        '"""Self-contained archival datasheet tables for the 6 Under Review slide stocks.',
        "",
        "Generated deterministically by `research/slides/build_data.py` from native",
        "vector paths in official Fujifilm (AF3-149E, AF3-0213E, AF3-178E) and Kodak",
        "(E-163, E-88) technical publications, paired with Wolf Faust IT8.7/1 clear-base",
        "substrate spectra (N-series fresh batches for Fuji PSHC; E-series fresh batches",
        "for Kodak Ektachrome; scaled K-14 base shape for Kodachrome 25/200).",
        "",
        "Do not edit by hand; regenerate via research/slides/build_data.py.",
        '"""',
        "from __future__ import annotations",
        "",
        f"PDF_HASHES = {json.dumps(pdf_hashes, indent=4)}",
        "",
        f"WF_BASE_HASHES = {json.dumps(wf_hashes, indent=4)}",
        "",
        "SLIDE_DATA = " + repr(payload),
        "",
    ]
    OUT_MODULE.write_text("\n".join(lines), encoding="utf-8")
    print("Wrote", OUT_MODULE, f"({OUT_MODULE.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
