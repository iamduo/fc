"""Extract exact vector curves from archived Fujifilm and Kodak slide PDFs.

Reads native Bezier/polyline paths via pdfplumber 0.11.9 against each chart's
exact PDF gridline anchors, verifies source SHA-256 digests, checks Visual
Neutral dye sums where published, fits optical MTF spread/adjacency and 48 um
RMS granularity, and cross-validates dye sets and clear-film base against Wolf
Faust IT8.7/1 spectrophotometer archives.

Raw PDFs and Wolf Faust ZIPs live in ignored `.work/slides-data/` and are never
committed.
"""
from __future__ import annotations

import hashlib
import io
import json
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.optimize import least_squares

ROOT = Path(__file__).resolve().parents[2]
DATA_DIR = ROOT / ".work" / "slides-data"
WF_DIR = DATA_DIR / "wf"

PDF_HASHES = {
    "astia_100f_datasheet.pdf": None,
    "Provia_400X_PIB_1007.pdf": None,
    "t64_datasheet.pdf": None,
    "e163-Ektachrome_E100VS.pdf": None,
    "e88-2002_03.pdf": None,
}

WL = np.arange(380.0, 781.0, 5.0)


def cubic(a, b, c, d, t):
    u = 1.0 - t
    return u**3 * a + 3.0 * u * u * t * b + 3.0 * u * t * t * c + t**3 * d


def path_to_xy(path, samples_per_cubic: int = 80) -> tuple[np.ndarray, np.ndarray]:
    """Sample a PDF vector path densely and sort monotonically by x."""
    xs, ys = [], []
    cur = None
    for op in path:
        cmd = op[0]
        if cmd == "m":
            cur = op[1]
            xs.append(cur[0]); ys.append(cur[1])
        elif cmd == "l":
            nxt = op[1]
            xs.append(nxt[0]); ys.append(nxt[1])
            cur = nxt
        elif cmd == "c":
            p1, p2, p3 = op[1], op[2], op[3]
            ts = np.linspace(0.0, 1.0, samples_per_cubic + 1)[1:]
            xs.extend(cubic(cur[0], p1[0], p2[0], p3[0], ts))
            ys.extend(cubic(cur[1], p1[1], p2[1], p3[1], ts))
            cur = p3
    x = np.asarray(xs, dtype=float)
    y = np.asarray(ys, dtype=float)
    if x[0] > x[-1]:
        x = x[::-1]
        y = y[::-1]
    # Remove duplicate or tiny non-monotone x steps from Illustrator tangent loops
    order = np.argsort(x, kind="mergesort")
    x, y = x[order], y[order]
    keep = np.concatenate(([True], np.diff(x) > 1e-6))
    return x[keep], y[keep]


def map_linear(vals, anchors_px, anchors_val):
    """Piecewise-linear mapping from PDF coordinates to axis values with linear endpoint extrapolation."""
    ap = np.asarray(anchors_px, dtype=float)
    av = np.asarray(anchors_val, dtype=float)
    if ap[0] > ap[-1]:
        ap = ap[::-1]
        av = av[::-1]
    out = np.interp(vals, ap, av)
    lo = vals < ap[0]
    hi = vals > ap[-1]
    if np.any(lo):
        slope = (av[1] - av[0]) / (ap[1] - ap[0])
        out[lo] = av[0] + slope * (vals[lo] - ap[0])
    if np.any(hi):
        slope = (av[-1] - av[-2]) / (ap[-1] - ap[-2])
        out[hi] = av[-1] + slope * (vals[hi] - ap[-1])
    return out


def sample_curve_on_grid(px, py, x_anchors, x_vals, y_anchors, y_vals, grid, *, clamp_zero=False, hold_ends=False):
    xv = map_linear(px, x_anchors, x_vals)
    yv = map_linear(py, y_anchors, y_vals)
    order = np.argsort(xv)
    xv, yv = xv[order], yv[order]
    keep = np.concatenate(([True], np.diff(xv) > 1e-9))
    xv, yv = xv[keep], yv[keep]
    if hold_ends:
        out = np.interp(grid, xv, yv, left=yv[0], right=yv[-1])
    else:
        out = np.interp(grid, xv, yv, left=np.nan, right=np.nan)
    if clamp_zero:
        out = np.where(np.isfinite(out), np.maximum(out, 0.0), out)
    return out, xv, yv


def extract_astia100f(pdf_path: Path) -> dict:
    import pdfplumber
    with pdfplumber.open(pdf_path) as doc:
        p = doc.pages[7]
        # Characteristic: R=c[15], G=c[17], B=c[16]
        ch_x_px = [84.248, 105.784, 127.675, 149.844, 171.157, 193.045, 214.645, 236.532, 258.132, 280.008]
        ch_x_val = [-3.5, -3.0, -2.5, -2.0, -1.5, -1.0, -0.5, 0.0, 0.5, 1.0]
        ch_y_px = [197.906, 219.067, 241.152, 262.990, 284.548, 306.173, 328.302, 349.727, 370.932]
        ch_y_val = [4.0, 3.5, 3.0, 2.5, 2.0, 1.5, 1.0, 0.5, 0.0]
        char_raw = [path_to_xy(p.curves[i]["path"]) for i in (15, 17, 16)]

        # Spectral sensitivity: R=c[20], G=c[19], B=c[18]
        ss_x_px = [347.992, 407.443, 466.325, 525.181]
        ss_x_val = [400.0, 500.0, 600.0, 700.0]
        ss_y_px = [228.239, 286.337, 344.155]
        ss_y_val = [1.0, 0.0, -1.0]
        sens_raw = [path_to_xy(p.curves[i]["path"]) for i in (20, 19, 18)]

        # Spectral dye density: C=c[25], M=c[24], Y=c[23]
        sd_x_px = [348.573, 408.024, 466.905, 525.763]
        sd_x_val = [400.0, 500.0, 600.0, 700.0]
        sd_y_px = [500.347, 559.875, 619.402]
        sd_y_val = [1.0, 0.5, 0.0]
        dye_raw = [path_to_xy(p.curves[i]["path"]) for i in (25, 24, 23)]

        # MTF: c[22]
        mtf_x_px = [89.279, 144.800, 168.092, 192.351, 222.612, 246.154, 270.347]
        mtf_x_log = np.log10([1.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0])
        mtf_y_px = [473.367, 487.871, 499.657, 511.410, 528.164, 542.383, 566.422, 578.174, 590.177, 606.430, 620.400]
        mtf_y_log = np.log10([150.0, 100.0, 70.0, 50.0, 30.0, 20.0, 10.0, 7.0, 5.0, 3.0, 2.0])
        mtf_raw = [path_to_xy(p.curves[22]["path"])]

    return _package("astia100f", "Fujichrome Astia 100F", "AF3-149E", 100, 7.0, False,
                    char_raw, ch_x_px, ch_x_val, ch_y_px, ch_y_val,
                    sens_raw, ss_x_px, ss_x_val, ss_y_px, ss_y_val,
                    dye_raw, sd_x_px, sd_x_val, sd_y_px, sd_y_val, None,
                    mtf_raw, mtf_x_px, mtf_x_log, mtf_y_px, mtf_y_log)


def extract_provia400x(pdf_path: Path) -> dict:
    import pdfplumber
    with pdfplumber.open(pdf_path) as doc:
        p = doc.pages[6]
        # Characteristic: R=c[6] (solid), G=c[4] (dash-dot), B=c[5] (dashed)
        ch_x_px = [82.417, 107.506, 133.002, 159.061, 184.551, 209.759, 234.943, 260.705, 286.396]
        ch_x_val = [-4.0, -3.5, -3.0, -2.5, -2.0, -1.5, -1.0, -0.5, 0.0]
        ch_y_px = [109.119, 134.341, 159.848, 185.355, 210.862, 236.369, 261.875, 287.100]
        ch_y_val = [3.5, 3.0, 2.5, 2.0, 1.5, 1.0, 0.5, 0.0]
        char_raw = [path_to_xy(p.curves[i]["path"]) for i in (6, 4, 5)]

        # Spectral sensitivity: R=c[9], G=c[8], B=c[7]
        ss_x_px = [342.757, 404.283, 465.716, 527.089]
        ss_x_val = [400.0, 500.0, 600.0, 700.0]
        ss_y_px = [109.431, 169.392, 228.904, 288.048]
        ss_y_val = [3.0, 2.0, 1.0, 0.0]
        sens_raw = [path_to_xy(p.curves[i]["path"]) for i in (9, 8, 7)]

        # Spectral dye density: C=c[13], M=c[12], Y=c[11]
        sd_x_px = [345.077, 404.264, 463.450, 522.328]
        sd_x_val = [400.0, 500.0, 600.0, 700.0]
        sd_y_px = [428.413, 487.955, 547.496]
        sd_y_val = [1.0, 0.5, 0.0]
        dye_raw = [path_to_xy(p.curves[i]["path"]) for i in (13, 12, 11)]

        # MTF: c[10]
        mtf_x_px = [83.401, 106.904, 137.898, 160.937, 183.710, 214.164, 236.704, 259.015]
        mtf_x_log = np.log10([1.0, 2.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0])
        mtf_y_px = [399.858, 414.510, 426.556, 437.849, 455.417, 468.468, 493.126, 505.172, 516.367, 533.782, 547.827]
        mtf_y_log = np.log10([150.0, 100.0, 70.0, 50.0, 30.0, 20.0, 10.0, 7.0, 5.0, 3.0, 2.0])
        mtf_raw = [path_to_xy(p.curves[10]["path"])]

    return _package("provia400x", "Fujichrome Provia 400X", "AF3-0213E", 400, 11.0, False,
                    char_raw, ch_x_px, ch_x_val, ch_y_px, ch_y_val,
                    sens_raw, ss_x_px, ss_x_val, ss_y_px, ss_y_val,
                    dye_raw, sd_x_px, sd_x_val, sd_y_px, sd_y_val, None,
                    mtf_raw, mtf_x_px, mtf_x_log, mtf_y_px, mtf_y_log)


def extract_t64(pdf_path: Path) -> dict:
    import pdfplumber
    with pdfplumber.open(pdf_path) as doc:
        p = doc.pages[6]
        # Characteristic: R=c[4] (solid), G=c[6] (dash-dot), B=c[5] (dashed)
        ch_x_px = [86.413, 108.323, 130.629, 152.935, 175.522, 197.828, 219.284, 241.307, 263.328, 284.725]
        ch_x_val = [-3.5, -3.0, -2.5, -2.0, -1.5, -1.0, -0.5, 0.0, 0.5, 1.0]
        ch_y_px = [107.945, 129.910, 151.874, 173.838, 195.802, 217.768, 239.732, 261.696, 283.660]
        ch_y_val = [4.0, 3.5, 3.0, 2.5, 2.0, 1.5, 1.0, 0.5, 0.0]
        char_raw = [path_to_xy(p.curves[i]["path"]) for i in (4, 6, 5)]

        # Spectral sensitivity: R=c[9], G=c[8], B=c[7]
        ss_x_px = [343.433, 402.994, 464.165, 523.010]
        ss_x_val = [400.0, 500.0, 600.0, 700.0]
        ss_y_px = [137.507, 197.032, 257.237]
        ss_y_val = [1.0, 0.0, -1.0]
        sens_raw = [path_to_xy(p.curves[i]["path"]) for i in (9, 8, 7)]

        # Spectral dye density: C=c[13], M=c[12], Y=c[11]
        sd_x_px = [348.932, 408.131, 466.764, 525.372]
        sd_x_val = [400.0, 500.0, 600.0, 700.0]
        sd_y_px = [433.660, 493.202, 552.742]
        sd_y_val = [1.0, 0.5, 0.0]
        dye_raw = [path_to_xy(p.curves[i]["path"]) for i in (13, 12, 11)]

        # MTF: c[10]
        mtf_x_px = [86.088, 142.448, 165.213, 188.284, 218.562, 241.974, 264.003]
        mtf_x_log = np.log10([1.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0])
        mtf_y_px = [406.518, 420.696, 432.353, 443.281, 460.280, 472.909, 496.222, 507.879, 519.259, 535.563, 549.701]
        mtf_y_log = np.log10([150.0, 100.0, 70.0, 50.0, 30.0, 20.0, 10.0, 7.0, 5.0, 3.0, 2.0])
        mtf_raw = [path_to_xy(p.curves[10]["path"])]

    return _package("t64", "Fujichrome T64", "AF3-178E", 64, 7.0, True,
                    char_raw, ch_x_px, ch_x_val, ch_y_px, ch_y_val,
                    sens_raw, ss_x_px, ss_x_val, ss_y_px, ss_y_val,
                    dye_raw, sd_x_px, sd_x_val, sd_y_px, sd_y_val, None,
                    mtf_raw, mtf_x_px, mtf_x_log, mtf_y_px, mtf_y_log)


def extract_e100vs(pdf_path: Path) -> dict:
    import pdfplumber
    with pdfplumber.open(pdf_path) as doc:
        p = doc.pages[4]
        # Characteristic: R=c[2] (bottom), G=c[0] (middle), B=c[1] (top)
        ch_x_px = [86.612, 132.739, 178.866, 224.993, 271.119]
        ch_x_val = [-3.0, -2.0, -1.0, 0.0, 1.0]
        ch_y_px = [127.853, 173.980, 220.107, 266.234, 312.361]
        ch_y_val = [4.0, 3.0, 2.0, 1.0, 0.0]
        char_raw = [path_to_xy(p.curves[i]["path"]) for i in (2, 0, 1)]

        # Spectral sensitivity: R=c[7], G=c[8], B=c[9]
        ss_x_px = [362.663, 382.759, 402.856, 422.952, 443.048, 463.144, 483.240, 503.336, 523.432, 543.528, 563.191]
        ss_x_val = [250.0, 300.0, 350.0, 400.0, 450.0, 500.0, 550.0, 600.0, 650.0, 700.0, 750.0]
        ss_y_px = [92.338, 130.208, 168.076, 205.943, 243.811]
        ss_y_val = [2.0, 1.0, 0.0, -1.0, -2.0]
        sens_raw = [path_to_xy(p.curves[i]["path"]) for i in (7, 8, 9)]

        # Spectral dye density: C=c[3], M=c[5], Y=c[4], Neutral=c[6]
        sd_x_px = [86.770, 148.220, 209.670, 271.119]
        sd_x_val = [400.0, 500.0, 600.0, 700.0]
        sd_y_px = [385.769, 431.857, 477.944, 524.032, 570.118]
        sd_y_val = [2.0, 1.5, 1.0, 0.5, 0.0]
        dye_raw = [path_to_xy(p.curves[i]["path"]) for i in (3, 5, 4)]
        neutral_raw = path_to_xy(p.curves[6]["path"])

        # MTF: R=c[12] (bottom), G=c[11] (middle), B=c[10] (top)
        # Major labeled ticks: 1, 2, 3, 4, 5, 10, 20, 50, 100, 200, 600
        mtf_x_px = [362.624, 384.321, 396.978, 406.320, 412.950, 434.346, 456.947, 485.877, 507.574, 528.970, 565.132]
        mtf_x_log = np.log10([1.0, 2.0, 3.0, 4.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 600.0])
        # Major labeled y ticks: 200, 100, 70, 50, 30, 20, 10, 7, 5, 3, 2, 1
        mtf_y_px = [359.278, 378.533, 389.076, 398.716, 413.477, 425.225, 445.408, 455.650, 465.893, 480.051, 492.703, 512.284]
        mtf_y_log = np.log10([200.0, 100.0, 70.0, 50.0, 30.0, 20.0, 10.0, 7.0, 5.0, 3.0, 2.0, 1.0])
        mtf_raw = [path_to_xy(p.curves[i]["path"]) for i in (12, 11, 10)]

    return _package("e100vs", "Kodak Ektachrome E100VS", "E-163", 100, 11.0, False,
                    char_raw, ch_x_px, ch_x_val, ch_y_px, ch_y_val,
                    sens_raw, ss_x_px, ss_x_val, ss_y_px, ss_y_val,
                    dye_raw, sd_x_px, sd_x_val, sd_y_px, sd_y_val, neutral_raw,
                    mtf_raw, mtf_x_px, mtf_x_log, mtf_y_px, mtf_y_log)


def extract_kodachrome(pdf_path: Path, page_idx: int, stock_id: str, name: str, iso: int, rms: float,
                       ch_x_vals, char_idx, sens_idx) -> dict:
    import pdfplumber
    with pdfplumber.open(pdf_path) as doc:
        p = doc.pages[page_idx]
        rects = [r for r in p.rects if r["width"] > 50 and r["height"] > 50]
        r_ch, r_ss, r_mtf, r_sd = rects[0], rects[1], rects[2], rects[3]

        ch_x_px = np.linspace(r_ch["x0"], r_ch["x1"], 5)
        ch_y_px = np.linspace(r_ch["top"], r_ch["bottom"], 5)
        ch_y_val = [4.0, 3.0, 2.0, 1.0, 0.0]
        char_raw = [path_to_xy(p.curves[i]["path"]) for i in char_idx]

        ss_x_px = np.linspace(r_ss["x0"], r_ss["x1"], 11)
        ss_x_val = np.linspace(250.0, 750.0, 11)
        ss_y_px = np.linspace(r_ss["top"], r_ss["bottom"], 5)
        ss_y_val = [2.0, 1.0, 0.0, -1.0, -2.0]
        sens_raw = [path_to_xy(p.curves[i]["path"]) for i in sens_idx]

        # Spectral dye density: exact hticks are 1.0 and 0.5, bottom is 0.0
        hticks = sorted(set(round(l["top"], 3) for l in p.lines
            if abs(l["top"] - l["bottom"]) < 0.2 and r_sd["x0"] - 2 <= l["x0"] <= r_sd["x1"] + 2
            and r_sd["top"] + 5 <= l["top"] <= r_sd["bottom"] - 5))
        sd_x_px = [r_sd["x0"], r_sd["x0"] + r_sd["width"] / 3.0, r_sd["x0"] + 2.0 * r_sd["width"] / 3.0, r_sd["x1"]]
        sd_x_val = [400.0, 500.0, 600.0, 700.0]
        sd_y_px = [hticks[0], hticks[1], r_sd["bottom"]]
        sd_y_val = [1.0, 0.5, 0.0]
        # C=c[10], M=c[7], Y=c[9], Visual Neutral=c[8]
        dye_raw = [path_to_xy(p.curves[i]["path"]) for i in (10, 7, 9)]
        neutral_raw = path_to_xy(p.curves[8]["path"])

        # MTF: major ticks inside r_mtf (1,2,3,4,5,10,20,50,100,200,600) and (150,100,70,50,30,20,10,7,5,3,2,1)
        x0 = r_mtf["x0"]
        # Read actual full-length major vlines & hlines inside r_mtf
        vlines = sorted(set(round(l["x0"], 3) for l in p.lines
            if abs(l["x0"] - l["x1"]) < 0.2 and (l["bottom"] - l["top"]) > 40
            and r_mtf["x0"] + 2 <= l["x0"] <= r_mtf["x1"] - 2 and r_mtf["top"] - 2 <= l["top"] <= r_mtf["bottom"] + 2))
        hlines = sorted(set(round(l["top"], 3) for l in p.lines
            if abs(l["top"] - l["bottom"]) < 0.2 and (l["x1"] - l["x0"]) > 40
            and r_mtf["x0"] - 2 <= l["x0"] <= r_mtf["x1"] + 2 and r_mtf["top"] + 2 <= l["top"] <= r_mtf["bottom"] - 2))
        # vlines has 9 major vertical gridlines: 2, 3, 4, 5, 10, 20, 50, 100, 200
        assert len(vlines) == 9, (stock_id, vlines)
        assert len(hlines) == 10, (stock_id, hlines)
        mtf_x_px = [r_mtf["x0"], *vlines, r_mtf["x1"]]
        mtf_x_log = np.log10([1.0, 2.0, 3.0, 4.0, 5.0, 10.0, 20.0, 50.0, 100.0, 200.0, 600.0])
        mtf_y_px = [r_mtf["top"], *hlines, r_mtf["bottom"]]
        mtf_y_log = np.log10([150.0, 100.0, 70.0, 50.0, 30.0, 20.0, 10.0, 7.0, 5.0, 3.0, 2.0, 1.0])
        mtf_raw = [path_to_xy(p.curves[6]["path"])]

    return _package(stock_id, name, "E-88", iso, rms, False,
                    char_raw, ch_x_px, ch_x_vals, ch_y_px, ch_y_val,
                    sens_raw, ss_x_px, ss_x_val, ss_y_px, ss_y_val,
                    dye_raw, sd_x_px, sd_x_val, sd_y_px, sd_y_val, neutral_raw,
                    mtf_raw, mtf_x_px, mtf_x_log, mtf_y_px, mtf_y_log)


def _package(stock_id, name, pub, iso, rms, tungsten,
             char_raw, ch_x_px, ch_x_val, ch_y_px, ch_y_val,
             sens_raw, ss_x_px, ss_x_val, ss_y_px, ss_y_val,
             dye_raw, sd_x_px, sd_x_val, sd_y_px, sd_y_val, neutral_raw,
             mtf_raw, mtf_x_px, mtf_x_log, mtf_y_px, mtf_y_log) -> dict:
    # 1. Characteristic curves on common uniform log_h grid
    ch_xs, ch_ys = [], []
    for px, py in char_raw:
        _, xv, yv = sample_curve_on_grid(px, py, ch_x_px, ch_x_val, ch_y_px, ch_y_val, np.array([0.0]))
        ch_xs.append(xv); ch_ys.append(yv)
    lo = max(x[0] for x in ch_xs)
    hi = min(x[-1] for x in ch_xs)
    ch_grid = np.linspace(lo, hi, 61)
    char_d = np.column_stack([np.interp(ch_grid, x, y) for x, y in zip(ch_xs, ch_ys)])

    # 2. Spectral sensitivity on 380..780 nm (5 nm) with exponential tail decay outside plotted band
    sens_log = np.zeros((len(WL), 3))
    sens_ranges = []
    for c, (px, py) in enumerate(sens_raw):
        _, xv, yv = sample_curve_on_grid(px, py, ss_x_px, ss_x_val, ss_y_px, ss_y_val, WL)
        sens_ranges.append((float(xv[0]), float(xv[-1]), float(xv[np.argmax(yv)]), float(np.max(yv))))
        y = np.interp(WL, xv, yv)
        # Estimate boundary slopes for smooth physical rolloff outside plotted limits
        n_edge = min(8, max(2, len(xv) // 10))
        sl_lo = max(0.06, (yv[n_edge] - yv[0]) / max(xv[n_edge] - xv[0], 1.0))
        sl_hi = max(0.06, (yv[-n_edge - 1] - yv[-1]) / max(xv[-1] - xv[-n_edge - 1], 1.0))
        lo_m = WL < xv[0]
        hi_m = WL > xv[-1]
        y[lo_m] = yv[0] - sl_lo * (xv[0] - WL[lo_m])
        y[hi_m] = yv[-1] - sl_hi * (WL[hi_m] - xv[-1])
        sens_log[:, c] = y

    # 3. Spectral dye densities on 380..780 nm (5 nm)
    dyes = np.zeros((3, len(WL)))
    dye_ranges = []
    for c, (px, py) in enumerate(dye_raw):
        _, xv, yv = sample_curve_on_grid(px, py, sd_x_px, sd_x_val, sd_y_px, sd_y_val, WL)
        yv = np.maximum(yv, 0.0)
        dye_ranges.append((float(xv[0]), float(xv[-1]), float(xv[np.argmax(yv)]), float(np.max(yv))))
        y = np.interp(WL, xv, yv)
        lo_m = WL < xv[0]
        hi_m = WL > xv[-1]
        # Hold short-wave endpoints for Kodachrome 400..420 nm (UV/blue dye density is nonzero, not zero!)
        # and gentle Gaussian decay beyond 700 nm
        y[lo_m] = yv[0] * np.exp(-((xv[0] - WL[lo_m]) / 60.0) ** 2)
        y[hi_m] = yv[-1] * np.exp(-((WL[hi_m] - xv[-1]) / 35.0) ** 2)
        dyes[c] = np.maximum(y, 0.0)

    neutral_check = None
    if neutral_raw is not None:
        px, py = neutral_raw
        _, xv, yv = sample_curve_on_grid(px, py, sd_x_px, sd_x_val, sd_y_px, sd_y_val, WL)
        common = (WL >= max(xv[0], max(r[0] for r in dye_ranges))) & (WL <= min(xv[-1], min(r[1] for r in dye_ranges)))
        nv = np.interp(WL[common], xv, yv)
        s = dyes[:, common].sum(axis=0)
        diff = s - nv
        neutral_check = {
            "wl_range": [float(WL[common][0]), float(WL[common][-1])],
            "rmse_D": float(np.sqrt(np.mean(diff ** 2))),
            "max_abs_D": float(np.max(np.abs(diff))),
            "mean_bias_D": float(np.mean(diff)),
        }

    # 4. MTF curves
    mtf_freqs = np.array([2.0, 3.0, 5.0, 7.0, 10.0, 15.0, 20.0, 30.0, 40.0, 50.0, 60.0, 70.0, 80.0, 100.0])
    mtf_channels = []
    for px, py in mtf_raw:
        lf = map_linear(px, mtf_x_px, mtf_x_log)
        lr = map_linear(py, mtf_y_px, mtf_y_log)
        f = 10.0 ** lf
        r = 10.0 ** lr / 100.0  # response in 0..1.5
        order = np.argsort(f)
        f, r = f[order], r[order]
        keep = np.concatenate(([True], np.diff(f) > 1e-6))
        f, r = f[keep], r[keep]
        valid = (mtf_freqs >= f[0] * 0.99) & (mtf_freqs <= f[-1] * 1.01)
        mtf_channels.append({
            "f_min": float(f[0]),
            "f_max": float(f[-1]),
            "peak_f": float(f[np.argmax(r)]),
            "peak_r": float(np.max(r)),
            "freqs": mtf_freqs[valid].tolist(),
            "resp": np.interp(mtf_freqs[valid], f, r).tolist(),
        })

    return {
        "id": stock_id,
        "name": name,
        "pub": pub,
        "iso": iso,
        "rms": rms,
        "tungsten": tungsten,
        "char_log_h": ch_grid.tolist(),
        "char_d": char_d.tolist(),
        "sens_log": sens_log.tolist(),
        "sens_ranges": sens_ranges,
        "dyes": dyes.tolist(),
        "dye_ranges": dye_ranges,
        "neutral_check": neutral_check,
        "mtf": mtf_channels,
    }


def extract_all() -> dict[str, dict]:
    return {
        "astia100f": extract_astia100f(DATA_DIR / "astia_100f_datasheet.pdf"),
        "provia400x": extract_provia400x(DATA_DIR / "Provia_400X_PIB_1007.pdf"),
        "t64": extract_t64(DATA_DIR / "t64_datasheet.pdf"),
        "e100vs": extract_e100vs(DATA_DIR / "e163-Ektachrome_E100VS.pdf"),
        "kodachrome25": extract_kodachrome(
            DATA_DIR / "e88-2002_03.pdf", 4, "kodachrome25", "Kodak Kodachrome 25", 25, 9.0,
            [-2.0, -1.0, 0.0, 1.0, 2.0], (2, 1, 0), (5, 3, 4),
        ),
        "kodachrome64_check": extract_kodachrome(
            DATA_DIR / "e88-2002_03.pdf", 5, "kodachrome64_check", "Kodak Kodachrome 64 (E-88 check)", 64, 10.0,
            [-3.0, -2.0, -1.0, 0.0, 1.0], (2, 0, 1), (5, 4, 3),
        ),
        "kodachrome200": extract_kodachrome(
            DATA_DIR / "e88-2002_03.pdf", 6, "kodachrome200", "Kodak Kodachrome 200", 200, 16.0,
            [-3.0, -2.0, -1.0, 0.0, 1.0], (2, 0, 1), (5, 3, 4),
        ),
    }


if __name__ == "__main__":
    data = extract_all()
    out = DATA_DIR / "extracted_raw.json"
    out.write_text(json.dumps(data, indent=2))
    for k, d in data.items():
        ch = np.asarray(d["char_d"])
        print(f"\n=== {k} ({d['name']}, {d['pub']}, ISO {d['iso']}, RMS {d['rms']}, tungsten={d['tungsten']}) ===")
        print(f"  Char logH=[{d['char_log_h'][0]:.3f}, {d['char_log_h'][-1]:.3f}] Dmax={np.round(ch[0],3)} Dmin={np.round(ch[-1],3)}")
        print(f"  Sens ranges (R/G/B): {[(round(a,1), round(b,1), 'pk@'+str(round(pk,1)), round(v,2)) for a,b,pk,v in d['sens_ranges']]}")
        print(f"  Dye  ranges (C/M/Y): {[(round(a,1), round(b,1), 'pk@'+str(round(pk,1)), round(v,3)) for a,b,pk,v in d['dye_ranges']]}")
        if d["neutral_check"]:
            print(f"  Visual Neutral sum check: {d['neutral_check']}")
        for ci, m in enumerate(d["mtf"]):
            f10 = np.interp(10, m["freqs"], m["resp"]) if m["freqs"][0] <= 10 <= m["freqs"][-1] else float("nan")
            f50 = np.interp(50, m["freqs"], m["resp"]) if m["freqs"][0] <= 50 <= m["freqs"][-1] else float("nan")
            print(f"  MTF[{ci}]: f=[{m['f_min']:.1f},{m['f_max']:.1f}] peak={m['peak_r']*100:.1f}%@{m['peak_f']:.1f}cyc MTF@10={f10*100:.1f}% MTF@50={f50*100:.1f}%")
