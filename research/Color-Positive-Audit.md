# Color Positive Films · Technical Audit & Main-Core Promotion

**Branch:** `audit/color-positive-films` · **Base:** `main` (`2c169f1`) · **Date:** 29 December 2026
**Scope:** All **12** color positive stocks in Film Computer, **excluding Kodak Ektachrome E100 (`reversal`)** per request (E100 is audited separately in [Independent-E100-R17.md](Independent-E100-R17.md) and [spec/v1](../spec/v1/README.md)):
- **Released Reversal (3):** `provia100f`, `velvia100`, `kodachrome64`
- **Promoted from Under Review → Main Reversal Core (7):** `velvia50`, `astia100f`, `provia400x`, `t64`, `e100vs`, `kodachrome25`, `kodachrome200` *(E100VS is included as one of the 7 Under Review reversal stocks promoted into the main core)*
- **Other Color Positive (2):** `fp100c` (peel-apart instant dye-diffusion positive print), `original` (Original 01 authored positive)

**Hash & look stability:** All **51/51** registered stock and renderer SHA-256 hashes in [filmcomputer/stock_versions.json](../filmcomputer/stock_versions.json) remain **bit-identical**. All 7 Under Review reversal stocks are promoted into the main Reversal core across Python, Mac, Field, iPad, and Android without shifting saved iPad/Android catalog indices or breaking existing `.film.json` recipes, and all zero-hash-drift cross-platform UI/wiring bugs discovered during the audit are fixed. Calibration-changing stock revisions remain documented below as a prioritized remediation roadmap pending visual review and private visual log comparison per [AGENTS.md](../AGENTS.md#film-stock-changes).

---

## Executive Severity-Ranked Findings

### Calibration & Physics Findings (Preserved Unchanged Pending Revision Review)

| Sev | ID | Stock(s) | Defect / Finding | Quantitative Impact & Root Cause |
|---|---|---|---|---|
| **P0** | **C1** | `provia100f`, `velvia100`, `kodachrome64` | **Shared fallback `optics.PROPERTIES['reversal']`, uncalibrated grain (8 rank inversions), and Spektrafilm NaN flat-clamped dye tails** | All 3 released slides share provisional `reversal` optics (`conc_rms = 0.035, grain_um = 2.60`, unscaled unless opt-in `stock_grain=True`). At default `Grain = 1.0`, **`kodachrome64` (spec 10) renders finest of all 10 slides at 5.80 RMS (−42.0%)**, `velvia100` (spec 8) renders **6.08 (−23.9%)**, and `provia100f` (spec 8) renders **7.04 (−12.0%; 7.23 @ 1+Dmin, −9.6%)**, creating **8 pairwise grain hierarchy inversions** (breaking `K25 < K64 < K200`). Fallback MTF misses published curves badly: **`provia100f` RMSE = 0.161–0.177** (no 117% peak, +21 pts too sharp at 53 lp/mm), **`kodachrome64` RMSE = 0.182–0.214** (no 113–122% peak, +28.6 pts too sharp at 50 lp/mm). Raw Spektrafilm JSONs contain **14–26 NaN dye bands/ch** flat-clamped by `material._clean()`, `velvia100` has a **negative yellow dye (`−0.0001`)** and dark base degrading Wolf Faust N-series OD-NNLS from `0.58 → 2.86 ΔE00`, and `kodachrome64` has **inverted Dmax (`B 3.571 > R 3.554 > G 3.321` vs Kodak E-88 `RGB`)**, `0.095 D` Status A RMSE, and flat UV blue `< 415 nm`. |
| **P0** | **C2** | `fp100c` | **Zero base density (`−0.10 D` Status A bias), severe `+4.9 a*` magenta shadow crossover, verbatim Velvia 50 MTF copy, and unphysical backing halation** | `emulsions.py:169` hardcodes `base = 0` (`D50 Y = 100.0%`) while subtracting `cmin = [0.1126, 0.1016, 0.0888]`, leaving a systematic **`[−0.114, −0.103, −0.089] D`** Status A bias (`RMSE = 0.068–0.114 D`). Neutral shadows swing strongly magenta (**`−1 EV: a* = +4.25`**, **`−2 EV: +4.89`**, **`−3 EV: +5.79`**). Upstream `spectral_film_lut/fuji_fp100c.py` copied `fuji_velvia_50.py`'s MTF **byte-for-byte** (`121.86%` peak), so `_OPTICS['fp100c']` gives a peel-apart instant print **11.56% Eberhard edge overshoot** and **9.45 µm** 10–90% edge width (sharper than Astia 100F, Provia 100F, Velvia 100, and E100VS). Backing return `(0.008, 0.002, 0.001)` @ `48 µm` emits a `6.39` red halo (stronger than Astia/E100VS/Velvia!) despite opaque light-tight negative + opaque white receiver support. |
| **P0** | **C3** | `kodachrome64`, `kodachrome25`, `kodachrome200` | **K-14 carbon-remjet films hardcoded with E-6 AHU backing halation** | All 3 K-14 Kodachromes use `(0.010, 0.002, 0.001)` @ `58 µm` (`kodachrome64` via `reversal` fallback; `kodachrome25`/`kodachrome200` hardcoded in `research/slides/build_data.py:264`), ignoring K-14's opaque carbon-black remjet layer and emitting strong red halos (`6.98 / 4.36 / 5.26 × 10⁻⁵` in Lab Scan). |
| **P0** | **C4** | `astia100f`, `provia400x` | **Stuck highlight tail never clears to base (`+4 EV` Lab Scan cyan-blue ceiling)** | In `slide_stocks.py:107–110`, Fujifilm's plotted `Dmin = 0.129 / 0.137` sits above Wolf Faust N-series `base_sa = [0.1046, 0.1161, 0.1381]` in R/G, so `conc[-4:]` plateaus flat (`R = 0.02282, G = 0.00985, B = 0.0` on `astia100f`), producing a finite-difference slope `sl_hi = −0.00145` and an e-folding length of **15.70 log₁₀ H (52 stops!)**. Lab Scan `+4 EV` caps at **`L* = 97.0, b* = −2.69`** (`astia100f`) and **`L* = 97.1, a* = −0.58, b* = −2.64`** (`provia400x`) instead of `L* = 100.0` neutral white, and in Lightbox cancels the clear-base tint at `+4 EV`. |
| **P0** | **C5** | `velvia50` | **Synthetic dye-sum clear base (`71.65% Y`, `−8%` Wolf Faust mismatch), `−12.7%` under-calibrated grain, `+0.098 R−G` orange-shifted yellow, and muted chroma (`C* = 42.32`)** | `review.py:389–400` synthesizes `base = bc @ dyes` (`Y = 71.65%, a* = +1.48`, missing UV absorption: `0.149 D` vs `1.63 D` @ 380 nm). On Wolf Faust `F040218`/`F080601`, Velvia 50's **dyes** are excellent (`GS0Base` OD-NNLS **`0.56 ΔE00`**, SpecLSQ **`0.65`**, GS **`0.90–0.95`**), but its dark synthetic base degrades `ownBase` to SpecLSQ **`3.61–4.01`**, OD-NNLS **`2.37`**, StatA p95 **`5.63–6.04`** (`ΔY = −7.6% to −8.2%`). Heuristic grain scaling gives **7.86 RMS** (Gross 1.0 IllA) vs spec **9** (**−12.7%**; stays inverted below calibrated `velvia100` `8.13`). `offsets R−G = +0.0977` (+0.32 EV) pushes Yellow to **`a* = +7.6, h = 83.8°`** (orange vs Velvia 100 `−4.4, 93.3°`), while `strength = 0.28` + `γ = 1.48` yields **`Mean C* = 42.32`** (below `provia400x` `46.68`, `e100vs` `45.90`, `fp100c` `44.16`, and 10 pts below `velvia100` `52.54`). |
| **P1** | **C6** | `kodachrome25` | **Sharp highlight knee kink (`Max\|d²D/dx²\| = 41.44` @ `x = +0.98`, B ch) & `+3 EV` magenta/warm spike** | Kodak E-88 K25 plotted curves end at `x_rel = +0.972` while sloping steeply (`sl_hi = [−0.607, −0.576, −0.510]`) with asymmetric residual `conc[-1] = [0.0594, 0.0359, 0.0115]`, snapping Blue to zero in `0.07 EV` (`Max|d²D| = 41.44`, 4–10× every other stock) and causing a `+3 EV` spike (**`a* = +2.30`** Lab Scan; **`a* = +2.06, b* = +2.43`** Lightbox). |
| **P1** | **C7** | `e100vs` | **`build_data.py::replay_mtf_rmse` skips `_density` & Status A readout → 2.0×–4.3× MTF error, 80 lp/mm Red phase inversion (`−0.5%`), and `30.17%` R−B edge lag** | `build_data.py:224–239` applies `optics._adjacency` to linear exposure instead of developed density. On 3-channel `e100vs` (`scatter = (3.76, 2.76, 0.80)`, `strength = 0.50`), differential R/G/B scatter creates high-frequency `h − mean(h)` amplified by `strength = 0.50`: actual Status A MTF RMSE is **`0.0293`** (2.03× reported `0.0144`), dye-concentration RMSE is **`0.0612`** (4.3×), Red concentration inverts to **`−0.5%`** at 80 lp/mm (Status A Red `2.8%` vs `9.4%` target), and a 4-stop neutral edge exhibits **`30.17%` R−B chromatic lag**. |
| **P1** | **C8** | `t64` + `filters.py` `85B` | **`filters.py` `85B` overshoots `+41 mired` (`2825 K`, `Duv = −0.00413`, `Y_loss = −0.85 EV`) → `t64 + 85B` is `−0.33 EV` dark AND `+4.85 a*, +5.09 b*` warm-magenta** | `D55 × filters.transmission('85B', False)` produces `2825.0 K` (`Δmired = +172.2`) instead of Wratten 85B's `+131 mired / 3200 K / −0.67 EV`. Adding `+0.333 EV` restores luminance (`+0.11 EV`) but worsens the warm-magenta cast (`a* = +4.99, b* = +5.77` LS; `+4.44, +6.51` LB). Note: `filters.py` is shared across all 39 stocks and hashed into `filters.fingerprint()`. |
| **P1** | **C9** | All 12 stocks (`original`, `kodachrome200` on 45–61 MP 35 mm!) | **`grain_v2.kernel` Nyquist-ringing tail inflates tap radius past Metal's `r <= 24` cap → silent CPU fallbacks** | `grain_v2.py:43` retains taps down to `1e-7 * taps[0]`. Near `grain_um / pitch ≈ 0.8–1.4`, negligible Nyquist ringing (`< 3e-10` total energy past `r = 12`) inflates `radius` to **26–29**, triggering `OverflowError` in `metal.py:219` and falling back to CPU on `original` (`r = 26` @ 45 MP 35 mm, `r = 29` @ 61 MP) and `kodachrome200` (`r = 26` @ 61 MP), plus 6–8 of 12 stocks at `2.0–2.5 µm`. |
| **P2** | **C10** | `provia400x ↔ e100vs`, `astia100f ↔ kodachrome25`, `velvia50`/`fp100c`, `Archival-slides.md` | **Tight ColorChecker clustering; `emulsions._interp_log_sensitivity` `sl_hi` sign bug; optimizer bound hits; Fuji `+1.0` density ambiguity** | `provia400x ↔ e100vs` has `2.09` med / `3.75` max ΔE00 (LS) and `2.51` med / `3.60` max (LB); `astia100f ↔ kodachrome25` has `1.67` med (LB). `emulsions.py:117` reverses the right-edge slope sign (`sl_hi` always clamps to `0.08`; impact `<= 0.0002 ΔE00`). `astia100f`/`provia400x`/`t64` hit `inhibition_um = 80.0 µm` bound. Fuji `"Sample Density: +1.0"` vs Gross `1.0` shifts RMS by `+2.7%–4.6%`. |
| **P3** | **C11** | `velvia100`, `velvia50`, `kodachrome25` | **`81³` 3D viewing LUT trilinear highlight error amplified by Scan M3 (`Ref vs C++/Metal` up to `4.11e-3`)** | `C++ ↔ Metal` parity is exact (`<= 4.11e-6` max across all 12 stocks), and exact spectral `preview.detail` matches Reference to `<= 3.2e-6` on slides; `1.45e-3–4.11e-3` max diffs occur only in bright saturated highlights from `81³` `log2(XYZ)` interpolation. |

### Cross-Platform Promotion & UI/Wiring Defects (Fixed in This Branch — Zero Hash Drift)

| Sev | ID | Platform / File | Bug Found & Resolution Applied |
|---|---|---|---|
| **P0** | **W1** | Android `DarkroomSheets.kt:444` | **Fixed.** `Stock grain · Experimental` toggle was exposed for all slides (`stock.slide && edit.virtual == null`), missing `&& stock.grainModel != null`. On all 7 custom/promoted slides (`grainModel == null`), enabling it silently forced `areaScale = 0.0` (point grain) while retaining the area-grain model hash and writing inconsistent `.film.json` recipes. Now guarded by `stock.grainModel != null`. |
| **P0** | **W2** | Python `catalog.py`, `preview.py`, `types.py`, `PadChecks.swift` | **Fixed.** Six promotion traps prevented safely moving the 7 Under Review slides to main core: `catalog.py` conflated UI `is_review()` with `review.py` dispatch (`velvia50`), `is_custom()` depended on `UNDER_REVIEW_SET`, `balance_exposure()` would fall back to D55 on `t64` once promoted, `preview.py:64` routed `81C` via `is_review()` instead of `is_custom()`, 6 legacy-4-slide tests/scripts assumed `RELEASED_SLIDES` only held the 4 `material.py` slides (now split cleanly into `LEGACY_SLIDES` vs `RELEASED_SLIDES`), and `PadChecks.swift:457` used `isUnderReview` instead of `grainModel == nil` for `-v2-lightbox` revision expectations. |
| **P1** | **W3** | Apple `FilterDataSheet.swift` | **Fixed.** `"t64"` was routed to `.cinestill800t` (showing C-41 negative / Endura / 500T curves!), and Kodachrome / FP-100C fell back to E-6 Ektachrome 100. Added exact Python-derived 400–700 nm sensitivity curves and 7-filter D55 EV shifts for **Fujichrome T64** (`E-6`, `3200 K`, `D50 lightbox`), **Kodachrome 64** (`K-14`, `D55`, `D50 lightbox`), and **FP-100C** (`Instant`, `D55`, `Instant peel-apart print`). |
| **P1** | **W4** | Apple `OpticalInstrument.swift`, `Workspace.swift`, `Deck.swift` & Android `OpticalInstrument.kt`, `DevelopScreen.kt` | **Fixed.** Rebate badges mislabeled `provia400x` (`100F` → `400X`), `kodachrome200` (`64` → `200`), `t64` (`D50 / 64` → `3200K / 64T`), `astia100f` (`100` → `100F`), `e100vs` (`100` → `100VS`), `fp100c` (`C-41 / 100` → `INST / 100C`), and Android `original` (`ORIG` → `POS · D50 · 01`). Sensitometer reticles hardcoded `"E-6 D-LOG H"` / `"E-6 POSITIVE"` on K-14 Kodachromes (now `"K-14 D-LOG H"` / `"K-14 POSITIVE"`) and drew inverted negative curves on `fp100c` & `original` (now positive `"POS D-LOG H"`). Added tungsten `t64` & positive sensitivity peaks to `SpectralSensitivityCard`. |
| **P2** | **W5** | Android `DarkroomSheets.kt:247`, Apple `StockLab.swift:394`, iPad `Session.swift:143`, `Archival-slides.md:57` | **Fixed.** Android stock switch no longer wipes `oneLight` when switching to `t64`; `StockLab.swift` provenance copy accurately reflects Spektrafilm, `spectral_film_lut`, and manufacturer vector PDFs; iPad `Session.swift` returns `"Direct positive"` instead of `"D50 lightbox"` for `original`; `Archival-slides.md` accurately states isotropic `(R=G=B)` MTF fitting for single-channel archival slides. *(Documented intentional platform differences remaining on Android: `lab_scan` default slide view, no `StockVersions` picker UI, and 3-λ filter EV approximation in `SpectralFiltersUi.kt`.)* |

---

## Per-Stock Standards Scorecard (12 Color Positive Stocks)

| Stock | Status | Spectral / UV | Dye & Clear Base (WF) | Status A Sensitometry | Neutral Wedge (`−2..+4 EV`) | MTF / Edge | Backing Halation | 48 µm RMS (`Grain=1`) | Ref↔C++↔Metal Parity |
|---|---|---|---|---|---|---|---|---|---|
| **`provia100f`** | Core (Legacy) | PASS (minor peak shift) | GAP (14 NaNs/ch; WF F `0.69`) | GAP (`0.038 D` vs Jan) | PASS | **FAIL** (fallback `0.161` RMSE) | PASS (E-6 AHU) | **FAIL** (`7.04`/`7.23` vs `8`) | PASS (`3.5e-4` / `8.3e-7`) |
| **`velvia100`** | Core (Legacy) | PASS | **FAIL** (19 NaNs, `Y=−.0001`, WF N `2.86` ownBase) | GAP (no local Ref curve) | PASS (steep `L*=8.4` @ −2) | **FAIL** (fallback; no local MTF) | PASS (E-6 AHU) | **FAIL** (`6.08` vs `8`, −24%) | GAP (Scan M3 `4.11e-3` LUT) |
| **`kodachrome64`** | Core (Legacy) | **FAIL** (flat UV B `<415 nm`) | **FAIL** (26 NaNs/ch, `Y@380=1.03`) | **FAIL** (`0.095 D`, Dmax `BRG`) | GAP (`−2 EV b*=+2.07`) | **FAIL** (fallback `0.182–0.214`) | **FAIL** (E-6 AHU, no remjet) | **FAIL** (`5.80` vs `10`, −42%) | PASS (`5.6e-4` / `7.2e-7`) |
| **`velvia50`** | **Promoted → Core** | PASS (`sl_hi` bug 0 ΔE) | **FAIL** (synth base `71.7% Y`, WF F `3.61` vs `0.65` GS0) | PASS (`0.005 D`; tiny toe upturn) | GAP (`−2 EV b*=−2.26`; orange Yellow) | PASS (`0.010` RMSE, 122% peak) | PASS (E-6 AHU) | **FAIL** (`7.86` vs `9`, −12.7%) | GAP (Scan M3 `2.13e-3` LUT) |
| **`astia100f`** | **Promoted → Core** | PASS | PASS (WF N `0.44` StatA / `0.47` OD) | PASS (`0.0003 D`) | **FAIL** (`+4 EV L*=97.0, b*=−2.69`; `−2 a*=−3.03`) | PASS (`0.020` RMSE) | PASS (E-6 AHU) | PASS (`6.97` vs `7`) | PASS (`6.7e-4` / `8.9e-7`) |
| **`provia400x`** | **Promoted → Core** | PASS | PASS (WF N `0.40–0.70` StatA) | PASS (`0.0002 D`) | **FAIL** (`+4 EV L*=97.1, b*=−2.64`; LB `+2 b*=+2.51`) | PASS (`0.010` RMSE) | PASS (E-6 AHU) | PASS (`11.02` vs `11`) | PASS (`6.6e-4` / `7.2e-7`) |
| **`t64`** | **Promoted → Core** | PASS (+0.80 log 3200K B) | PASS (WF N `0.40–0.71` StatA) | PASS (`0.0003 D`) | GAP (3200K clean; `85B` cast from `filters.py`) | PASS (`0.0068` RMSE) | PASS (E-6 AHU) | PASS (`6.97` vs `7`) | PASS (`8.4e-4` / `7.8e-7`) |
| **`e100vs`** | **Promoted → Core** | PASS | PASS (WF E `0.37–0.42` StatA) | PASS (`0.0000 D`) | PASS (`|a*|,|b*| <= 1.43`) | **FAIL** (full SA `0.0293`; −0.5% R @ 80 lp/mm; 30% lag) | PASS (E-6 AHU) | PASS (`11.06` vs `11`) | PASS (`5.0e-4` / `7.8e-7`) |
| **`kodachrome25`** | **Promoted → Core** | PASS (E-88 K64 UV rolloff) | GAP (scaled K64 base; no K-14 WF) | PASS (`0.0000 D`) | **FAIL** (`Max\|d²D\|=41.4` @ +0.98; `+3 a*=+2.30`) | PASS (`0.012` RMSE, 122% peak) | **FAIL** (E-6 AHU, no remjet) | PASS (`8.96` vs `9`) | GAP (Scan M3 `2.23e-3` LUT) |
| **`kodachrome200`** | **Promoted → Core** | PASS (E-88 K64 UV rolloff) | GAP (scaled K64 base; no K-14 WF) | PASS (`0.0000 D`) | GAP (`+1..+3 EV b*=−2.1`) | GAP (Kodak dup K64 curve `0.009`) | **FAIL** (E-6 AHU, no remjet) | PASS (`16.08` vs `16`; `r=26` @ 61MP) | PASS (`4.6e-4` / `7.2e-7`) |
| **`fp100c`** | Core (Instant) | PASS (`sl_hi` bug ≤.0002 ΔE) | **FAIL** (`base = 0`, `100% Y`) | **FAIL** (`−0.10 D` bias, `0.068–0.114 D`) | **FAIL** (`−1..−3 EV a*=+4.25..+5.79`) | **FAIL** (copied Velvia 50 MTF!) | **FAIL** (opaque support has `6.39` red halo) | GAP (uncalibrated `7.99`; drops 0.53× @ D=2) | PASS (`2.3e-4` / `8.3e-7`) |
| **`original`** | Core (Authored) | GAP (IR R tail `13.1%` @ 700 nm) | PASS (authored `base = 0`) | PASS (authored) | PASS (intentional cool shadow / warm shoulder) | PASS (authored) | PASS (authored wide halo) | GAP (`12.93`; `r=26–29` @ 45–61MP) | PASS (`7.9e-4` / `6.0e-7`) |

---

## Section 1 · Spectral Sensitivity & Raw Profile Provenance

| Stock | Peak nm (R/G/B) | Usable `>1%` Domain (R / G / B) | `B@380/pk` | `R@700/pk` | Raw JSON Dye NaNs (C/M/Y) | Notes |
|---|---:|---|---:|---:|---|---|
| `provia100f` | 645 / 550 / 460 | 555–675 / 455–605 / 390–505 | 0.0024 | 0.0001 | **14 / 14 / 14** (`380, 720–780 nm`) | Flat-clamped `C@780 = 0.680`; D55 overlap vs Jan `96.3/99.0/98.7%` |
| `velvia100` | 645 / 550 / 445 | 540–695 / 480–605 / 395–525 | 0.0013 | 0.0055 | **19 / 18 / 19** (`380–395, 710–780 nm`) | Flat `C@780 = 0.550`, `Y@380 = 0.736`; **negative `Y = −0.0001`** |
| `kodachrome64` | 650 / 555 / 425 | 560–685 / 440–595 / 380–515 | **0.1939** | 0.0025 | **26 / 26 / 26** (`380–420, 700–780 nm`) | Flat `Y@380 = 1.030`, `C@780 = 0.656`; Blue `<415 nm` diverges `1.12 log` vs Jan |
| `velvia50` | 650 / 550 / 450 | 575–700 / 480–600 / 380–500 | 0.0354 | 0.0134 | 0 (`spectral_film_lut`) | Broad UV-blue plateau (`0.746` @ 400 nm); `emulsions.py:117` `sl_hi` sign bug clamps to `0.08` (`0.0000 ΔE00`) |
| `astia100f` | 645 / 550 / 445 | 550–685 / 475–605 / 395–525 | 0.0024 | 0.0018 | 0 (vector PDF) | Matches `extracted_raw.json` within `5e-5` |
| `provia400x` | 640 / 545 / 445 | 545–695 / 470–590 / 390–500 | 0.0013 | 0.0040 | 0 (vector PDF) | Matches `extracted_raw.json` within `5e-5` |
| `t64` | 640 / 545 / 440 | 555–675 / 480–600 / 390–515 | 0.0038 | 0.0004 | 0 (vector PDF) | `+0.80 log` blue tungsten sensitization |
| `e100vs` | 645 / 550 / 425 | 565–675 / 460–595 / 380–500 | 0.0243 | 0.0003 | 0 (vector PDF) | Clean |
| `kodachrome25` | 650 / 550 / 425 | 525–690 / 485–610 / 380–520 | **0.1549** | 0.0035 | 0 (vector PDF) | `0.018 log/nm` UV-blue rolloff `<425 nm` (calibrated to E-88 K64) |
| `kodachrome200` | 660 / 555 / 440 | 515–705 / 405–600 / 380–505 | **0.1343** | 0.0191 | 0 (vector PDF) | `0.018 log/nm` UV-blue rolloff `<415 nm`; extended `660 nm` red peak |
| `fp100c` | 645 / 555 / 470 | 555–675 / 490–595 / 380–515 | 0.0427 | 0.0001 | 0 (`spectral_film_lut`) | Dual-peaked Blue (`410` & `470 nm`); `sl_hi` sign bug impact `<= 0.0002 ΔE00` |
| `original` | 610 / 545 / 455 | 520–755 / 445–640 / 380–535 | 0.0234 | **0.1310** | 0 (authored Gaussians) | Broad R/G overlap; `2.68%` red tail still active at `740 nm` |

---

## Section 2 · Dye Spectra, Clear-Base Density & Wolf Faust IT8.7/1 Cross-Validation

### Clear-Base Metrics & Dye Peaks
| Stock | Dye Peak nm (C/M/Y) | Base D50 `Y%` | Base D50 `(L*, a*, b*)` | Base Status A `[R, G, B]` | Base Provenance / Defect |
|---|---:|---:|---|---|---|
| `provia100f` | 650 / 535 / 440 | `81.24%` | `92.24, −0.04, −0.03` | `[0.0905, 0.0901, 0.0900]` | Spektrafilm flat `0.090` (21L/25R) |
| `velvia100` | 660 / 555 / 445 | `74.31%` | `89.07, −0.41, +0.06` | `[0.1315, 0.1276, 0.1298]` | Spektrafilm flat (no UV rise; too dark vs WF N) |
| `kodachrome64` | 640 / 540 / 445 | `67.08%` | `85.54, +0.19, +2.74` | `[0.1672, 0.1756, 0.1970]` | Spektrafilm warm acetate base |
| `velvia50` | 660 / 545 / 450 | **`71.65%`** | `87.80, +1.48, +0.30` | `[0.1334, 0.1543, 0.1551]` | **Synthetic `bc @ dyes` (`0.149 D` @ 380 nm vs `1.63 D` real)** |
| `astia100f` / `provia400x` / `t64` | 660 / 555 / 445 | `76.60%` | `90.14, −0.15, +2.24` | `[0.1046, 0.1161, 0.1381]` | Fresh-era Wolf Faust N-series median (`N040401–N140903`) |
| `e100vs` | 655 / 550 / 445 | `80.44%` | `91.88, +2.19, +0.21` | `[0.0824, 0.1057, 0.0965]` | Fresh-era Wolf Faust E-series median (`E040227–E100505`) |
| `kodachrome25` | 640 / 540 / 445 | `75.95%` | `89.83, +0.13, +1.97` | `[0.1152, 0.1210, 0.1357]` | Scaled K64 K-14 base shape to E-88 floor |
| `kodachrome200` | 645 / 540 / 445 | `69.03%` | `86.52, +0.18, +2.57` | `[0.1552, 0.1630, 0.1828]` | Scaled K64 K-14 base shape to E-88 floor |
| `fp100c` | 650 / 555 / 455 | **`100.00%`** | `100.00, 0.00, 0.00` | **`[0.0000, 0.0000, 0.0000]`** | **Hardcoded zero base (`~0.10 D` missing)** |
| `original` | 635 / 545 / 440 | `100.00%` | `100.00, 0.00, 0.00` | `[0.0000, 0.0000, 0.0000]` | Authored zero base |

### Wolf Faust IT8.7/1 288-Patch & 24-Step Grayscale (`GS0..GS23`) Validation (D50 ΔE00)
Comparing `ownBase` (stock's modeled base) vs `GS0Base` (target's measured clear base) isolates dye-shape fidelity from clear-base errors:

| Stock | Matched WF Family (Representative Target) | Base ΔE00 (`ΔY%`) | `StatA(ownBase)` med / p95 \| GS med | `OD-NNLS(ownBase)` med / p95 \| GS med | `OD-NNLS(GS0Base)` med / p95 \| GS med | Interpretation |
|---|---|---:|---|---|---|---|
| `astia100f` | Fuji N-series PSHC (`N040401`) | 1.13 (`+0.31`) | **0.44 / 0.86 \| GS 0.69** | **0.47 / 1.93 \| GS 1.38** | 0.62 / 2.31 \| GS 1.80 | Excellent dye + base match across `N040401–N140903` (`StatA 0.40–0.71`) |
| `provia400x` | Fuji N-series PSHC (`N040401`) | 1.13 (`+0.31`) | **0.44 / 0.86 \| GS 0.69** | **0.45 / 1.80 \| GS 1.33** | 0.60 / 2.17 \| GS 1.71 | Excellent dye + base match (`StatA 0.40–0.70`) |
| `t64` | Fuji N-series PSHC (`N040401`) | 1.13 (`+0.31`) | **0.44 / 0.86 \| GS 0.69** | **0.47 / 1.93 \| GS 1.38** | 0.62 / 2.31 \| GS 1.80 | Confirms AF3-178E PSHC couplers (vs F-series `StatA 1.37–1.51`) |
| `velvia100` | Fuji N-series PSHC (`N040401`) | 1.40 (`−1.98`) | 0.72 / 1.47 \| GS 1.27 | **2.86 / 6.03 \| GS 4.88** | **0.58 / 2.01 \| GS 1.47** | **Dyes match PSHC (`0.58`), but Spektrafilm base degrades error 5× (`2.86`)!** |
| `provia100f` | Fuji F-series Classic (`F040218`) | 1.16 (`+1.99`) | **0.69 / 1.93 \| GS 0.62** | 1.12 / 4.15 \| GS 1.41 | 1.44 / 2.94 \| GS 2.16 | Good F-series match (`F080601 StatA 0.64`) |
| `velvia50` | Fuji F-series Classic (`F040218`) | **2.53 (`−7.59`)** | **0.46 / 5.63** \| GS 0.40 | **2.37 / 5.42 \| GS 3.23** | **0.56 / 3.41 \| GS 0.90** | **Classic F dyes match cleanly (`0.56`), but synthetic dye-sum base (`−8% Y`) breaks highlights (`p95 5.63–6.04`)!** |
| `e100vs` | Kodak E-series (`E060829`) | 0.01 (`+0.01`) | **0.37 / 0.83 \| GS 0.58** | **0.63 / 1.28 \| GS 0.96** | 0.63 / 1.28 \| GS 0.96 | Excellent across `E040227–E100505` (`StatA 0.37–0.42`) |

---

## Section 3 · Characteristic Curves, Status A Densitometry & Tail Behavior

| Stock | Status A `Dmax@−3.0` (R/G/B) | Order | `Dmin@+4.0` (R/G/B) | Gamma `@D=1.0` | Max `\|d²D\|` (`@x, ch`) | Residual `ΔSA` above base `@x = +4.0` | Status A RMSE vs Jan (`scalar origin`) |
|---|---|---|---|---|---:|---|---|
| `provia100f` | `3.219 / 3.446 / 3.408` | GBR | `0.091 / 0.090 / 0.090` | `1.51 / 1.50 / 1.50` | 4.4 | `0 / 0 / 0` | `0.0384 D` (`[0.048, 0.013, 0.045]`) |
| `velvia100` | `3.362 / 4.073 / 3.611` | GBR | `0.131 / 0.128 / 0.130` | `1.64 / 1.69 / 1.83` | 7.2 | `0 / 0 / 0` | — |
| `kodachrome64` | `3.554 / 3.321 / 3.571` | **BRG** *(E-88: RGB)* | `0.167 / 0.176 / 0.197` | `1.50 / 1.46 / 1.44` | 4.2 | `0 / 0 / 0` | **`0.0948 D`** (`B +0.21 D`, `R −0.16 D`) |
| `velvia50` | `3.351 / 3.824 / 3.742` | GBR | `0.133 / 0.154 / 0.155` | `1.49 / 1.48 / 1.47` | 11.8 (`−1.02, R`) | `0 / 0 / 0` | `0.0050 D` (`−0.003 D` bias from omitted `base` in `res(c)`) |
| `astia100f` | `3.298 / 3.433 / 3.498` | BGR | **`0.125 / 0.126 / 0.139`** | `1.46 / 1.44 / 1.42` | 5.9 (`−0.80, R`) | **`(0.021, 0.009, 0.001)`** | `0.0003 D` (AF3-149E) |
| `provia400x` | `3.203 / 3.489 / 3.341` | GBR | **`0.111 / 0.119 / 0.138`** | `1.49 / 1.50 / 1.49` | 6.9 (`−1.05, G`) | **`(0.006, 0.003, 0.000)`** | `0.0002 D` (AF3-0213E) |
| `t64` | `3.629 / 3.723 / 3.599` | GRB | `0.105 / 0.116 / 0.138` | `1.43 / 1.45 / 1.43` | 6.3 (`−1.24, R`) | `0 / 0 / 0` | `0.0003 D` (AF3-178E) |
| `e100vs` | `3.203 / 3.572 / 3.746` | BGR | `0.082 / 0.106 / 0.097` | `1.40 / 1.46 / 1.49` | 6.5 (`−0.88, G`) | `0 / 0 / 0` | `0.0000 D` (E-163) |
| `kodachrome25` | `3.926 / 3.689 / 3.578` | RGB | `0.115 / 0.121 / 0.136` | `1.63 / 1.46 / 1.41` | **41.4 (`+0.98, B`)** | `0 / 0 / 0` | `0.0000 D` (E-88) |
| `kodachrome200` | `3.569 / 3.266 / 3.246` | RGB | `0.155 / 0.163 / 0.183` | `1.41 / 1.42 / 1.42` | 7.2 (`−0.91, B`) | `0 / 0 / 0` | `0.0000 D` (E-88) |
| `fp100c` | `2.081 / 2.138 / 2.177` | BGR | **`0.000 / 0.000 / 0.000`** | **`1.88 / 2.14 / 1.91`** | 10.6 (`−0.31, B`) | `0 / 0 / 0` | **`0.0684 D`** (`0.114 D` @ iso_orig; `−0.10 D` bias!) |
| `original` | `2.552 / 2.933 / 2.679` | GBR | `0.000 / 0.000 / 0.000` | `1.27 / 1.34 / 1.26` | 1.2 | `0 / 0 / 0` | — |

---

## Section 4 · Gray Anchors, Neutral Exposure Sweeps & Fujichrome T64 Deep Audit

### Gray Anchors & Neutral Wedge (`−2` to `+4 EV`, Lab Scan / Direct)
| Stock | `p.offsets` Span (`R−G`, `B−G`) | `−2 EV` `(L*, a*, b*)` | `−1 EV` | `+2 EV` | `+3 EV` | `+4 EV` (LS / LB) | Cast / Ceiling Flags |
|---|---:|---|---|---|---|---|---|
| `provia100f` | `0.005` (`−.000`, `+.004`) | `14.7, +0.84, −1.51` | `30.6, −0.18, −0.47` | `89.8, −0.03, +0.18` | `97.8, +0.14, −0.02` | `99.8` / `92.0` | Clean |
| `velvia100` | `0.009` (`−.009`, `−.009`) | `8.4, −0.95, −1.03` | `27.7, −1.43, +1.61` | `92.7, −0.67, +1.58` | `98.9, −0.03, +0.35` | `100.0` / `89.0` | Steep shadow (`L* = 6.2` LB @ −2 EV) |
| `kodachrome64` | `0.053` (`−.002`, **`−.053`**) | `14.1, +0.95, +2.07` | `30.3, +0.28, +0.98` | `85.9, +0.85, −1.55` | `95.6, +0.60, −0.96` | `99.2` / `84.8` | `−2 EV` warm (`b* = +2.07/+2.49`); cool LS highlight vs warm LB base |
| `velvia50` | **`0.104`** (**`+.098`**, `−.007`) | `12.7, +1.14, −2.26` | `30.0, +0.22, −1.45` | `88.4, −1.29, +0.16` | `98.1, −1.25, +0.99` | `99.9` / `87.7` | `−2 EV` cool (`b* = −2.26`); magenta synth base (`a* = +1.52` LB) |
| `astia100f` | **`0.111`** (`+.060`, `−.051`) | **`13.8, −3.03, −1.95`** | `30.5, −1.36, −0.78` | `83.1, +0.65, −0.12` | `93.5, +0.11, −1.82` | **`97.0 (b*−2.69)`** / `87.4` | **`−2 EV` green-cyan; `+4 EV` stuck cyan-blue ceiling** |
| `provia400x` | **`0.108`** (`+.054`, `−.053`) | `12.9, −1.51, −0.94` | `30.0, −0.95, −0.56` | `85.5, −0.72, +0.62` | `95.1, −1.28, −0.84` | **`97.1 (b*−2.64)`** / `87.4` | **`+4 EV` stuck blue ceiling; LB `+2 EV` warm (`b* = +2.51`)** |
| `e100vs` | **`0.233`** (`+.065`, **`−.167`**) | `12.8, +1.43, −0.31` | `30.5, +0.52, −0.33` | `85.6, −1.35, +0.86` | `93.6, −1.43, −0.89` | `97.1` / `89.2` | Clean (`|a*|,|b*| <= 1.43`; `p.offsets` aligns Kodak E-163's shifted B toe) |
| `kodachrome25` | **`0.100`** (`+.085`, `−.015`) | `13.1, +2.36, −1.89` | `29.9, +1.45, −1.77` | `84.0, +0.57, −0.24` | **`95.3, +2.30, +0.61`** | `99.9` / `89.8` | **`+3 EV` magenta/warm knee spike (`a* = +2.30` LS; `+2.06, +2.43` LB)** |
| `kodachrome200` | **`0.112`** (`+.077`, `−.035`) | `14.0, +1.94, −1.96` | `30.4, +0.88, −0.24` | `84.8, −1.99, −1.85` | `94.4, −0.03, −2.11` | `98.7` / `85.3` | `+1..+3 EV` mild cool LS highlights (`b* = −2.1`) |
| `fp100c` | `0.049` (`−.049`, `−.017`) | **`12.5, +4.89, −0.55`** | **`25.4, +4.25, −0.82`** | `93.3, −0.35, −1.18` | `99.4, −0.16, +0.22` | `100.0` / — | **Severe magenta shadow crossover (`−3 EV a* = +5.79`)** |
| `original` | `0.200` (`−.083`, `−.200`) | `19.8, +0.68, −4.45` | `33.2, +0.27, −2.35` | `78.3, −0.05, +1.96` | `87.2, +0.01, +1.69` | `92.7` / — | Intentional cool shadows & wide warm shoulder |

### Fujichrome T64 (3200 K Tungsten Slide) Deep Audit
| Condition | Mode | Linear sRGB `[R, G, B]` | `Y` (`EV` vs `0.18`) | CIE `(L*, a*, b*)` |
|---|---|---|---:|---|
| D55 unfiltered (`0 EV`) | Lab Scan / Lightbox | `[0.072, 0.192, 0.429]` / `[0.057, 0.148, 0.316]` | `0.1839 (+0.03)` / `0.1404 (−0.36)` | `(50.0, +0.60, −33.22)` / `(44.3, −0.20, −28.82)` |
| **D55 + `85B` (`0 EV`)** | Lab Scan / Lightbox | `[0.179, 0.135, 0.120]` / `[0.138, 0.103, 0.088]` | **`0.1428 (−0.33)`** / `0.1094 (−0.72)` | **`(44.6, +4.85, +5.09)`** / **`(39.5, +4.32, +5.78)`** |
| **D55 + `85B` (`+0.333 EV`)** | Lab Scan / Lightbox | `[0.241, 0.183, 0.163]` / `[0.186, 0.141, 0.119]` | `0.1941 (+0.11)` / `0.1486 (−0.28)` | **`(51.2, +4.99, +5.77)`** / **`(45.5, +4.44, +6.51)`** |
| 3200 K daylight-gate (`0 EV`) | Lab Scan / Lightbox | `[0.170, 0.183, 0.193]` / `[0.132, 0.140, 0.141]` | `0.1812 (+0.01)` / `0.1387 (−0.38)` | `(49.6, −0.96, −2.04)` / `(44.0, −1.11, −0.59)` |
| 3200 K daylight-gate (`+2 EV`) | Lab Scan / Lightbox | `[0.641, 0.698, 0.721]` / `[0.497, 0.534, 0.529]` | `0.6872` / `0.5260` | `(86.4, −2.12, −2.53)` / `(77.6, −2.30, −0.33)` |

*Root cause:* `filters.py`'s `85B` curve transmits D55 at **`2825.0 K` (`+172.2 mired`, `Duv = −0.00413`, `Y_loss = −0.85 EV`)** rather than Wratten 85B's `+131 mired / 3200 K / −0.67 EV`, leaving T64 both `−0.33 EV` underexposed and `+0.28/+0.38 EV` red-heavy. Under true 3200 K RAW daylight-gate (`One-light`), T64 is neutral (`Y = 0.1812`, `b* = −0.59` in Lightbox).

---

## Section 5 · Interlayer Coupling, ColorChecker Reproduction & Pairwise Separation

| Stock | `strength` | LS Mean `C*` | LB Mean `C*` | Light Skin `(L, a, b)` | Red `(L, a, b, h°)` | Green `(L, a, b, h°)` | Yellow `(L, a, b, h°)` | Closest Neighbor (LS / LB med ΔE00) |
|---|---:|---:|---:|---|---|---|---|---|
| `provia100f` | 0.28 | 39.55 | 36.90 | `73.5, +8.1, +19.7` | `42.7, +46.4, +36.5 (38.2°)` | `50.7, −28.6, +28.6 (135.0°)` | `84.4, −4.6, +70.0 (93.7°)` | `velvia50` (2.54) / `e100vs` (3.25) |
| `velvia100` | 0.28 | **52.54** | **47.56** | `74.9, +9.3, +27.1` | `38.1, +59.0, +40.2 (34.2°)` | `55.1, −38.8, +45.1 (130.7°)` | `88.1, −4.4, +76.7 (93.3°)` | `fp100c` (3.01) / `e100vs` (3.30) |
| `kodachrome64` | 0.28 | 41.88 | 36.51 | `68.5, +11.8, +15.4` | `32.2, +51.7, +30.5 (30.5°)` | `56.1, −33.5, +39.1 (130.6°)` | `81.3, −0.9, +69.1 (90.7°)` | `kodachrome200` (2.23 / 2.04) |
| `velvia50` | 0.28 | **42.32** | 38.02 | `71.9, +10.0, +21.4` | `39.6, +54.6, +38.4 (35.1°)` | `48.5, −24.9, +31.5 (128.3°)` | **`80.8, +7.6, +70.2 (83.8°)`** | `e100vs` (2.37) / `astia100f` (2.54) |
| `astia100f` | 0.10 | 40.04 | 36.53 | `68.1, +7.6, +17.0` | `37.0, +51.0, +34.1 (33.7°)` | `51.8, −29.7, +31.1 (133.7°)` | `78.2, −2.4, +66.1 (92.1°)` | **`kodachrome25` (2.00 / 1.67)** |
| `provia400x` | 0.28 | 46.68 | 42.49 | `69.0, +9.9, +19.9` | `34.7, +55.6, +30.0 (28.3°)` | `54.6, −34.2, +44.9 (127.3°)` | `81.4, −2.1, +71.3 (91.7°)` | **`e100vs` (2.09, max 3.75 / 2.51, max 3.60)** |
| `t64@3200K_dg` | 0.14 | 43.32 | 39.46 | `69.5, +9.5, +15.7` | `35.3, +55.2, +26.0 (25.2°)` | `53.4, −35.1, +33.5 (136.3°)` | `81.5, −7.2, +68.2 (96.0°)` | `provia400x` (2.47) / `astia100f` (2.66) |
| `e100vs` | 0.50 | 45.90 | 42.84 | `70.2, +8.9, +22.2` | `33.1, +53.1, +32.7 (31.7°)` | `53.5, −30.3, +44.6 (124.2°)` | `81.2, +0.3, +72.0 (89.8°)` | **`provia400x` (2.09 / 2.51)** |
| `kodachrome25` | 0.28 | 39.73 | 36.19 | `69.9, +7.3, +16.8` | `35.4, +48.5, +31.4 (32.9°)` | `55.6, −30.5, +33.9 (132.0°)` | `81.1, −2.8, +67.3 (92.4°)` | **`astia100f` (2.00 / 1.67)** |
| `kodachrome200` | 0.28 | 38.02 | 33.51 | `67.2, +8.5, +13.1` | `29.2, +47.4, +23.0 (25.9°)` | `56.2, −29.9, +35.2 (130.4°)` | `80.5, −4.2, +66.4 (93.6°)` | `kodachrome64` (2.23 / 2.04) |
| `fp100c` | 0.20 | 44.16 | — | `76.2, +8.8, +22.9` | `38.2, +56.3, +38.3 (34.2°)` | `50.4, −27.6, +34.8 (128.5°)` | `84.8, +3.6, +66.5 (86.9°)` | `velvia100` (3.01) |
| `original` | 0.17 | 31.72 | — | `65.7, +6.7, +16.3` | `41.7, +39.5, +31.3 (38.4°)` | `49.7, −16.0, +21.1 (127.1°)` | `72.2, +4.7, +57.6 (85.4°)` | `astia100f` (5.06) |

---

## Section 6 · Spatial Optics, 2 µm Sinusoidal MTF Replay & 6 µm Edge Step

| Stock | Optics Source | MTF Source | `build_data` M1 (±4% exp) | Full Renderer M2 (±0.5% vis / SA) | Full M3 (±8% vis / SA) | 6 µm Edge Width (µm) | 6 µm Peak Overshoot | 4-Stop `|R−B|` Lag |
|---|---|---|---:|---:|---:|---:|---:|---:|
| `provia100f` | **Fallback `reversal`** | `jan` | **0.1771** | **0.1613** / 0.1718 | 0.1604 / 0.1711 | 10.00 | 0.32% | 9.01% |
| `velvia100` | **Fallback `reversal`** | *None locally* | — | M2@50lp = 58.7% | — | 9.68 | 0.36% | 11.20% |
| `kodachrome64` | **Fallback `reversal`** | `jan` (`E-88`) | **0.2116** (`0.1969`) | **0.1999** (`0.1820`) / 0.2140 | 0.1992 (`0.1813`) | 9.52 | 0.37% | 10.32% |
| `velvia50` | `review._OPTICS` | `jan` | 0.0127 | 0.0101 / 0.0100 | 0.0132 / 0.0118 | 9.40 | **11.40%** | 1.49% |
| `astia100f` | `slide_stocks_data` | AF3-149E | 0.0200 | 0.0199 / 0.0199 | 0.0197 / 0.0197 | 15.68 | 2.38% | 0.74% |
| `provia400x` | `slide_stocks_data` | AF3-0213E | 0.0100 | 0.0098 / 0.0099 | 0.0098 / 0.0097 | 15.35 | 1.56% | 1.05% |
| `t64` | `slide_stocks_data` | AF3-178E | 0.0068 | 0.0068 / 0.0069 | 0.0068 / 0.0065 | 14.18 | 3.04% | 32.43%* (D55) |
| `e100vs` | `slide_stocks_data` (3ch) | E-163 (3ch RGB) | 0.0144 | — / **0.0293** (conc **0.0612**) | — / **0.0295** | 14.73 | 1.96% | **30.17%** |
| `kodachrome25` | `slide_stocks_data` | E-88 | 0.0131 | 0.0121 / 0.0125 | 0.0139 / 0.0128 | 10.31 | **11.61%** | 3.29% |
| `kodachrome200` | `slide_stocks_data` | E-88 (dup K64) | 0.0093 | 0.0092 / 0.0095 | 0.0096 / 0.0092 | 12.18 | 7.60% | 3.23% |
| `fp100c` | `emulsions._OPTICS` | **COPY OF V50!** | 0.0135 | 0.0111 / 0.0112 | 0.0145 / 0.0143 | **9.45** | **11.56%** | 1.11% |
| `original` | Authored `original` | Authored | — | M2@50lp = 42.8% | — | 12.78 | 0.24% | 4.92% |

*`e100vs` 3-channel interlayer MTF failure:* Because `build_data.py::replay_mtf_rmse` omitted `_density` and Status A dye readout, `scatter = (3.76, 2.76, 0.80)` paired with `strength = 0.50` over-amplifies differential R−B modulation at high spatial frequencies: at `80 lp/mm`, **Red dye concentration inverts to `−0.5%`** (Status A Red `2.8%` vs `9.4%` target) while Blue jumps to `55.3%` conc (`47.0%` SA vs `45.1%` target).

---

## Section 7 · 48 µm Microdensitometer RMS Granularity & Metal Tap-Radius Capacity

Measured through the exact default renderer grain path (`grain_sampling` / `catalog.add_noise`, verified against C++ `fc_grain` within `±0.0005` RMS) across 6,912 exact subpixel 48 µm apertures per point (`Grain = 1.0`):

| Stock | Published Spec (Condition) | Gross 1.0 IllA (2 / 6 µm) | 1+Dmin IllA (2 / 6 µm) | 2→6 µm Drift | Err vs Spec (2 µm) | With `stock_grain=True` (D50 spec) | Metal `r` @ `3.79 / 4.36 / 2.50 µm` (`>24` = CPU!) |
|---|---|---:|---:|---:|---:|---:|---|
| `provia100f` | **8** (`1.0+Dmin`, AF3-036E) | 7.04 / 6.96 | **7.23 / 7.15** | −1.09% | **−9.6%** (`−12.0%` Gross) | `8.02 / 7.93` | `21 / 17 / 26*` |
| `velvia100` | **8** (`Gross 1.0`, AF3-202E) | **6.08 / 6.02** | 6.34 / 6.27 | −1.09% | **−23.9%** | `8.02 / 7.93` | `21 / 17 / 26*` |
| `kodachrome64` | **10** (`Gross 1.0`, E-55/E-88) | **5.80 / 5.74** | 6.07 / 6.00 | −1.04% | **−42.0%** | `10.04 / 9.93` | `21 / 17 / 26*` |
| `velvia50` | **9** (`+1.0`, AF3-0221E) | **7.86 / 7.77** | **8.24 / 8.14** | −1.10% | **−12.7%** (`−8.4%` +Dmin) | N/A (`is_custom`) | `22 / 19 / 28*` |
| `astia100f` | **7** (`Gross 1.0`, AF3-149E) | **6.97 / 6.89** | 7.22 / 7.14 | −1.06% | −0.4% | N/A | `19 / 16 / 24` |
| `provia400x` | **11** (`+1.0`, AF3-0213E) | **11.02 / 10.88** | 11.38 / 11.25 | −1.16% | +0.2% (`+3.5%` +Dmin) | N/A | `24 / 21 / 29*` |
| `t64` | **7** (`+1.0`, AF3-178E) | **6.97 / 6.89** | 7.22 / 7.14 | −1.05% | −0.4% (`+3.1%` +Dmin) | N/A | `19 / 16 / 24` |
| `e100vs` | **11** (`Gross 1.0`, E-163) | **11.06 / 10.93** | 11.37 / 11.24 | −1.15% | +0.5% | N/A | `24 / 21 / 29*` |
| `kodachrome25` | **9** (`Gross 1.0`, E-88) | **8.96 / 8.87** | 9.27 / 9.17 | −1.04% | −0.4% | N/A | `20 / 17 / 26*` |
| `kodachrome200` | **16** (`Gross 1.0`, E-88) | **16.08 / 15.89** | 16.81 / 16.60 | −1.18% | +0.5% | N/A | **`26*` / 24 / 9** |
| `fp100c` | N/A (instant reflection print) | 7.99 / 7.91 | 7.99 / 7.91 | −0.94% | — (drops `0.53×` @ D=2) | N/A | `24 / 21 / 28*` |
| `original` | N/A (authored) | 12.93 / 12.83 | 12.93 / 12.83 | −0.81% | — | N/A | **`29* / 26*`** / 10 |

- **8 pairwise grain hierarchy inversions at default `Grain = 1.0`:** `kodachrome64` (5.80) renders finer than all 9 other slides (inverting against `astia100f`, `t64`, `provia100f`, `velvia100`, `velvia50`, and `kodachrome25`), and `velvia100` (6.08) renders finer than `astia100f` (6.97) and `t64` (6.97). Even with `stock_grain=True`, `velvia100` (8.13) still renders coarser than `velvia50` (7.86, spec 9).
- **Resolution invariance (`2 → 6 µm`):** Clean across all 12 stocks (`−0.81%` to `−1.18%`).

---

## Section 8 · Backing Halation Physics & 512× Point-Light Audit

At 6 µm pitch, 24–96 µm ring excess in units of `1e-5` linear sRGB white (`Halation = 1.0`, Lab Scan / Lightbox):

| Stock | Physical Construction | Modeled `return_frac` @ `ret_um` | Red Pt Excess R (LS / LB) | White Pt Excess R (LS / LB) | Assessment |
|---|---|---|---:|---:|---|
| `provia100f` | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `8.67` / `7.04` | `7.62` / `6.19` | Plausible E-6 AHU |
| `velvia100` | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `0.90` / `0.67` | `0.78` / `0.58` | Suppressed ~9× by steep Dmax 4.07 |
| `velvia50` | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `1.01` / `0.73` | `0.86` / `0.63` | Suppressed ~8× by steep Dmax 3.82 |
| `astia100f` | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `5.22` / `4.02` | `4.29` / `3.31` | Plausible E-6 AHU |
| `provia400x` | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `4.49` / `3.45` | `3.96` / `3.05` | Plausible E-6 AHU |
| `t64` (`+85B` / `3200K`) | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `5.20` / `4.95` *(LS)* | `5.08` / `4.81` *(LS)* | Plausible E-6 AHU (unfiltered D55 shifts halo blue) |
| `e100vs` | E-6 colloidal-silver AHU | `(0.010, 0.002, 0.001)` @ `58 µm` | `4.91` / `4.00` | `4.35` / `3.55` | Plausible E-6 AHU |
| **`kodachrome64`** | **K-14 carbon remjet** | **`(0.010, 0.002, 0.001)` @ `58 µm`** | **`6.98` / `4.72`** | **`6.42` / `4.35`** | **UNPHYSICAL — needs remjet suppression (~8× lower)** |
| **`kodachrome25`** | **K-14 carbon remjet** | **`(0.010, 0.002, 0.001)` @ `58 µm`** | **`4.36` / `3.33`** | **`4.35` / `3.33`** | **UNPHYSICAL — needs remjet suppression (~8× lower)** |
| **`kodachrome200`** | **K-14 carbon remjet** | **`(0.010, 0.002, 0.001)` @ `58 µm`** | **`5.26` / `3.66`** | **`4.61` / `3.21`** | **UNPHYSICAL — needs remjet suppression (~8× lower)** |
| **`fp100c`** | **Opaque peel-apart support** | **`(0.008, 0.002, 0.001)` @ `48 µm`** | **`6.39`** | **`5.93`** | **UNPHYSICAL — no transparent base reflection** |
| `original` | Authored positive | `(0.035, 0.010, 0.002)` @ `93 µm` | `51.17` | `61.44` | Intentional stylized wide halo |

---

## Section 9 · Cross-Platform Parity & Main-Core Promotion Architecture

1. **Numerical parity across all 12 stocks:**
   - **C++ ↔ Metal:** Exact across Lab Scan, Lightbox, Stock Lab drafts, and Scan M3 Tone+Color (`max <= 4.11e-6`, `p99 <= 5.36e-7` on every stock).
   - **Reference ↔ C++:** `2.3e-4–8.4e-4` max on 9/12 stocks in Lab Scan/Lightbox; `1.45e-3` (`velvia100` Lab Scan) and `1.98e-3–4.11e-3` (`velvia100`, `velvia50`, `kodachrome25` Scan M3) from `81³` 3D viewing LUT trilinear highlight interpolation (verified `<= 3.2e-6` on exact 81-band `preview.detail`).
   - **C++ / Metal / JNI pipelines (`Material.hpp`, `Lab.cpp`, `Draft.hpp`, `Preview.metal`, `fc_jni.cpp`):** 100% data-driven from `.fcp` (`0x4643500A`) and `catalog.json` with zero hardcoded stock-list bugs.
2. **Safe zero-hash-drift promotion of the 7 Under Review reversal stocks:**
   - All 7 promoted stocks (`velvia50`, `astia100f`, `provia400x`, `t64`, `e100vs`, `kodachrome25`, `kodachrome200`) now sit in **Reversal (11)** across Python (`RELEASED_SLIDES`), Mac (`Controls`, `Gallery`, `MacLibrary`), Field (`Surface.swift`), iPad (`catalog.json` / `Deck` / `RollPanels`), and Android (`catalog.json` / `DarkroomSheets` / `LibraryScreen`), leaving **Under Review (19)** strictly for negatives (**Color Negative (12)** + **Cinema (7)**).
   - Saved iPad/Android edit index stability is preserved: `native/iPad/prepare.py`'s `STOCKS` dict insertion order (`0..38`) is untouched.
   - `filmcomputer/catalog.py` separates UI review status (`is_review`) from `review.py` implementation routing (`_is_review_impl`), keeping hashed `review.py` and `balance.py` byte-untouched while ensuring `t64`'s 3200 K `balance_exposure` and `preview.py`'s `81C` table continue routing cleanly for all 7 promoted slides.
   - All 51/51 hashes in `filmcomputer/stock_versions.json` remain unchanged (`status: "under_review"` removed from the 14 promoted slide entries).

---

## Section 10 · Prioritized Remediation Roadmap (Candidate Stock Revisions)

Every calibration change below alters pixels and must follow [AGENTS.md](../AGENTS.md#film-stock-changes): preserve prior revisions in `stock_versions.json`, retain legacy replay paths, and append a verified private visual log run (`research.visual_log record`) with the pinned photograph before replacing any default.

1. **Tier 1 — High-Impact Core Reversal Fixes (Next Calibration Pass):**
   - **`astia100f` & `provia400x` (`v3`):** Fix `slide_stocks.py` highlight tail extrapolation (`sl_hi` floor / asymptotic clear-to-base decay so `+4 EV` clears cleanly to `L* = 100` in Lab Scan and restores base tint in Lightbox).
   - **`kodachrome25` & `kodachrome200` (`v3`):** Replace E-6 AHU halation `(0.010, 0.002, 0.001)` with remjet-suppressed K-14 halation `(0.0012, 0.0003, 0.0001)` (matching `investigate/e100-kodachrome`), and soften K25's abrupt `+0.972` Blue highlight knee so `Max|d²D|` drops below `10` and eliminates the `+3 EV` magenta spike.
   - **`velvia50` (`v3`):** Replace synthetic dye-sum clear base (`71.65% Y`) with fresh-era Wolf Faust F-series (`F040218`/`F080601`, `79.5% Y`) clear base (dropping WF OD-NNLS from `2.37 → 0.56 ΔE00`), fix `review.py:415` Beer-Lambert base inclusion, run 48 µm microdensitometer calibration to hit published **RMS 9** (`+14.5%` grain amplitude), and evaluate `strength` / R-G gray anchor on real scenes to restore Velvia 50's vivid chroma above Provia 400X without orange-shifting yellows.
   - **`e100vs` (`v3`):** Re-fit 3-channel RGB MTF optics through the **full developed-density + Status A replay** (fixing `build_data.py::replay_mtf_rmse`) so 80 lp/mm Red never phase-inverts and 4-stop neutral edges stay free of 30% R−B fringing.
2. **Tier 2 — Legacy Released Slide & Instant Modernization:**
   - **`kodachrome64` (`v4`):** Port Kodak E-55/E-88 Status A inversion (`R > G > B` Dmax, `<0.003 D` RMSE), smooth dye/UV tails, K-14 MTF (`121%` peak), remjet-suppressed halation, and calibrated 48 µm RMS **10** (building on `investigate/e100-kodachrome` alongside `slide_view` Lightbox/Lab Scan).
   - **`provia100f` & `velvia100` (`v4`):** Clean flat-clamped Spektrafilm NaN dye tails (and `velvia100`'s `−0.0001` negative yellow dye + Wolf Faust N-series clear base), fit stock-specific MTFs (acquiring official Fuji `AF3-202E` Velvia 100 vector PDF), and bake calibrated 48 µm RMS **8** directly into default `Grain = 1.0` to eliminate all 8 grain hierarchy inversions.
   - **`fp100c` (`v2`):** Restore physical base/white-support Dmin (`~0.10 D` Status A floor, eliminating the `−0.10 D` bias), replace copied Velvia 50 MTF with a physically plausible dye-diffusion print MTF (no `122%` slide adjacency peak), remove unphysical transparent-base halation, and audit the `+4.9 a*` magenta shadow crossover against original Fuji FP-100C datasheets.
3. **Tier 3 — Shared Infrastructure Improvements:**
   - **`grain_v2.py` / `metal.py`:** Trim Nyquist-ringing taps carrying `< 1e-6` cumulative energy (or raise Metal's `r <= 24` constant buffer to `32`) so 45–61 MP 35 mm RAWs on `original` and `kodachrome200` stay on Metal GPU instead of silently falling back to CPU.
   - **`filters.py` `85B`:** Re-digitize Kodak Wratten `85B` from vector/tabular transmittance (`+131 mired / 3200 K / −0.67 EV`) in a versioned filter revision so `t64 + 85B` and tungsten negatives hit neutral exposure and color without breaking legacy filtered `.film.json` recipes.
   - **Android UI parity:** Add `StockVersions` picker UI and integrate `SpectralFiltersUi.kt` filter EV readouts against actual 81-band `stock.baseline.sensitivity`.
