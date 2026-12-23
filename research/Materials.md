# Film Computer · Materials and rendering evidence

## What a setting does

The renderer starts with an existing photograph in linear Rec.2020. One independent meter reading sets the input anchor. The slide profiles retain the original calibration that maps a neutral 18% exposure to linear sRGB 0.18 in Lab Scan. Lightbox uses that same exposure and lets film density lower the displayed gray. The same exposure shift moves a scene to a different part of the selected characteristic curves.

| Material | Exposure and finish | Intended use |
|---|---|---|
| Neutral | Reference display shoulder with matched luminance and a chroma shoulder at the output boundary | Separate editing effects from the material |
| Negative | Portra 400 or CineStill 800T (Vision3 500T + Cs41 curves) → developed dye concentrations → tungsten enlarger with three overlapping filter bands → Portra Endura profile → D50 reflected print | Examine independent film exposure, paper exposure and filtration across daylight and tungsten C-41 negatives |
| Reversal | Selected slide profile (default Ektachrome 100) → positive dye concentrations → D50 transmitted light | Examine the tighter exposure range without paper |
| Original | Authored spectral sensitivities, dye curves and absorption bands → direct positive viewing | Explore cooler shadows, warm highlights and a broad shoulder without a physical-stock target |

Positive paper EV increases exposure on the paper, darkening the finished negative print. Paper has no effect on the other materials. Two independent color controls have first-order calibration in stops at gray. On the negative they alter the enlarger spectrum. On the positives they shift the relative layer exposure. A print can recover middle gray after changing negative exposure while retaining a different toe, shoulder and crossover.

### Viewing a developed slide

The [viewer](../filmcomputer/slide_view.py) keeps the existing layer offsets, sensitivities, dye curves, spatial effects and Lab Tech decision. It integrates the transmitted spectrum in 81 bands from 380 to 780 nm. **Lightbox** adapts to D50 before multiplying the observer weights by the base transmission. **Lab Scan** adapts to D50 through the clear base. Both apply the image dyes and the same display gamut mapping. Lab Scan represents a white balance convention and models no particular lab or scanner.

| Stock | Clear base transmission under D50 | Lightbox display Y for 18% input | Lab Scan display Y for 18% input |
|---|---:|---:|---:|
| Ektachrome 100 | 78.89% | 14.20% | 18.00% |
| Provia 100F | 81.24% | 14.62% | 18.00% |
| Velvia 100 | 74.31% | 13.38% | 18.00% |
| Kodachrome 64 | 67.08% | 12.06% | 18.00% |

The clear patch has zero image dye. Transmission uses CIE 1931 luminance relative to the bare lamp. The two display columns use linear sRGB luminance relative to display white. These are model checks. Absolute lamp brightness, viewer adaptation, paper and physical film samples remain outside this comparison.

Accelerated previews and iPad use a three-by-three projection from the same linear XYZ lookup before gamut mapping. [Tests](../tests/test_slide_view.py) compare the projection to the spectral weights at every wavelength and check replay, filters, grain, crops and Stock Lab. Recipes with `slide_view` set to `lightbox` identify the new viewer and renderer hash. An omitted key keeps the old Lab Scan hash. The earlier tables below use the original clear-film white.

### Revision 1 · 15 December 2026

**Hold the current look.** The [stock register](../filmcomputer/stock_versions.json) names the six current materials and the Neutral control. The first private snapshot corresponds to [2c6caef](https://github.com/iamduo/fc/commit/2c6caef516d1dfdf287f5b693b5cd7cfe470ab08). It records the Python and package versions and preserves the renderer and external profiles locally. Follow the [rollback instructions](../README.md#stock-history-and-rollback) to recover an earlier export. No optical or color parameters changed.

**What survives the gray match?** Each row gives reference output luminance as a percentage of display white. The inputs are uniform neutral patches at fixed exposures relative to 18% gray. We bypassed the Lab Tech, filtration and spatial effects. Each slide passed through its own layer sensitivities, density response and absorption before D50 viewing.

| Material | −2 EV | −1 EV | 0 EV | +1 EV | +2 EV |
|---|---:|---:|---:|---:|---:|
| Neutral | 4.50 | 9.00 | 18.00 | 32.76 | 50.56 |
| Ektachrome 100 | 1.63 | 6.41 | 18.00 | 39.49 | 68.39 |
| Provia 100F | 1.86 | 6.47 | 18.00 | 42.68 | 75.84 |
| Velvia 100 | 0.93 | 5.33 | 18.00 | 46.64 | 82.18 |
| Kodachrome 64 | 1.74 | 6.36 | 18.00 | 39.46 | 67.70 |

The curves agree at the anchor and diverge elsewhere. This diagnostic measures our equations. It cannot establish real stock accuracy or show how much character a different calibration might reveal. To reproduce from the [local environment](../env.sh), run the following from the project root in Bash.

```bash
source env.sh
"$PY" - <<'PY'
import numpy as np
from filmcomputer import material, spectra
from filmcomputer.types import SLIDES
patches = .18 * 2.**np.arange(-2, 3)[:, None] * np.ones((1, 3))
for stock in ('neutral', *SLIDES.values()):
    rgb = material.forward(patches, stock)
    print(stock, np.round(100 * rgb @ spectra.SRGB_TO_XYZ[1], 2))
PY
```

**Priority 1 result.** The [revision 1 comparison](Slide-character.md) found substantial differences in reds and highlight separation even with the same gray anchor. Keep the anchor and both released profiles. Removing the offsets without an independent exposure reference would confound the profiles' different exposure origins with a stock difference. Keep each candidate in the [private visual log](../README.md#private-visual-log). The [physical pilot](Physical-validation.md) is deferred.

**Replay evidence.** The archived renderer reproduced 14 small PNGs byte for byte using the current environment. Each material ran once through each rendering path at a 192-pixel long edge. Each slide used the 81C filter. The older four-material study used the pre-slide-expansion source. Its integrity checks passed using that source. Keep those results separate from this baseline.

### Using film archives

Use published photographs to choose questions for our own RAWs. [Lomography's Ektachrome 100 (120) gallery](https://www.lomography.com/films/871924420-kodak-ektachrome-100-120/photos) offers filters for film, photographer, camera, lens and date. Prefer comparisons by the same photographer in similar light. Look for the exact emulsion generation, format, exposure, processing, scan and editing notes. Mark missing details as unknown. One [photographer's film index](https://www.lomography.com/homes/mapix/films) lists Ektachrome 100 (120), 100 Plus, E100 VS and a cross-processed expired stock. Keep distinct emulsions and processes separate.

**Example.** [Mark Darragh's landscape comparison](https://viewcameraaustralia.org/2020/07/30/review-of-kodak-ektachrome-e100-4x5-sheet-film-by-mark-darragh/) used the same scan settings for two sheet films. He describes warmer Provia in some scenes and notes small exposure differences in the field. [Ahsan Abbas's studio comparison](https://www.ahsanabbas.com/journal/ishote100vsprovia100fthisiswhatifound) held shutter speed and aperture fixed under strobes and describes warmer E100. The two accounts motivate a test of neutral highlights and skin under different lights. They cannot isolate the cause of the difference or establish a universal warming correction.

**What to take from each example.** Record the link, stated conditions, observation, plausible alternative explanations and one prediction to test. Compare multiple independent photographers, including ordinary results. Popularity, recurring subjects and one lab's scanning choices can skew a gallery average. A negative scan and a darkroom print have different finishes. A slide scan includes the scanner's response. Web images alone cannot determine spectral sensitivities, density curves, grain size or halation radius.

Use links and original observations. [Lomography's terms](https://www.lomography.com/about/terms) prohibit scraping and crawling without explicit consent. Keep archive photos out of the repository, training data and product unless the intended use has been cleared. Use permissioned matched pairs where available and report the workflow they actually represent.

### Slide options and filter calibration

The Reversal family selects separate Ektachrome 100, Provia 100F, Velvia 100 or Kodachrome 64 response curves, dye absorption, base and spectral sensitivity. These options share a provisional spatial model. The measurements in the original four-material study used Ektachrome 100 without filtration. They do not validate the additional profiles.

### Lens filters

The [filter case](../filmcomputer/filters.py) offers three warmer and three cooler choices on slide film. They are illustrative research models. Each curve approximates a typical production coating. The glass colors show the uncorrected transmission under D55 through the existing CIE observer, adapted to sRGB and rounded to eight bits. The image uses the compensated spectral exposure instead. No RGB overlay enters a proof or export.

The five additions use approximate readings of diffuse density at 10 nm intervals from 400 to 700 nm. Sources are Kodak’s [81 series](https://www.kodak.com/content/products-brochures/Film/Light-Balancing-Filters-81-Series-Spectral-Transmittance.pdf), [82 series](https://www.kodak.com/content/products-brochures/Film/Light-Balancing-Filters-W2-82-series.pdf), [85 series](https://www.kodak.com/content/products-brochures/Film/Color-Conversion-Filters-85-Series-Spectral-Transmittance.pdf) and [80 series](https://www.kodak.com/content/products-brochures/Film/Color-Conversion-Filters-W2-80-series.pdf). We interpolate density onto the 5 nm mesh and extend the nearest endpoint. [Kodak’s exposure tables, pages 33–34](https://www.kodak.com/content/pdfs/motion/Kodak-Motion-Picture-Products-Price-Catalog-US.pdf#page=33) supply the fixed compensation, applied once. Reading precision is limited by line width, especially for 85B at the short-wave edge. Independent measurements and distribution review remain open.

These are optional lens settings. They leave the stock profiles and registered defaults intact. Recipes for the five new filters bind the stock renderer, lens implementation hash and filter code. Bare lens and 81C keep the original identities and the CLI still accepts `--filter-81c`. The test suite checks transmission, metering, preview and replay. Private comparisons on the pinned photograph check the visual effect separately from physical validation.

The optional 81C lens filter uses the green trace in [Kodak’s WRATTEN 2 81-series diffuse density chart](https://www.kodak.com/content/products-brochures/Film/Light-Balancing-Filters-81-Series-Spectral-Transmittance.pdf). The trace was interpolated to 5 nm intervals from 400 to 700 nm. The 380–395 nm and 705–780 nm bands hold the nearest endpoint. For each wavelength the filtered exposure uses transmission `10^(-density)` and a single +⅓ stop exposure correction from the [Kodak filter table, page 33](https://www.kodak.com/content/pdfs/Kodak-Motion-Picture-Products-Price-Catalog-US.pdf#page=33). The denominator retains the unfiltered D55 white. Lens filtration occurs before scatter, development and viewing. Metering uses the chosen unfiltered stock so the assistant preserves the intentional warmth. The estimated scene spectra and the typical chart limit physical accuracy. This research curve requires independent measurement or a distribution review before release.

The [research implementation](../filmcomputer/material.py) integrates negative transmittance and final viewing spectra separately using Beer–Lambert attenuation in 81 bands from 380 to 780 nm. It holds image buffers at float32 or higher, with double precision for spectral sums, control solving, curves and display calculations. Monotone piecewise cubic interpolation removes tiny profile reversals. Missing edge measurements use the nearest available data. The tungsten source is an idealized 3,200 K blackbody. Lamp power and filter offsets are calibrated once at nominal gray. Viewing adapts the clear film or paper support to the display white. The neutral path alone applies a digital luminance shoulder. All paths compress chroma about the luminance axis at the final display boundary.

[Analytical control derivatives](../filmcomputer/derivatives.py) are available through `linearize(rgb, material, controls, spectrum=k)`. It returns an image and the derivative of each output primary with respect to film EV, print EV, warmth and tint. A central-difference check on 300 random colors, four materials and all three priors had maximum absolute derivative error 8.1 × 10⁻¹⁰. This check covers smooth regions. Clipping boundaries can have one-sided slopes.

## How RGB ambiguity is handled

[The spectral model](../filmcomputer/spectra.py) uses positive maximum-entropy spectra on a 703-node chromaticity mesh under an adapted CIE 1931 observer. Three nodes lie outside the sampled spectral locus and move 1% toward equal RGB. The remaining 700 nodes satisfy the input tristimulus constraint to numerical precision. Inside each triangle, linear interpolation of spectra commutes with integration against a film sensitivity curve. Each pixel can therefore use the pre-integrated responses without allocating an 81-plane image. Intensity remains independent of chromaticity.

Prior 0 is smooth under D55. Priors 1 and 2 favor broad peaks at 447 and 610 nm, or 505 and 635 nm, respectively. All three use identical observer targets. The assistant can compare their effect on the decision. The final render uses prior 0. The observer cannot recover actual camera sensitivities, the true spectrum or the probability of a given illuminant.

The following diagnostic isolates the cost of missing spectral information. It illuminates 24 BabelColor Average reflectance spectra from Colour with D55 and two synthetic lights having the same tristimulus white. It compares the direct spectral layer exposure against the one reconstructed from the corresponding RGB. Both paths then use the same development and viewing equations. Reflectances are resampled linearly with constant ends. These ΔE₀₀ values measure disagreement within a model.

| Material | D55 median / p95 | Stress light 1 median / p95 | Stress light 2 median / p95 |
|---|---:|---:|---:|
| Negative print | 1.56 / 4.38 | 4.37 / 7.33 | 8.38 / 16.47 |
| Reversal | 1.28 / 4.59 | 3.59 / 8.38 | 9.66 / 17.68 |
| Original | 0.37 / 2.75 | 1.46 / 3.08 | 2.31 / 4.65 |

The largest stress-light differences are much greater than the numerical approximation error below. Real lamps and measured camera spectral sensitivities remain important validation targets.

## Spatial formation and checks against chart data

[The spatial model](../filmcomputer/optics.py) derives pixel pitch from the long side of the virtual film gate. Each layer receives core and broad optical scatter, followed by two weak backing returns strongest in red. Both operations preserve a uniform exposure. Spatial development uses a bounded inhibitor response. A correlated, density-dependent noise field perturbs dye concentrations **before** paper or slide viewing. Philox counters give each pixel a reproducible noise sample. The variance model integrates a Gaussian cloud over the pixel aperture. A new output size changes the grain realization. A downscaled full-resolution proof is preferable for judging grain placement.

[The measurement program](check_material.py) reads independent digitizations of manufacturer plots from local data files. The digitizations may share underlying charts with the renderer profiles. The densitometry test fits a single log-exposure origin to alternating samples. The other samples measure the discrepancy with no channel or contrast refit. The most useful residuals are below.

| Diagnostic | Red | Green | Blue |
|---|---:|---:|---:|
| Negative Status M density RMSE, 100 samples | 0.0187 | 0.0493 | 0.0521 |
| Paper Status A density RMSE, 50 samples | 0.0182 | 0.0170 | 0.0147 |
| Digitized negative modulation at 40 cycles/mm | 0.4997 | 0.7466 | 0.7497 |
| Simulated negative modulation at 40 cycles/mm | 0.4923 | 0.7521 | 0.7496 |
| Modulation RMSE at seven other frequencies | 0.0078 | 0.0133 | 0.0094 |

The negative base spectrum differs from the digitized minimum-density curve by 0.00136 RMS density units. At nominal gray the difference from the chart’s midscale neutral is 0.0824 RMS. Actual chart exposure equivalence is uncertain. The largest sampled negative density error is 0.0943 in blue. The chart exercise does not establish print or reversal fidelity.

For layer spread, a small-signal fit uses the digitized negative curves at 5, 10, 20, 30, 40, 50, 60 and 70 cycles/mm. The replay uses sinusoidal intensity at ±8% around 18% with 2 µm pitch, grain off, diffusion and halation at 1. Additional checks at 8, 15, 25, 35, 45, 55 and 65 cycles/mm sample the same curves. They are interpolation checks. Reversal and original spatial coefficients, the noise model and the absolute halation amounts remain authored hypotheses.

## Accelerated rendering

The [optional preview renderer](../filmcomputer/fast.py) builds [C++17 kernels](../filmcomputer/fast_kernel.cpp) locally with clang++. The result is cached in `.work/kernels`. The CPU path uses the same spectral sensitivity mesh, layer development stages, gate, spread functions and random counters. A 33³ grid of negative dye concentrations stores log paper exposures for the selected filtration. A separate 49³ grid stores log viewing XYZ for paper or positive dyes. The grids approximate the spectral contractions, leaving film exposure, density fluctuations, paper exposure and the final gamut shoulder as separate operations. When filtration changes the first grid is updated. For the additional slide stocks and 81C, the compiled viewing grid uses 81 samples per axis to reduce interpolation error. The original unfiltered paths retain their prior resolution for replay. A separate fingerprint identifies this path.

The [preview comparison](fast-checks.json) rendered 12 Phase 0A RAWs across all four materials at a 960-pixel long edge. The film offset varied by image from −1 to +1 stop. Paper exposure, warmth and tint varied with it. Each pair shared diffusion 1, halation 0.7, grain 0.7, a 36 mm gate and seed 137. The table uses the worst per-image p95 and the largest individual difference. Measured latency includes all spatial effects in a warm process, excluding decoding, semantic analysis, file output and interface updates.

| Material | Preview median, ms | Research median, ms | Largest p95 ΔE₀₀ | Peak ΔE₀₀ | 1,440-pixel slider median / p95, ms |
|---|---:|---:|---:|---:|---:|
| Neutral | 0.40 | 24.76 | 0.00001 | 0.00004 | 0.66 / 0.83 |
| Negative | 18.63 | 433.69 | 0.0324 | 0.0847 | 30.58 / 39.18 |
| Reversal | 16.28 | 293.68 | 0.0759 | 0.2576 | 26.32 / 29.04 |
| Original | 15.07 | 307.45 | 0.0318 | 0.1022 | 27.76 / 29.11 |

All 29,829,120 preview pixels were compared. No channel differed by more than one 8-bit sRGB code. At least one code changed on 982,621 pixels. In the reversal path 726 pixels differed in exact floating-point boundary membership. Maximum CIELAB hue difference was 0.655° at reference chroma ≥5. No samples exceeded 1 ΔE₀₀ or 1° of hue at that chroma. The slider sweep used 17 settings on p05 at 1,440 × 961, including changes in filtration. The first compilation in a separate run took roughly 0.75 seconds.

[The native comparison](fast-native.json) used p13 at 8,288 × 5,520 with one fixed negative recipe. In this paired run on the development Mac, the warmed accelerated render took **0.951 s** against **36.54 s** for the research path. RAW decode added 1.399 s. File encoding was not timed. Peak process memory was 2,788 MiB with both results resident for comparison. Of 45,749,760 pixels, 2,521,775 changed by one 8-bit code in at least one channel. Zero changed by more. On a stride-six grid of 1,271,440 samples, ΔE₀₀ p95 was 0.0256 and the largest value was 0.0504. These are single-machine observations under concurrent load. They establish neither a guaranteed export time nor identical pixels across implementations. The complete decode and render already exceeds two seconds before encoding.

## Reproduction and provenance

From the project root, use the local research environment.

```sh
source env.sh
"$PY" -m unittest discover -s tests -p 'test_material*.py'
"$PY" -m research.check_material
"$PY" -m research.check_fast
"$PY" -m research.check_fast --native
```

The [numerical record](material-checks.json) contains input hashes, fitted spatial coefficients and the per-frequency results. No external simulation code is imported by this renderer. The local data requirements are separate from the source implementation.

- Film and paper profiles by Andrea Volpato, © 2026, [Spektrafilm](https://github.com/andreavolpato/spektrafilm), [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The research installation supplies JSON profiles for Portra 400, Vision3 500T, Portra Endura, Ektachrome 100, Provia 100F, Velvia 100 and Kodachrome 64. The renderer reads these externally, makes in-memory endpoint fills and monotone curve adjustments, and uses its own lamp, reconstruction, development and spatial models. The profiles are not copied into this workspace.
- Negative curve digitization from Film Scan Calibration by OwlMightyCh, © 2026, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), supplied locally as `Portra400_datasheet_curves.json`. The source identifies Kodak E-4050, page 4. The test compares interpolated curve values.
- Densitometer, paper and modulation data from [Jan Lohse’s spectral_film_lut](https://github.com/JanLohse/spectral_film_lut/tree/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d), © 2026 Jan Lohse, [MIT](https://github.com/JanLohse/spectral_film_lut/blob/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/LICENSE). The test reads numerical literals without executing external source.
- CIE observer and daylight illuminants, and BabelColor Average reflectances, via the local [Colour](https://www.colour-science.org/) installation. The p05 rain photograph by ilia3101, p13 photograph by thoroughburro and the remaining development photographs have credits and licenses in the study source register.

A measured negative, print and reversal set with known capture, development and viewing conditions remains necessary to judge physical fidelity. No independent photographer preference result is implied by this numerical work.
