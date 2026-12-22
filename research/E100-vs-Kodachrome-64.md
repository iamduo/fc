# Ektachrome E100 vs Kodachrome 64 · Investigation & Standards Audit

**Worktree:** `/Users/duo/Documents/ChatGPT/filmcomputer-e100-kodachrome` · **Branch:** `investigate/e100-kodachrome` (base `26139e5`) · **Date:** 22 December 2026 · **No released stock or renderer changes**

## Executive Verdict

1. **No wiring or routing bug.** Across Python, Mac Swift, iPad C++/Metal, and Android, `ektachrome100` (`reversal`) and `kodachrome64` load their separate registered profiles (`kodak_ektachrome_100` and `kodak_kodachrome_64`), and `research.stock_versions check` passes.
2. **Your instinct is right — they are suspiciously close.** Across all 60 development RAWs at 0 EV (effects off), E100 vs Kodachrome 64 has a median scene-median ΔE₀₀ of **1.74** (p95 **3.45**), with several real scenes visually indistinguishable (`n07`: 0.82 / 1.30; `p33`: 0.86 / 1.59; `p15`: 0.92 / 1.63). On the 24 ColorChecker patches (D55, 0 EV), E100 vs Kodachrome 64 is the **closest pair of all four slide stocks** (median **2.51**, max **5.75**). Across −1.5 to +3.0 EV on a neutral step wedge, their luminance (`L*`) matches to within **0.01–0.34 L\***.
3. **We are not up to our own standards on either stock** (compared to Portra 400 in [Materials.md](Materials.md) and CineStill 800T in [CineStill-800T.md](CineStill-800T.md)). Part of their midtone similarity is genuine Kodak daylight-reversal sensitometry, but **six specific gaps** in our slide pipeline collapse E100 and Kodachrome 64 further together — and actually **invert** Kodachrome 64's highlight warmth and grain relative to E100.

---

## 1. How Close Are E100 and Kodachrome 64 Today?

### 1.1 Controlled Benchmarks (Film Computer current `v2`)

| Comparison (D55, 0 EV, 24 ColorChecker patches) | Median ΔE₀₀ | Mean ΔE₀₀ | p95 ΔE₀₀ | Max ΔE₀₀ (patch) |
|---|---:|---:|---:|---:|
| **Ektachrome E100 vs Kodachrome 64** | **2.51** | **2.65** | **5.30** | **5.75 (cyan)** |
| Ektachrome E100 vs Provia 100F | 2.79 | 3.16 | 7.04 | 7.71 (red) |
| Ektachrome E100 vs Velvia 100 | 4.34 | 4.30 | 6.31 | 7.44 (blue) |
| Kodachrome 64 vs Provia 100F | 3.45 | 4.31 | 10.01 | 11.62 (moderate red) |
| Kodachrome 64 vs Velvia 100 | 5.17 | 5.28 | 9.35 | 9.64 (cyan) |
| Provia 100F vs Velvia 100 | 4.71 | 4.57 | 7.45 | 8.12 (blue) |

Notable D55 0 EV patch pairs (`K64 − E100`):
- **Red**: `35.02 / +52.07 / +32.63` vs `32.25 / +51.74 / +30.45` — only **2.47 ΔE₀₀**.
- **Yellow**: **0.43 ΔE₀₀**.
- **Light skin**: `Δa* = +3.99, Δb* = −3.87` (**5.42 ΔE₀₀**) — K64 shifts *pinker and less yellow* than E100 (see §3.1).
- **Neutral step wedge `L*`**: `−1 EV`: `30.42` vs `30.29` (`−0.13`); `0 EV`: `49.50` vs `49.50` (`0.00`); `+1 EV`: `69.10` vs `69.09` (`−0.01`); `+2 EV`: `86.20` vs `85.86` (`−0.34`).

### 1.2 Real Photographs (60 Development RAWs + Pinned Overview)

| Exposure / Mode (E100 vs Kodachrome 64) | Med(scene median ΔE₀₀) | Med(scene p95 ΔE₀₀) | Max p95 ΔE₀₀ | Med ΔL\* | Med Δb\* |
|---|---:|---:|---:|---:|---:|
| 60 RAWs, manual −2 EV (plain) | 1.58 | 3.25 | 4.48 | +0.97 | +1.22 |
| 60 RAWs, manual −1 EV (plain) | 1.67 | 3.36 | 4.51 | +0.93 | +1.22 |
| **60 RAWs, manual 0 EV (plain)** | **1.74** | **3.45** | **5.18** | **+0.35** | **+1.02** |
| 60 RAWs, manual +1 EV (plain) | 1.85 | 3.86 | 6.32 | +0.07 | +0.18 |
| 60 RAWs, manual +2 EV (plain) | 1.97 | 4.24 | 7.44 | −0.03 | **−0.82** |
| 60 RAWs, **Lab Tech ON** (plain) | 1.80 | 3.58 | — | +0.41 | +1.00 |
| Pinned photograph overview, 0 EV (plain) | 1.75 | 2.77 | — | +0.63 | +1.67 |

- Closest development RAWs at 0 EV: `n07` (med 0.82, p95 1.30), `p33` (0.86, 1.59), `p15` (0.92, 1.63), `p32` (1.05, 2.33), `p34` (1.15, 2.25).
- Lab Tech changes intervention status on only **5/60** scenes; median control diffs (`K64 − E100`) are `0.0000` EV / warmth / tint.
- Enabling the default Finish (`grain=1, halation=1, diffusion=1`, 36 mm) adds virtually no separation (`p02`: med ΔE₀₀ 1.80, high-frequency L\* RMS ratio K64/E100 = 0.983; `p17`: 3.26, ratio 0.993; `n07`: 0.83, ratio 1.006).

---

## 2. How Much Is Genuine Kodak Sensitometry?

Cross-checking against two independent implementations shows that **part** of the midtone proximity on static D55 patches is genuine to Kodak's own daylight-reversal curves:

| Renderer / Data Source (24 ColorChecker, D55, 0 EV) | Median ΔE₀₀ | Mean ΔE₀₀ | p95 ΔE₀₀ | Max ΔE₀₀ | +2 EV Neutral L\*, b\* (E100 vs K64) |
|---|---:|---:|---:|---:|---|
| **Film Computer (current `v2`)** | **2.51** | **2.65** | **5.30** | **5.75 (cyan)** | `86.2, +0.86` vs `85.9, −1.55` |
| Spektrafilm 0.3.3 (LUT mode, same JSONs) | 3.15 | 3.38 | 5.45 | 9.11 (cyan) | `80.2, +1.28` vs `77.2, +3.31` |
| Jan Lohse `spectral_film_lut` (`wb=1`, Dmin adapted) | 2.88 | 3.19 | 5.44 | 6.11 (orange) | `84.4, −5.3` vs `82.6, −3.9` |
| Jan Lohse `spectral_film_lut` (`wb=2`, midgray adapted) | 3.53 | 3.49 | 5.83 | 6.90 (cyan) | `79.6, +2.9` vs `80.2, +3.6` |
| Jan Lohse `spectral_film_lut` (`wb=0`, raw D50) | 4.41 | 4.29 | 6.41 | 7.27 (orange) | — |

Factor decomposition on Film Computer's D55 ColorChecker (`E100 → K64`):
- Direct spectral exposure vs RGB reconstruction: **2.57** vs **2.51** median ΔE₀₀ (RGB metamerism is *not* what collapses them on D55).
- Swapping only spectral sensitivities: **0.65** median ΔE₀₀ (0.80 direct spectral).
- Swapping only dye absorption + base: **2.51** median ΔE₀₀.
- Swapping only characteristic curves: **1.66** median ΔE₀₀.
- Removing 3-channel gray-forcing (scalar exposure shift only): median rises **2.51 → 3.15**, max **5.75 → 9.08** (light skin).

---

## 3. Standards Scorecard: Film Computer vs Established Project Standards

| Criterion | Project Standard (Portra 400 / CineStill 800T) | Ektachrome E100 (`v2`) | Kodachrome 64 (`v2`) | Status |
|---|---|---|---|---|
| **Status A densitometry RMSE** | Portra 0.019–0.052 D; 800T 0.0027 D | **0.071 / 0.038 / 0.097 D** (peak 0.153 D) | **0.096 / 0.064 / 0.117 D** (peak 0.222 D; Dmax & gamma order inverted) | **FAIL** |
| **Base density & viewing white** | Preserved through physical support | Base `0.097 D` divided out (`Lab 91.2, +1.8, −0.5`) | Base `0.177 D` warm tint (`Lab 85.5, −0.1, +2.71`) divided out → **highlights invert cool blue-magenta** | **FAIL** |
| **MTF / diffusion / adjacency RMSE** | Portra 0.008–0.013; 800T 0.003–0.023 | **0.226 / 0.190 / 0.147** (max +0.323; >2× too sharp at 40 c/mm) | **0.197** (max 0.283; **misses 121.5% K-14 edge peak**) | **FAIL** |
| **48 µm RMS granularity (default Grain 1.0)** | Scaled to published 48 µm RMS | **7.00** (published **8**) | **5.98** (published **10**; **15% finer than E100 — backwards**) | **FAIL** |
| **Halation physical basis** | Stock-specific (800T remjet-free TIR; Portra AHU) | Shared `(0.010, 0.002, 0.001)` at 58 µm | Identical to E100 (**ignores K64 carbon remjet backing**) | **FAIL** |
| **Interlayer interimage (DIR)** | Stock/process specific hypothesis | Shared symmetric `strength = 0.28` | Shared symmetric `strength = 0.28` (no E-6 vs K-14 distinction) | **GAP** |
| **Cross-platform parity (Mac/iPad/Android)** | Identical model & defaults | Verified identical | Verified identical (minor stale note in `README.md` L80; `FilterDataSheet.swift` falls back to E100) | **PASS (minor doc drift)** |

---

## 4. Detailed Root-Cause Findings

### 4.1 `sp.viewing(support.base)` + 3-Channel Gray-Forcing Erases Base Density and Inverts K64 Highlights
In `filmcomputer/material.py`:
- `sp.viewing(support.base)` divides out `10^(-base_density)` and chromatically adapts each stock's clear base to pure sRGB `(1, 1, 1)`.
- Kodachrome 64's base (`base_density = 0.167–0.200`, D50 Lab `(85.52, −0.07, +2.71)`) is ~0.08 D denser and distinctly warmer than E100's (`0.092–0.110`, Lab `(91.18, +1.80, −0.54)`).
- Dividing out `0.18 D` boosts K64 by +0.60 EV (vs +0.32 EV on E100), forcing `_solve()` to shove K64 down to `offsets = [-0.1483, -0.1465, -0.1992]`. That shifts K64 onto a curve region whose neutral `L*` accidentally overlaps E100 (`85.86` vs `86.20` at +2 EV, vs `77.2–78.0` vs `80.2–81.5` on a true D50 lightbox).
- Adapting out K64's warm `+2.71 b*` base injects an artificial blue viewing gain, which `_solve()` cancels at 18% gray via a **−0.0527 log10 (−0.175 EV) blue-only exposure offset**. In highlights (`+1` to `+2 EV`), where Yellow dye fades toward zero, the artificial blue-magenta gain stays exposed: K64 highlights flip to **`a* = +0.85, b* = −1.55`** (cool pink-blue, the opposite of Spektrafilm's `b* = +3.31` and real Kodachrome), while shadows absorb extra Yellow (`b* = +2.07`) and light skin shifts `−3.87 b*` cooler than E100.
- **Counterfactual check:** Preserving `base_density` under a pure D50 lightbox (`sp.viewing(0)`) immediately restores `+2 EV` highlight separation (`E100 L* 81.5` vs `K64 L* 78.0`), keeps `K64` highlights warm (`b* = +0.8` with 3-vec gray anchor), and moves `offsets` back near zero (`−0.009` / `−0.008`).

### 4.2 Unverified Sensitometry (`check_material.py` Never Covered Slides)
Against Jan Lohse's independent digitizations of Kodak E100D (2018) and Kodak E-55 (Kodachrome 64):
- **Kodachrome 64 (`kodak_kodachrome_64.json`):** Status A RMSE `[0.096, 0.064, 0.117] D`, peak `0.222 D`.
  - **Dmax inverted:** E-55 datasheet is `R = 3.676 > G = 3.445 > B = 3.313` (`R − B = +0.363 D`); our model gives `R = 3.526, G = 3.300, B = 3.523` (Blue +0.21 D too high, Red −0.15 D too low).
  - **Midtone gamma inverted:** E-55 around `D = 1.0` is `R = 1.587 > G = 1.547 > B = 1.453`; our model gives `R = 1.498, G = 1.471, B = 1.541` (Blue steepest).
  - **Blue spectral sensitivity < 415 nm** in `kodak_kodachrome_64.json` diverges by up to **1.17 decades (15×)** from E-55 (`405 nm`: rel `−0.32` vs `−1.50`).
  - `_clean()` flat-extends 26 NaN dye bands on K64 (`380–420 nm` stuck at `Y = 1.030, M = 0.304`; `700–780 nm` stuck at `C = 0.656`).
- **Ektachrome E100 (`kodak_ektachrome_100.json`):** Status A RMSE `[0.071, 0.038, 0.097] D`, peak `0.153 D`, green midtone gamma `1.480` vs `1.612` (`−0.131`), shadow `B − G` error up to `+0.19 D`.
- **Feasibility:** Direct Beer–Lambert Status A inversion of the digitized Kodak E100D and E-55 curves achieves **<0.0008 D RMSE** (matching CineStill 800T's 0.0027 D standard).

### 4.3 Shared Provisional MTF / Diffusion / Adjacency
All four slides share `optics.PROPERTIES['reversal']`:
- **E100 current MTF RMSE:** `[0.226, 0.190, 0.147]` (predicts `0.626` Red MTF at 40 c/mm vs Kodak E100D `0.304`).
- **K64 current MTF RMSE:** `0.197` (predicts flat `0.96–0.98` at 10 c/mm vs Kodak E-55's iconic **1.215** K-14 adjacency edge-enhancement peak).
- **Feasibility:** Our existing `optics.Optics` model fits E100D to **RMSE `[0.028, 0.029, 0.025]`** (`core = (5.13, 3.09, 3.06)`, `tail = (50.67, 8.97, 9.84)`, `frac = (0.504, 0.404, 0.255)`, `gain = (0.574, 0, 0)`, `inh = 43.9 µm`) and Kodachrome 64 to **RMSE `0.015`** (`core = 3.62`, `tail = 7.33`, `frac = 0.578`, `gain = 0.306`, `inh = 48.1 µm`, hitting **1.195 at 10 c/mm** and **0.455 at 40 c/mm**).

### 4.4 Default Grain Is Backwards (E100 Grainier Than Kodachrome 64)
At the current default `Grain = 1.0` (`stock_grain = False`, 3 µm pitch, 4,096 apertures, seed 141):
- **E100 default `v2`:** simulated 48 µm RMS = **7.00** (Kodak E-4000 published: **8**; `--stock-grain`: **8.13**).
- **Kodachrome 64 default `v2`:** simulated 48 µm RMS = **5.98** (Kodak E-55 published: **10**; `--stock-grain`: **10.16**).
Because the per-stock scale factors in `filmcomputer/grain_v2.py` remain opt-in, default Kodachrome 64 renders **15% less grainy than E100** instead of **25% grainier**. Both also share unmeasured `grain_um = 2.6 µm`, `correlation = 0.64`, and symmetric `√(4p(1−p))` density dependence.

### 4.5 Shared Halation Ignores Kodachrome 64's Remjet Backing
Kodachrome 64 had an opaque carbon remjet anti-halation backing removed in the first K-14 alkaline bath, suppressing backing halation nearly to zero. Both stocks currently share `return_fraction = (0.010, 0.002, 0.0010)` at `58 µm` (producing `6.98` red halo on K64 vs `6.63` on E100 in [Stock-texture.md](Stock-texture.md)). Note that Spektrafilm's `kodak_kodachrome_64.json` also mislabels `"antihalation": "weak"`.

### 4.6 Shared Symmetric Interlayer Interimage (`strength = 0.28`)
All four slides share the identical symmetric scalar `strength = 0.28` in `material.py`. Real E-6 Ektachrome E100 (incorporated DIR/DIAR couplers) and K-14 Kodachrome 64 (non-substantive sequential color development) have distinct asymmetric interimage matrices that drive much of Kodachrome's deep reds, warm skin separation, and restrained greens vs E100's clean neutral palette.

---

## 5. Recommended Next Steps (Staged Candidates, Preserving `v1`/`v2` Replay)

Following [AGENTS.md](../AGENTS.md) and [Film-Computer-Strategy.md](../Film-Computer-Strategy.md), keep `ektachrome100-v2` and `kodachrome64-v2` frozen for replay and evaluate candidate `v3` revisions privately in this worktree with private visual log runs:

1. **Optics & Grain (`optics.py` / `stocks.py`, highest visual/standards payoff per risk):**
   - Fit stock-specific MTF & adjacency to Kodak E-4000 / E100D and Kodak E-55 (restoring K64's 121.5% K-14 edge enhancement and E100's realistic high-frequency rolloff).
   - Set Kodachrome 64 backing halation to remjet-suppressed levels (~0.001 red vs E100 AHU).
   - Promote calibrated 48 µm RMS granularity (`8` vs `10`) to default for new `v3` revisions (fixing the backwards 7.00 vs 5.98 ordering).
2. **Viewing Base & Slide Gray Anchor (`material.py` / `stocks.py`):**
   - Preserve physical `base_density` under the D50 lightbox instead of dividing it out via `sp.viewing(base)` (stops K64's `-0.175 EV` blue offset and cool blue-magenta highlight inversion, and restores real Dmin highlight separation).
3. **Sensitometry & Interimage (requires careful visual + archive evaluation):**
   - Invert Kodak E-4000 (E100) and Kodak E-55 (Kodachrome 64) Status A curves via Beer–Lambert densitometry (`<0.005 D` RMSE, restoring K64's true `R > G > B` Dmax and gamma order) and add slide sensitometry + MTF checks to `research/check_material.py`.
   - Evaluate stock-specific asymmetric interimage hypotheses (`E-6` vs `K-14`) separately on the pinned photograph and 60-RAW slide sweep before any promotion.

---

## 6. Full-Stack Remediation (`ektachrome100-v3` & `kodachrome64-v3`)

Implemented in [`filmcomputer/slides.py`](../filmcomputer/slides.py) without modifying any frozen core module (`material.py`, `spectra.py`, `optics.py`, `fast.py`, `fast_kernel.cpp`, `grain_sampling.py`, `grain_v2.py`, `halation.py`, `stocks.py`, `balance.py`). All six other stocks (`portra400-endura-v2`, `cinestill800t-v5`, `provia100f-v2`, `velvia100-v2`, `original01-v2`, `neutral-v1`) and all prior `v1` / `v2` / `v2-grain-experiment-1` register entries retain bit-identical hashes.

### 6.1 Summary of `v3` Calibration Parameters & Verified Metrics

| Metric | Ektachrome E100 `v2` | **Ektachrome E100 `v3`** | Kodachrome 64 `v2` | **Kodachrome 64 `v3`** |
|---|---|---|---|---|
| **Sensitometry** | `kodak_ektachrome_100` (E-4000) | `kodak_ektachrome_100` (E-4000 retained; cine 5294 rejected for shadow R/G crossover) | Spektrafilm curve (`0.096 / 0.064 / 0.117 D` RMSE) | **21-knot Beer–Lambert Status A inversion of Kodak E-55** (`0.0015 / 0.0016 / 0.0023 D` held-out RMSE, peak `<0.010 D`) |
| **Spectral edges** | Clean | Clean | 26 flat-clamped dye NaNs; flat UV blue `<415 nm` | Smooth exponential dye-tail decay; Kodak E-55 UV blue rolloff `<415 nm` (`>2` decades drop) |
| **D50 Lightbox Viewing** | Per-stock base divided out | Shared physical D50 lightbox (`gain = 1 / Y_clear_E100 = 1.267847`), clear base `L* = 100.0` | Per-stock base divided out (cool blue-magenta highlight inversion) | Shared physical D50 lightbox (`gain = 1.267847`), preserving warmer denser K-14 acetate base (`L* = 93.9, a* = -0.1, b* = +2.9`) |
| **MTF / Adjacency** | Shared provisional (`[0.226, 0.190, 0.147]` RMSE) | Fitted to Kodak E100D/E-4000 (`scatter = (4.89, 3.04, 2.59)`, `tail = (25.00, 8.45, 7.01)`, `frac = (0.255, 0.430, 0.394)`, `inh = 0`; **held-out RMSE `[0.0248, 0.0277, 0.0161]`**) | Shared provisional (`0.197` RMSE, flat `0.96–0.98` at 10 c/mm) | Fitted to Kodak E-55 (`scatter = 3.73`, `tail = 7.60`, `frac = 0.551`, `inh = 0.318 @ 43.6 µm`; **held-out RMSE `[0.0101, 0.0098, 0.0093]`**, `8 c/mm = 1.210` vs sheet `1.215`) |
| **Backing Halation** | `(0.010, 0.002, 0.001)` @ `58 µm` | `(0.010, 0.002, 0.001)` @ `58 µm` (AHU) | `(0.010, 0.002, 0.001)` @ `58 µm` (wrong) | **`(0.0012, 0.0003, 0.0001)` @ `58 µm` (remjet-suppressed, >8× lower)** |
| **48 µm RMS Granularity (`Grain = 1.0`)** | `7.00` (uncalibrated) | **`8.02` @ 2 µm / `7.93` @ 6 µm** (`concentration_rms = 0.02993`, `−1.15%` drift; target **8**) | `5.98` (backwards: finer than E100!) | **`10.05` @ 2 µm / `9.93` @ 6 µm** (`concentration_rms = 0.04427`, `−1.13%` drift; target **10**) |
| **Edge Step @ 6 µm** | `9.8 µm` width, `0.2%` overshoot | `16.5 µm` width, `0.0%` overshoot | `9.6 µm` width, `0.2%` overshoot | **`11.9 µm` width, `10.5%` K-14 Eberhard crispness** |

### 6.2 Real-World Separation & Cross-Platform Verification
- **60 Development RAWs (`plain`, E100 vs K64):**
  - Overall per-scene median `ΔE2000` rose from `1.70` (max `3.21`) to **`2.13` (p90 `2.62`, max `4.63`)**.
  - Across all 58 scenes with highlights (`L* > 70`), the highlight `b*` delta (`K64 − E100`) flipped from **`−1.72` (inverted cool)** to **`+2.05` (warm)** alongside **`−2.32 dL*`** denser Kodachrome highlight character.
- **Cross-Platform Parity:** Identical `v3` tables and optics ship across Python reference, compiled C++, Mac Metal (`max |CPU − Metal| < 1e-6`), iPad C++/Metal (`.fcp` schema `0x46435008` unchanged), and Android C++. `FilterDataSheet` adds native Kodachrome 64 (`K-14`) spectral sensitivity and 7-filter D55 layer EV shifts. **Stock grain · Experimental** is hidden on E100 and K64 across Mac, iPad, and Android while remaining active for Provia 100F and Velvia 100.
- **Deferred Scope:** Stock-specific asymmetric interimage matrices (`E-6` vs `K-14`) remain deferred for future evidence-backed study; physical photographic validation remains deferred under Nice to have in [Film-Computer-Strategy.md](../Film-Computer-Strategy.md).
