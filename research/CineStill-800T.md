# How closely can we simulate CineStill 800T from published data?

**Evidence review · 16 December 2026 · No stock or renderer changes**

**Follow-up · 25 December 2026.** The [independent 800T study](Independent-800T.md) implements a separate negative and two projections, with density, halation, grain and paired scan checks. The released stock stays at v5.

We can build an 800T model with a measured basis for the way a neutral subject records as exposure changes. CineStill published three density curves for the actual film. Those curves leave several plausible answers for the color of a neon sign, the width of its red halo and the texture of the wall beside it. No defensible percentage describes the accuracy of the whole photograph.

Use **35 mm, 3200 K tungsten, EI 800, normal C-41** as the first target. [CineStill recommends EI 800 for this process](https://help.cinestillfilm.com/hc/en-us/articles/360028874632-How-do-I-rate-CineStill-800Tungsten). Its [stock guide](https://cinestillfilm.com/blogs/news/cinestill-film-stock-primer) describes tungsten balance and the red glow around bright, focused highlights. The published test below uses CineStill's Cs41 chemistry. Other C-41 labs and current batches may differ.

## What the chart buys us

[CineStill's process comparison](https://cinestillfilm.com/collections/cinestill-processing-supplies/products/cs2-cine-simplified-ecn-2-bath-kit-low-contrast-motion-picture-color-negatives-for-ecp-scanning) includes a **21-step test at 3200 K and 1/50 s**. The two upper panels plot red, green and blue optical density against log exposure for 800T developed in Cs41 and in the lower-contrast Cs2 process. The [2020 article](https://emulsive.org/articles/a-deeper-dive-into-cinestill-simplified-cs2-chemistry-ecn-2-cinestill) reproduces the same comparison. Count it once.

For example, across a 100-fold increase in exposure (−2.5 to −0.5 on the upper axis), I read the following increases in density. Higher density means the negative transmits less light.

| 800T process | Red | Green | Blue |
|---|---:|---:|---:|
| Cs41 | 1.12 | 1.17 | 1.24 |
| Cs2 | 0.99 | 1.08 | 0.95 |

The difference varies by channel. A single change to exposure or contrast would miss part of that behavior. CineStill's quoted gamma ranges are process targets. The numbers above are changes in density over one interval.

### How much does using the 800T curves help?

I compared [Jan Lohse's digitization of Kodak 5219](https://github.com/JanLohse/spectral_film_lut/blob/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut/data/negative_film/kodak_5219.py) with the published 800T graphs. For each graph I used eight equally spaced exposure positions for fitting and checked the seven midpoints between them. Each score combines the 21 midpoint readings across the three channels.

| Prediction | Cs41 RMS error | Cs2 RMS error |
|---|---:|---:|
| 5219 on the printed log exposure scale | 0.177 D | 0.044 D |
| 5219 with one fitted exposure offset shared by the three channels | 0.063 D | 0.041 D |
| Smooth interpolation of the eight readings per channel from the corresponding 800T panel | 0.008 D | 0.008 D |

**These errors describe agreement with a printed graph.** The largest interpolation discrepancy was about 0.02 D. Moving the sampling position by two pixels and varying the color cutoff changed individual readings by up to about 0.02 D. Further decimal places would give a false sense of precision. The smaller error shows we can preserve the published curve shape. The midpoint readings come from the same drawn lines, with no independent negative or photograph involved.

The 5219 file specifies Status M densitometry. The upper 800T panels do not specify the reader response. Differences in measurement, curve digitization, exposure origin and processing can all contribute to the comparison. The fitted shift has no direct interpretation as film speed. I found no original numeric step table, repeat runs or batch variation for the chart.

<details>
<summary>Reproduce the chart comparison</summary>

Use the [1,200 × 1,200 chart](https://i0.wp.com/emulsive.org/wp-content/uploads/2020/12/06-21-step-Sensitometric-Characteristic-Curves-.jpg?resize=1200%2C1200&ssl=1) from the article above. Set `CHART` to the local file path. With the research data installed, source `env.sh` from the project root in Bash and run the following with `"$PY"`. The WebP used here has SHA-256 `5685fdb78240c8b8e3a25d2a9f182d472b1c1b45d4dc99634e7d70d7d1d15e12`. Image servers may return a different encoding.

Read the top log exposure axis from −4 to +1. The vertical axis spans 0 to 3.5 D. Use the median height of each colored line in a three-pixel strip. Discard the legend below the first group of colored pixels.

```python
import os
import numpy as np
from PIL import Image
from scipy.interpolate import PchipInterpolator
from scipy.optimize import minimize_scalar
from research.check_material import external

image = np.asarray(Image.open(os.environ["CHART"]).convert("RGB"), dtype=float)
assert image.shape == (1200, 1200, 3)
curves = external("negative_film/kodak_5219", "sensiometric_curve")

def kodak(x):
    return np.column_stack([np.interp(x, list(c), list(c.values())) for c in curves])

def read_panel(left, right, log_h, shift=0, cutoff=40):
    x = round(left + (log_h + 4) * (right - left) / 5) + shift
    strip = image[:545, x-1:x+2]
    density = []
    for i in range(3):
        others = np.delete(strip, i, axis=2).max(axis=2)
        y = np.nonzero(strip[:, :, i] - others > cutoff)[0]
        center = np.median(y[y < y.min() + 16])
        density.append((541.6 - center) * 3.5 / 484.4)
    return np.array(density)

for label, left, right in [("Cs41", 86.6, 563.9), ("Cs2", 666.3, 1141.6)]:
    x = np.arange(-3.25, 0.26, 0.25)
    d = np.array([read_panel(left, right, h) for h in x])
    fit, test = slice(None, None, 2), slice(1, None, 2)
    def loss(offset):
        return np.mean((kodak(x[fit] + offset) - d[fit]) ** 2)
    offset = minimize_scalar(loss, bounds=(-0.5, 0.5), method="bounded").x
    smooth = PchipInterpolator(x[fit], d[fit])
    print(label, "density rise", d[x == -0.5] - d[x == -2.5])
    for prediction in (kodak(x[test]), kodak(x[test] + offset), smooth(x[test])):
        err = prediction - d[test]
        print("RMS", np.sqrt(np.mean(err**2)), "peak", np.abs(err).max())
    print("sampling sensitivity", max(
        np.max(np.abs(read_panel(left, right, h, dx, cutoff) - row))
        for h, row in zip(x, d) for dx in (-2, 0, 2) for cutoff in (30, 50, 70)))
```

</details>

## What each source can support

| Property | Available evidence | Confidence and limit |
|---|---|---|
| Neutral tones and channel balance through exposure | The two 800T graphs above, including their shadow floor and highlight flattening | Strong for the shapes shown in that test. The three readings include the mask and overlapping dye absorption. They cannot be used directly as three independent dye quantities. |
| Color under other lights | [Kodak's 5219 sheet, pp. 3–4](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-VISION3-5219-7219-technical-information.pdf#page=3) gives spectral sensitivities and normalized dye spectra for the related motion picture material. | A useful starting assumption. I found no equivalent 800T-specific sensitivity, mask and Cs41 dye spectra. A gray wedge under tungsten cannot predict saturated LED colors uniquely. |
| Grain and fine detail | The same Kodak sheet gives contrast transfer by spatial frequency and RMS granularity measured through a 48 µm aperture. | A reference for scale. I found no corresponding 800T Cs41 measurements of grain strength by density, spatial frequency and channel correlation. One aperture cannot determine grain size and shape. |
| Halation | [CineStill describes light returning from the base or pressure plate](https://help.cinestillfilm.com/hc/en-us/articles/360029185291-What-is-Halation). Its examples show the color and conditions. | The mechanism and qualitative behavior are well supported. The fraction returned and its distribution by distance and wavelength remain estimates. Kodak's current 5219 sheet describes an anti-halation undercoat, so copying its optical response would be especially uncertain. |

Two reference libraries in our study data illustrate the distinction. [Spektrafilm](https://github.com/andreavolpato/spektrafilm) 0.3.3 includes a 500T profile. In [Fotufilm's stock files](https://github.com/DhaliwalX/fotufilm-engine/tree/042e6055ac5a8db8ed690f99490fc9a409be573b/Sources/FotufilmCore/Stocks), the 800T and 500T entries have identical spectral arrays, top-level curves, grain size, grain strength and grain density profiles. They differ in development and halation settings. The [optical construction is explicitly inferred](https://github.com/DhaliwalX/fotufilm-engine/blob/042e6055ac5a8db8ed690f99490fc9a409be573b/docs/layered-transport.md). Counting these as separate measurements of 800T would overstate the evidence.

## Checks we can make without shooting film

1. **Test the negative before the finish.** Compare the existing 5219 reference, a shared exposure shift and an 800T-specific development curve. Predict what a densitometer would read through the modeled base and dyes using the approach in [our material checks](check_material.py). State any assumed reader response. Check the toe, midtones and shoulder separately. Reserve Cs2 as a process comparison. Keep push and pull curves open.
2. **Preserve the difference between tungsten and daylight.** [RAW import](../filmcomputer/photo.py) uses camera white balance. [Spectral exposure](../filmcomputer/spectra.py) uses D55 normalization, and the 3200 K source in [the negative path](../filmcomputer/material.py) illuminates the enlarger. Explicitly model the light at capture. Check a neutral card under tungsten and daylight with the same print settings. Once a file has been white-balanced or a lamp has clipped, the original spectrum or intensity may be unrecoverable.
3. **Check real scenes separately.** The [CS-413 project](https://github.com/cs-413-cinestill/800t-emulation) links a [public folder](https://drive.google.com/drive/folders/1o8s59JwpYBfTTskVF3c7DCLGVQAuGsFa?usp=drive_link) with 36 film TIFFs and 47 Panasonic RAWs. I verified the file counts only. Confirm scene matches, exposure, processing, scanner settings and reuse terms before fitting. The project's [halo code](https://github.com/cs-413-cinestill/800t-emulation/blob/main/halo.py) applies a chosen tint. Use the originals for comparisons. A [second study](https://arxiv.org/abs/2411.15967) reports 41 raw pairs, but [its repository](https://github.com/mikasenghaas/sillystill) marks the dataset download as pending.
4. **Separate texture from the scan.** [Analog.Cafe's comparison](https://www.analog.cafe/r/the-biggest-film-test-and-a-new-film-inversion-app-h4w9) includes a color chart at −2, 0 and +2 stops. Gray and brightness corrections limit what it tells us about absolute balance. Its [16-bit 800T scan](https://www.analog.cafe/r/sample-35mm-film-scan-tiff-file-sfqt) requires a free account and samples about 18 µm per pixel at 1,408 dpi. Use it for large-scale appearance. For better documented scans, compare channel profiles around isolated lamps, edge contrast and noise in flat areas of matched density. Keep scanner blur, sharpening, lens flare and inversion in the uncertainty estimate.

For a future candidate, reserve whole scenes and lighting conditions before fitting. Fix the print or scan conversion across those scenes. Report density errors, color differences on matched patches, halo profiles and grain statistics separately. Agreement with one scanner supports a claim about that workflow. An independent documented dataset could support stronger claims without our own camera.

This study informs [stock priorities 1–3](../Film-Computer-Strategy.md#film-stock-priorities) and the [grain and halation proposal](Grain-and-halation.md). E100 and Provia remain first. Physical validation and Adaptive detail preservation remain [deferred](../Film-Computer-Strategy.md#nice-to-have).

## Initial implementation (`cinestill800t-v1` · 17 December 2026)

[filmcomputer/stocks.py](../filmcomputer/stocks.py) adds CineStill 800T without altering any frozen renderer file or existing stock fingerprint.

- **Sensitometry.** The 17 Cs41 chart samples (−3.50 to +0.50 log exposure at 0.25 intervals, chart SHA-256 `5685fdb78240c8b8e3a25d2a9f182d472b1c1b45d4dc99634e7d70d7d1d15e12`) are inverted through Beer–Lambert Status M densitometry against `kodak_vision3_500t` dyes and base, centered at EI 800 (`h0 = −1.3853 − log10(800/500)`) with a C¹ exponential shoulder matching Vision3 500T's ceiling ratio. Held-out midpoint Status M RMSE is **0.0027 D** overall (toe 0.0022–0.0029 D, midtones 0.0018–0.0037 D, shoulder 0.0022–0.0026 D).
- **Tungsten balance and lab print.** Layer exposure normalizes to a 3200 K blackbody reference, while Portra Endura enlarger filtration balances a 4600 K practical-light lab channel by default (`Balanced`) so tungsten/night scenes preserve clean highlights with cool shadows and daylight frames render authentically cool while remaining neutralizable within the `±0.60` Warmth strip (`+0.585`). Selecting **One-light** (RAW only, in [filmcomputer/balance.py](../filmcomputer/balance.py)) decodes RAWs with fixed daylight white balance (`use_camera_wb = False`) across all stocks and switches CineStill 800T's enlarger to strict 3200 K; all six manual Wratten spectral filters (including `85B` and `80A`, normalized to each stock's reference white) are unlocked across all non-Neutral stocks.
- **Optics, halation and grain.** Emulsion scatter and adjacency (`scatter_um=(3.41, 2.84, 2.49)`, `tail_um=(11.03, 7.27, 7.23)`, `tail_fraction=(0.506, 0.352, 0.430)`, `inhibition=(0.345, 0.166, 0.245)`, `inhibition_um=22.1`) are fitted to Kodak 5219 MTF (held-out RMSE R 0.023, G 0.003, B 0.006). Remjet-free halation uses red-dominant backing return weights `(0.34, 0.032, 0.002)` at `return_um=105 µm` (uniform-field-preserving and strictly bounded through `halation=2.0`). Pixel-area grain (`grain_um=4.2`, `concentration_rms=0.052`, `correlation=0.68`) is scaled to the published Kodak 5219 vs Portra 400 48 µm RMS granularity ratio.
- **Limits.** Vision3 500T sensitivities, dyes and base are a starting assumption for 800T in C-41; remjet-free halation weights/radius, grain size/correlation and 4600 K lab filtration remain modeled hypotheses. Physical photographic validation and Adaptive detail preservation remain [deferred](../Film-Computer-Strategy.md#nice-to-have).
- **Private log.** Run `000014` recorded `cinestill800t-v1` alongside all seven existing stocks and confirmed all 83 prior proofs match the preceding accepted run (`000006`) byte for byte.

## Lab Timing and halation calibration (`cinestill800t-v2` · 17 December 2026)

Visual review of 20+ night, neon, fluorescent and twilight RAWs showed that the fixed 4600 K `Balanced` enlarger (only `+36 mired` cooler than D55, 27% of the way to 3200 K's `+131 mired`) paired with camera auto-WB flattened tungsten warmth and suppressed fluorescent green tint, while the initial `return_fraction = (0.34, 0.032, 0.002)` sat slightly soft at the global default `0.7` halation slider on real RAW highlight headroom (`+4.8` to `+5.7` stops above mid-gray).

- **True Lab Color Timing (`40%`) on RAWs.** In `Balanced` mode, CineStill 800T now decodes RAWs on the fixed daylight gate (`use_camera_wb = False`, `use_auto_wb = False`) and solves per-frame Portra Endura enlarger filtration *after* film development using the RAW's closed-form `daylight_wb / camera_wb` Rec.2020 ratio (`scene_wb`) scaled by `LAB_TIMING = 0.40` (removing 40% of the shift and retaining 60% of the natural tungsten shift, fluorescent tint and real toe/shoulder crossover). `One-light` remains `0%` timing (strict 3200 K). Non-RAW images without `daylight_wb` metadata fall back to `4050 K` (`+65 mired`, the perceptual mired midpoint between 3200 K and D55). No new UI controls are added; `.fcp` bundles bump to `0x46435005` so iPad solves the identical enlarger filtration on device via `pad_stock_timed`.
- **Halation return calibration.** Base `return_fraction` is scaled from `(0.34, 0.032, 0.002)` to `(0.48, 0.045, 0.003)` so the unchanged global default `0.7` slider yields `33.6%` red / `3.15%` green return (matching the previous `1.0` sweet spot and staying strictly bounded at `0.96 < 1.0` at slider `2.0`).
- **Neutral print honesty & preservation.** No synthetic green cast is baked into the neutral enlarger; Portra Endura optical prints remain optically honest, fluorescent green is preserved via the daylight-gate RAW light, and `Tint` stays user-controlled. `cinestill800t-v1` remains preserved in [filmcomputer/stock_versions.json](../filmcomputer/stock_versions.json), and all seven other stock hashes and frozen renderer modules remain untouched.
- **Private log.** Run `000015` (experimental candidate) recorded `cinestill800t-v2` alongside all seven existing stocks; all 83 prior proofs for the other seven stocks match run `000014` byte for byte.

## Spectral layered-transport halation (`cinestill800t-v3` · 17 December 2026)

[filmcomputer/halation.py](../filmcomputer/halation.py) builds on `cinestill800t-v2` (keeping its 40% Lab Color Timing on RAWs, 4050 K non-RAW fallback, and default-`0.7` halation calibration) by replacing the two-Gaussian per-channel RGB mix with spectral layered-transport halation, without modifying any frozen renderer file (`material.py`, `spectra.py`, `optics.py`, `fast.py`, `fast_kernel.cpp`, `grain_v2.py`, `grain_sampling.py`) or any prior stock hash.

- **Layered-transport stack & `0.7` slider calibration.** Models downward Beer–Lambert attenuation through the unprocessed stack (Blue AgBrI → Yellow Carey Lea filter → Green AgBrI → Red AgBrI), a `127 µm` clear CTA base (`n = 1.485`, `θ_c = 42.3°`, `r_c = 231.4 µm`) with exact unpolarized Fresnel + total internal reflection plus diffuse pressure-plate bounce (`σ = 230 µm`), and upward reverse-order back-exposure (Red first) with oblique Beer–Lambert capture `(1 − T^sec) / (1 − T)`. Under the 3200 K tungsten reference, `1.0×` physical return is `f = r / (1 + r) = (0.323, 0.034, <1e-5)` (inside the `20–35%` physical triacetate TIR range). Setting `DEFAULT_SLIDER = 0.7` maps the unchanged default slider to `1.0×` physical return (matching `v2`'s `33.6% / 3.15%` calibration) while staying strictly bounded at slider `2.0` (`57.7%` red).
- **Pre-integrated LUTs & separable TIR PSF.** Exploiting linearity, `tbl_tir` and `tbl_plate` are pre-integrated across all 81 wavelength bands into `38 × 38` chromaticity tables (respecting active Wratten lens filters and Stock Lab sensitivity shifts). The softened Fresnel+TIR radial PSF is fitted with a strictly non-negative 5-term constrained separable Gaussian sum (`sum(w) = 1.0`, max `σ = 322.7 µm`, 2.7% radial L2 error) so Python reference (`detail.py`), compiled C++ (`stocks.py` / `preview.py`), Mac Metal (`preview.metal`), iPad C++ (`Render.cpp`), and iPad Metal (`Preview.metal`, `.fcp` schema `0x46435006`) share the exact same separable blur primitive without 2-D FFTs.
- **Verification & preservation.** Direct 3200 K flat-field invariance is exact (`≤ 1.1e-16`); pre-development halo scaling is strictly linear (`≤ 1.8e-7`); exact FFT vs. 5-term separable mean absolute difference on public RAWs (`p18`, `p36`) is `0.00017–0.00033`. Prior `cinestill800t-v1` (`f15b51b`), `cinestill800t-v2` (`979328a`), and the transient pre-merge draft (`786ab5a`) remain preserved in [filmcomputer/stock_versions.json](../filmcomputer/stock_versions.json) and `.stock-archive/`.
- **Limits.** Unprocessed layer absorption optical densities, turbidity, yellow-filter cutoff, internal scatter fraction, emulsion blur sigma, pressure-plate reflectance, and the 40% lab-timing fraction remain modeled hypotheses. RGB inputs retain metamerism and highlight-clipping limits. Physical photographic validation and Adaptive detail preservation remain [deferred](../Film-Computer-Strategy.md#nice-to-have).
- **Private log.** Run `000017` records `cinestill800t-v3` (superseding pre-merge run `000016` and `v2` run `000015`).

## Multi-bounce halation tail (`cinestill800t-v4` · 18 December 2026)

Visual critique against 12 verified 35 mm CineStill 800T frames on Lomography showed `cinestill800t-v3` matched normal handheld night radius (`1.5–1.8%` vs. `1.2–2.2%`), spectral selectivity, and hue, but hit a super-exponential Gaussian cliff around `~2.0–2.7%` on extreme `+8–10 EV` lamps (vs. `3.0–4.5%` on real 35 mm long exposures) because `v3` modeled only a single bounce and truncated `radial_kernels` at `1.06 mm` (`base_radial_od_per_mm = 0.55`, `max σ = 322.7 µm`).

- **Multi-bounce radial PSF (`MB-Mod`).** [research/spectral_halation.py](spectral_halation.py) extends the `127 µm` CTA base PSF out to `4.5 mm`, lowers `base_radial_od_per_mm` from `0.55` to `0.25`, sums coherent specular bounces `k = 1..4` (`specular_bounce_reflectance = 0.12`), and applies the exact infinite diffuse emulsion-base re-scatter series `K_spec / (1 - ρ K_1)` (`diffuse_rescatter = 0.30`), with `plate_sigma_um = 340.0 µm`. [filmcomputer/halation.py](../filmcomputer/halation.py) stores a float32-stable, strictly non-negative **8-term** separable Gaussian fit (`|w| ≤ 4.0`, `sum(w) = 1.0` exact, `min/peak = +1.32e-5`, `1.93%` radial L2 error, `0.013 dex` log10 RMSE across 4.5 decades, `max σ = 1457.0 µm`).
- **Pure linear physics & unchanged calibration.** The exact 3200 K return (`32.3%` red / `3.4%` green), `DEFAULT_SLIDER = 0.7`, 40% Lab Timing, 4050 K fallback, and all seven frozen stock hashes are unchanged. No RAW highlight-clipping heuristic was added; on clipped single-exposure night RAWs, raising the existing Halation slider to `1.0–1.4` provides stronger bloom manually while keeping unclipped HDR photos strictly linear.
- **Self-scaling & daylight behavior.** On a synthetic 36 mm HDR point ramp at `0.7`, visible radius (`ΔR ≥ 15`) is `0.00%` at `+2 EV`, `1.30–2.04%` at `+4–6 EV`, and `3.06–4.07%` at `+8–10 EV` (vs. `2.41–2.69%` in `v3`). Peak daylight edge bleed drops slightly (`p17` `dR` max `167.2 → 155.4`, `p04` `65.4 → 63.6`).
- **iPad `.fcp` schema & tiling.** `.fcp` schema bumps from `0x46435006` to `0x46435007` to write a variable `tirCount` prefix (`native/iPad/prepare.py`, `Material.hpp`, `Render.cpp`, `Preview.mm`). `Preview.mm` also floors `tileBudget` above `2 * pad + 256` when `2 * pad >= 1024` so high-resolution 1:1 CineStill 800T zooms do not collapse to `32 × 32` tiles.
- **Preservation & private log.** Prior `cinestill800t-v1`, `cinestill800t-v2`, `cinestill800t-v2-spectral-draft`, and `cinestill800t-v3` (`8ebe052`) remain preserved in [filmcomputer/stock_versions.json](../filmcomputer/stock_versions.json) and `.stock-archive/`. Private log run `000018` records and verifies `cinestill800t-v4`: `83/83` other-stock PNGs are byte-identical to runs `000014` and `000017`, `5/5` plain/effects-off `cinestill800t` PNGs match `000017`, and `8/8` spatial crops change.

## Nominal `1.0` finish baseline (`cinestill800t-v5` · 18 December 2026)

- **Mathematical `1.0` defaults across all stocks.** Global `Finish` defaults move from `(grain=0.7, halation=0.7, diffusion=1.0)` to `(1.0, 1.0, 1.0)` across Python ([darkroom.py](../filmcomputer/darkroom.py), [__main__.py](../filmcomputer/__main__.py)), Mac ([Engine.swift](../native/Engine.swift)), and iPad ([Session.swift](../native/iPad/Sources/Session.swift)) so `1.0` represents the direct `1.0×` mathematical baseline (fitted MTF, nominal RMS granularity, and backing return) on every stock.
- **Direct `1.0×` physical halation on CineStill 800T.** [filmcomputer/halation.py](../filmcomputer/halation.py) sets `DEFAULT_SLIDER = 1.0` so slider `1.0` maps directly to `1.0×` physical remjet-free return (`32.3%` red / `3.4%` green at 3200 K, strictly bounded through slider `2.0` at `48.9%` red) with no `/ 0.7` rescaling. At default `1.0`, CineStill 800T halation is bit-identical to `v4` at `0.7`.
- **Saved-edit preservation.** Existing `.film.json` recipes keep their explicit `finish` values, and Mac/iPad `Edit` decoders preserve legacy non-CineStill `0.7` edits while rescaling pre-`v5` CineStill `halation` by `/ 0.7` once on load (`finish_scale` / `finishScale`) so saved edits render identically.
- **Preservation & private log.** `cinestill800t-v4` is snapshotted in `.stock-archive/` and retained in [filmcomputer/stock_versions.json](../filmcomputer/stock_versions.json); all seven other stock hashes remain unchanged. Private log run `000019` records and verifies `cinestill800t-v5`: `83/83` other-stock PNGs and `5/5` plain/effects-off `cinestill800t` PNGs match `000018` byte for byte, while `8/8` spatial `cinestill800t` crops change (evaluated at the pinned log's fixed `halation = 0.7`, now `0.7×` physical return).
