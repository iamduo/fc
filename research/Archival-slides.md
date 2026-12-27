# Archival Vector-PDF Slide Stocks

Six discontinued color reversal (slide) stocks were extracted directly from official archival manufacturer datasheets (native PDF vector Bezier paths — zero raster tracing) and cross-validated against Wolf Faust IT8.7/1 spectral transparency archives:

1. **Fujichrome Astia 100F Professional (`astia100f`)** — E-6, ISO 100, daylight, RMS 7, Fujifilm `AF3-149E`
2. **Fujichrome Provia 400X Professional (`provia400x`)** — E-6, ISO 400, daylight, RMS 11, Fujifilm `AF3-0213E`
3. **Fujichrome T64 Professional (`t64`)** — E-6, ISO 64, 3200 K tungsten, RMS 7, Fujifilm `AF3-178E`
4. **Kodak Professional Ektachrome E100VS (`e100vs`)** — E-6, ISO 100, daylight, RMS 11, Kodak `E-163`
5. **Kodak Kodachrome 25 (`kodachrome25`)** — K-14, ISO 25, daylight, RMS 9, Kodak `E-88` (verified against `E-55`)
6. **Kodak Kodachrome 200 (`kodachrome200`)** — K-14, ISO 200, daylight, RMS 16, Kodak `E-88` (verified against `E-55`)

All six sit under **Under Review** in [filmcomputer/slide_stocks.py](../filmcomputer/slide_stocks.py) and [filmcomputer/slide_stocks_data.py](../filmcomputer/slide_stocks_data.py) behind [filmcomputer/catalog.py](../filmcomputer/catalog.py), keeping all 13 released stocks and all 20 prior Under Review stocks bit-identical.

## Source provenance

| Stock | Publication | Local archival PDF SHA-256 | Graph page | Clear-base reference |
|---|---|---|---|---|
| `astia100f` | Fujifilm `AF3-149E` | `a3ed5826d934743b91d750a7ce6c79041c8b3ba0b1afc05ff3cf0b8d175e0809` | p. 8 (vectors) | Wolf Faust N-series median (`N040401`, `N060527`, `N100606`, `N140903`) |
| `provia400x` | Fujifilm `AF3-0213E` | `7bb846970004e5e45151eca08b473010d008aba28c6dc6bbe3e28d8caeee4927` | p. 7 (vectors) | Wolf Faust N-series median (`N040401`, `N060527`, `N100606`, `N140903`) |
| `t64` | Fujifilm `AF3-178E` | `5cd6002052da6e87600b3cfc2e1f4b3bc6d97bf526e4654cf7befc6db34e0dc0` | p. 7 (vectors) | Wolf Faust N-series median (`N040401`, `N060527`, `N100606`, `N140903`) |
| `e100vs` | Kodak `E-163` | `b9d88213a8bba696cf0b478e9e47145afb7db806319a5dab44a40639d4bc9fcd` | p. 5 (vectors) | Wolf Faust E-series median (`E040227`, `E060829`, `E100505`) |
| `kodachrome25` | Kodak `E-88` (2002-03) | `c8ef61b50e5fcd755527df28111815d7e9d9659853c16e8dedc159041130b51e` | p. 5 (vectors) | K-14 clear-base spectral shape scaled to E-88 highlight floor |
| `kodachrome200` | Kodak `E-88` (2002-03) | `c8ef61b50e5fcd755527df28111815d7e9d9659853c16e8dedc159041130b51e` | p. 7 (vectors) | K-14 clear-base spectral shape scaled to E-88 highlight floor |

Why Fujichrome T64 instead of Kodak Ektachrome 160T (`E-144`): `AF3-178E` provides clean native vectors across all four charts, finer granularity (RMS 7 vs EPT 160T RMS 13), and post-2003 Fujifilm PSHC couplers directly verifiable against Wolf Faust N-series targets (`0.51 ΔE00` 288-patch median).

## Extraction & calibration metrics

Reproducible scripts live in [research/slides/extract.py](slides/extract.py) (vector Bezier parsing via `pdfplumber`) and [research/slides/build_data.py](slides/build_data.py) (Status A dye concentration inversion, 2 µm sinusoidal MTF fitting, 48 µm microdensitometer RMS calibration, and Wolf Faust validation).

| Stock | Status A RMSE (D) | 2 µm MTF RMSE | 48 µm RMS (sim / spec) | `grain_um` / `conc_rms` | Base D50 Y | Interlayer `strength` | Dye-sum / WF check |
|---|---:|---:|---:|---:|---:|---:|---|
| `astia100f` | `0.00034` | `0.0200` | `7.00 / 7` | `2.40 µm / 0.04399` | `76.60%` | `0.10` | WF `N040401` 288-patch med `0.51 ΔE00` (p95 `1.09`) |
| `provia400x` | `0.00023` | `0.0100` | `11.01 / 11` | `3.10 µm / 0.05452` | `76.60%` | `0.28` | WF `N040401` 288-patch med `0.51 ΔE00` (p95 `1.09`) |
| `t64` | `0.00032` | `0.0068` | `7.00 / 7` | `2.40 µm / 0.04543` | `76.60%` | `0.14` | WF `N040401` 288-patch med `0.51 ΔE00` (vs `1.29` on F3) |
| `e100vs` | `0.00000` | `0.0144` (RGB) | `11.00 / 11` | `3.05 µm / 0.04910` | `80.44%` | `0.50` | WF `E040227` 288-patch med `0.39 ΔE00` (p95 `0.81`); dye sum `0.0099 D` |
| `kodachrome25` | `0.00000` | `0.0131` | `9.01 / 9` | `2.55 µm / 0.05875` | `75.94%` | `0.28` | E-88 dye sum `0.0123 D`; 122% MTF peak (`inh=0.298`) |
| `kodachrome200` | `0.00000` | `0.0093` | `16.01 / 16` | `4.10 µm / 0.06289` | `69.03%` | `0.28` | E-88 dye sum `0.0234 D` |

### Independent cross-checks performed

1. **Wolf Faust IT8.7/1 spectral dye-optics & gray balance:**
   - **Fuji PSHC (`astia100f`, `provia400x`, `t64`):** `AF3-178E` p. 6 explicitly identifies T64 as using Fujifilm's post-2003 PSHC dye couplers (shared with Astia 100F and Velvia 100F, rather than older RTP II / F3). Testing all three stocks against the 288 measured spectral patches of Wolf Faust `N040401` gives `0.507–0.514 ΔE00` median (`1.09–1.10` p95), versus `1.293 ΔE00` median (`2.89` p95) for T64 on older F-series `F040218`. Across the 24-step gray scale, all three achieve `1.94–2.13 ΔE00` median.
   - **Wolf Faust aging check:** Auditing 9 N-series batches (`2004–2023`) revealed clear blue yellowing in post-2018 aged targets (`GS0` Status A Blue rose from `0.129` in `N040401` to `0.193` in `N230513`). Clear-base spectra were therefore derived strictly from fresh-era medians (`N040401–N140903` for Fuji PSHC; `E040227–E100505` for Kodak E-6).
   - **Kodak E100VS clear-base recovery:** Kodak `E-163` stops plotting characteristic curves at `log H = +0.04` while still sloping at `[-0.23, -0.19, -0.16] D/log H` (`Dmin_plotted = [0.17, 0.17, 0.14]`). Using the plotted endpoint as clear base yielded `5.17 ΔE00` p95 (`8.62` max) on `E040227`. Grounding the clear-base floor in the fresh-era Wolf Faust E-series `GS0` spectrum (`Status A [0.082, 0.106, 0.097]`, `D50 Y = 80.44%`) dropped 288-patch error to **`0.387 ΔE00` median (`0.805` p95, `0.966` max)** and 24-step gray balance to `2.88 ΔE00` median.
2. **Kodak `E-88` Kodachrome 64 cross-check:** Extracting `E-88` p. 6 (K64) with the exact same pipeline and comparing against the released `kodachrome64` profile showed `99.35%` R and `99.48%` G D55 sensitivity overlap and `0.0028–0.0089` dye RMSE. Because `E-88` terminates Kodachrome Blue sensitivity near its peak (`420 nm` on K25, `410 nm` on K64/K200), checking K64 revealed that a steep `0.06 log/nm` UV rolloff dropped Blue overlap to `90.91%`, whereas a `0.018 log/nm` rolloff raised K64 Blue overlap to **`99.47%`**. That verified UV-blue rolloff was applied to K25 and K200.

## Known issues, severity assessment, and modeling limits

Because all six emulsions are discontinued and no public datasheet publishes full 3×3 interimage matrices or raw Kodachrome IT8 spectral targets, each known gap is ranked below by **visible impact on real photographs**, **what it actually affects**, and **how we mitigated it**.

| # | Issue | Affected stocks | Visible impact | What it affects in real photos | Mitigation / user workaround |
|---|---|---|---|---|---|
| 1 | **Unmeasured interlayer coupling (`strength`)** | `e100vs` (`0.50`), `astia100f` (`0.10`), `t64` (`0.14`), `provia400x`/`k25`/`k200` (`0.28`) | **Medium–High** (largest real-world uncertainty) | Chroma intensity and hue purity of saturated colors (skin tones, reds, greens, blues). **Zero effect** on neutral gray tone curve or exposure. | Calibrated scalar `strength` against PSHC/E-6 dye purity and Kodak's *Color Amplifying Technology* behavior. Tunable live in **Stock Lab → Interlayer interaction**. |
| 2 | **No K-14 Kodachrome IT8.7/1 spectral archive** | `kodachrome25`, `kodachrome200` | **Medium** (highlights & clear-base cast) | Clear-base tint in **Lightbox** view and extreme highlight rolloff (`> +2 EV`, especially K25 past `+0.63 log H`). Midtones & shadows are constrained by E-88 vectors. | Clear-base spectral shape anchored to `kodachrome64` K-14 base scaled to E-88 Dmin (`75.9%` / `69.0%` D50 Y); smooth $C^1$ highlight tail; UV-blue rolloff verified to `99.47%` on E-88 K64 vs released `kodachrome64`. |
| 3 | **Duplicated MTF chart on Kodachrome 200** | `kodachrome200` | **Low–Medium** (1:1 acutance only) | Fine edge micro-contrast at 1:1 / native zoom (uses Kodak's published K64/K200 curve rather than a softer curve matching K200's `50` vs `63 lp/mm` 1.6:1 resolving power). Zero effect on color or tone. | Kept faithful to Kodak's published `E-55`/`E-88` vector path instead of inventing an undocumented curve; K200's genuine RMS 16 grain dominates its 1:1 texture. |
| 4 | **Single-channel MTF on 5 of 6 stocks** | All except `e100vs` | **Low** (subtle 1:1 color-fringe spread) | Minor chromatic difference in high-frequency optical scatter between R/G/B layers at pixel level. Zero effect on color, contrast, or grain. | Only `e100vs` (`E-163`) publishes 3-channel RGB MTF; the other five apply the standard emulsion layer-depth scatter ratios around the fitted green/visual MTF kernel. |
| 5 | **T64 Wratten 85B `⅓`-stop factor difference** | `t64` | **Low** (easy to correct) | Unfiltered daylight + `85B` renders ~`⅓` stop darker (`[0.184, 0.134, 0.118]`) because Fujifilm specifies `85B` as `-1` stop on T64 whereas Kodak Wratten `filters.py` uses `+⅔` stop compensation. | Add `+0.33 EV` in Exposure when shooting daylight scenes with `85B`, or use RAW `One-light` on actual 3200 K tungsten scenes (where neutral hits ~`0.18`). |
| 6 | **Discontinued-stock physical validation ceiling** | All 6 stocks | **Structural** (stays Under Review) | Cannot shoot matched fresh calibration rolls against reference scenes under controlled E-6 / K-14 chemistry (unlike current E100). | Remains explicitly tagged **Under Review**; all 13 released stocks stay untouched. |
| 7 | **T64 `"Exposure : Dayloght"` typo & Wolf Faust post-2018 aging** | `t64`, Fuji PSHC / E100VS clear bases | **None** (caught & fixed during build) | Zero impact on rendered output — documented strictly for archival reproducibility. | Confirmed T64 curves are 3200 K tungsten-aligned (`+0.80 log` blue sensitization); excluded aged 2018–2023 Wolf Faust N-series batches (`GS0` B crept `0.129 → 0.193`) in favor of fresh-era `2004–2014` medians. |

### Detailed notes on each issue

1. **Unmeasured interlayer chemistry (`strength` — Medium–High impact):** No public datasheet measures the 3×3 interimage inhibition matrix directly; datasheets only plot neutral gray sensitometry where interimage effects cancel out or appear purely as a scalar curve.
   - **E100VS (`strength = 0.50`):** Neutral characteristic curves and dye spectra match E100 closely (`~0.5 ΔE00` at generic `0.28`), because Kodak's *Color Amplifying Technology* acts via interimage inhibition with zero effect on neutral grays. Raising `strength` to `0.50` models E100VS's heightened color saturation while keeping neutral grays exact (`0.000 D` change), but `0.50` is a calibrated scalar hypothesis (it boosts all hues symmetrically rather than modeling asymmetric red/yellow vs cyan coupling).
   - **Astia 100F (`strength = 0.10`) and T64 (`strength = 0.14`):** Fujifilm's post-2003 PSHC dyes are unusually pure and its published sensitivity curves already reflect post-development MCCL shaping. At generic `0.28`, Astia double-counted saturation and rendered punchier than Provia 100F and E100; lowering `strength` restores Astia's gentler portrait palette and T64's studio fidelity, though exact interlayer matrices remain unmeasured.
2. **No public K-14 Kodachrome IT8.7/1 spectral targets (`kodachrome25`, `kodachrome200` — Medium impact):** Wolf Faust never produced a Kodachrome IT8 target, and Kodachrome's K-14 coupler-in-developer chemistry produces subtly different dye/base interaction than E-6. Clear bases for `kodachrome25` and `kodachrome200` are anchored by scaling `kodachrome64`'s K-14 clear-base spectrum to match each stock's E-88 highlight floor (`75.94%` and `69.03%` D50 Y). In addition, `kodachrome25`'s plotted characteristic curves end at `log H = +0.63` while still sloping steeply (`-0.69 D/log H`), so extreme highlight rolloff (`> +2 EV`) relies on smooth $C^1$ exponential decay to the K-14 clear base. Short-wave Blue sensitivity (`< 420 nm`, where E-88 terminates near the blue peak) uses a `0.018 log/nm` UV rolloff independently verified to `99.47%` D55 overlap on E-88 K64 against released `kodachrome64`.
3. **Duplicated MTF chart on Kodachrome 200 (`E-88` & `E-55` — Low–Medium impact):** Across all verified Kodak publications (`E-55 1996`, `E-88 1998`, `E-88 2002`), Kodak published the exact same 82-segment MTF vector path (`dx = 109.85, dy = 71.23`) for both Kodachrome 64 and Kodachrome 200, despite K200's lower published resolving power (`50` vs `63 lp/mm` at 1.6:1 TOC). Rather than inventing an undocumented MTF curve, `kodachrome200` fits the published vector curve faithfully while its true RMS 16 granularity separates its 1:1 texture cleanly from K25 (RMS 9) and K64 (RMS 10).
4. **Single-channel MTF on 5 of 6 stocks (Low impact):** Only `e100vs` (`E-163`) publishes separate Red, Green, and Blue MTF curves; Fujifilm (`AF3-149E`, `AF3-0213E`, `AF3-178E`) and Kodak `E-88` publish a single combined visual/green MTF curve, so per-channel scatter ratios follow the standard emulsion layer-depth progression around the fitted green kernel.
5. **Fujichrome T64 datasheet typo & 85B filter factor (Low impact):** `AF3-178E` p. 7 prints `"Exposure : Dayloght"` above the Characteristic Curves, yet the R/G/B curves are superimposed and the spectral sensitivity shows `+0.80 log` blue-over-red tungsten sensitization (proving a 3200 K tungsten exposure). In addition, Fujifilm specifies Wratten `85B` as a `-1` stop filter on T64 whereas Kodak Wratten `filters.py` uses `+⅔` stop compensation, leaving an unfiltered D55 + `85B` gray roughly `⅓` stop darker (`[0.184, 0.134, 0.118]`) unless nudged `+0.33 EV` in Exposure.
6. **Discontinued stocks (Structural):** All six emulsions are discontinued and cannot undergo fresh controlled physical validation shoots under Film Computer's deferred physical validation protocol, so they remain under **Under Review**.
