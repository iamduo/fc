# Stock-specific grain, diffusion and halation

**Priority 2 · 16 December 2026 · Revision 2 sampling and experimental slide calibration**

## Revision 2 default

New edits on Mac and the CLI use area-averaged grain at the original strength on all six films. The control stays at 0.70. Neutral is unchanged. Sampling and the Mac preview correction are automatic. Only the four slide strength estimates remain experimental. Old recipes without an explicit sampling choice follow their original renderer. The iPad renderer remains on revision 1.

The check isolated sampling by holding the original strength fixed, with no fitted slide multiplier. At the reference density, E100 granularity at 2 and 6 µm changed from 4.83 and 4.27 on revision 1 to 4.83 and 4.78 on revision 2. Across 14 flat-field comparisons including additional slide densities, the worst resolution mismatch was 1.08%. The maximum preview mismatch was 1.56% across the 60 format and size comparisons. Across 60 development images at two gates on six films, the largest frame-average luminance change was below 0.000009 on a 0–1 scale.

The private log preserved the baseline and intermediate trials. The new run changed the 48 native film crops with effects enabled and preserved all 35 plain and Neutral proofs byte for byte. Comparing against the combined experiment instead changed just the 32 slide crops. Both archived renderers matched across 66 replay comparisons.

## Revision 1 baseline

Keep the released profiles and spatial settings. The four slides share spatial parameters, yet the same amount of dye variation produces different visible grain after development and viewing. A test with each slide's existing **Grain** control brings the simulated granularity closer to a working target. The result still depends on pixel pitch. A universal change to grain strength would hide that problem.

## What to compare

In the [private visual log](../README.md#private-visual-log), **Inspect effects** opens a native crop with effects off on A and grain alone on B. Switch B between grain, diffusion and halation. Keep the stock, crop and film gate the same. **Compare grain** opens a second experiment. A uses the standard recipe and B changes only the Grain slider. Switch between 56 and 90 mm and inspect at the same screen scale. The full frame deliberately has all effects off.

Each experiment retains the standard proofs for every stock, with the same input, exposure, crops, seed and gates as the baseline. Extra proofs carry their own replayable recipes alongside the registered revision, profile and renderer hashes. The slider experiment introduces no new stock revision.

## Film data and assumptions

| Slide | Published RMS granularity | Density at the 48 µm measuring aperture |
|---|---:|---|
| [Ektachrome E100, Kodak E-4000, p. 3](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) | 8 | Gross diffuse visual density 1.0 |
| [Provia 100F, Fujifilm AF3-036E, p. 5](https://asset.fujifilm.com/www/ca/files/2025-06/8bbbafc1867715f408748487a2c93251/films_provia-100f_datasheet_01.pdf#page=5) | 8 | 1.0 above minimum density |
| [Velvia 100, Fujifilm AF3-202E, §19](https://asset.fujifilm.com/master/emea/files/2020-10/2f3c7f90a0b0c6e605e84f98b7d489c2/films_velvia-100_datasheet_01.pdf#page=8) | 8 | Gross diffuse visual density 1.0 |
| [Kodachrome 64 Professional, Kodak E-55, archived, p. 4](https://filmcolors.org/wp-content/uploads/2025/12/Kodak_Kodachrome-25-64-and-300-Professional-Film_E-55.pdf#page=4) | 10 | Gross diffuse visual density 1.0, 12× magnification |

These are single measurements of density variation. Grain size, shape, response at other exposures, color correlation and the spatial distribution of scattered or reflected light remain uncertain. The Kodachrome reference is historical. None of the slide targets apply to Portra, Original or Neutral.

**Model readout.** Solve for the neutral exposure at the specified density using the film base and dyes. Average transmitted light over each circular aperture before taking negative log base 10. Report 1,000 times the sample standard deviation of 4,096 non-overlapping aperture readings, excluding a border. D50 light weighted by the CIE luminance function approximates a visual densitometer. The experiment does not reproduce a manufacturer's full instrument, sample preparation or magnification.

## Grain experiment

Assume that Grain 1 corresponds to the published number and that the slider scales RMS approximately linearly. At 3 µm per pixel, take the mean across seeds 137–139 at Grain 1. Multiply 0.70 by the published number divided by this mean, then round the slider to two decimals. These are hypotheses about how to use the control. The manufacturers do not specify a setting for Film Computer.

| Stock | Simulated RMS at Grain 1 | Trial Grain | Working target at 0.70 | 2 µm standard → trial | 6 µm standard → trial |
|---|---:|---:|---:|---:|---:|
| E100 | 7.07 | 0.79 | 5.60 | 4.85 → 5.48 | 4.31 → 4.86 |
| Provia 100F | 7.45 | 0.75 | 5.60 | 5.11 → 5.48 | 4.54 → 4.87 |
| Velvia 100 | 6.14 | 0.91 | 5.60 | 4.22 → 5.49 | 3.74 → 4.87 |
| Kodachrome 64 | 6.04 | 1.16 | 7.00 | 4.16 → 6.90 | 3.68 → 6.10 |

Both checks use seed 140, reserved from fitting. All four moved closer to the working target at both pitches. At 6 µm the trial values still fall about 13% short. Aperture sampling and the renderer's discrete grain field both contribute uncertainty. This is a change of sampling and random seed within one simulation. It supplies no independent film validation. This discrepancy prompted the sampling study below.

## Pixel-area grain experiment

**Original combined experiment, 16 December 2026.** This trial introduced both area sampling and the strength fits. In the private log, compare the combined experiment with revision 2 at the same gate to isolate the strength fits. Both use Grain 0.70. The earlier slider trial used revision 1.

At one third the width and height, one pixel covers the film area of nine finer pixels. A clump of dye can overlap adjacent pixels. Their brightness fluctuations are partly shared, so the nine samples average out less than nine independent samples would. Revision 1 computes the variance at one pixel correctly but approximates the correlation between neighbors. That can make an area of smooth sky look quieter or rougher depending on render size.

[The new filter](../filmcomputer/grain_v2.py) averages the model's Gaussian covariance over both pixel footprints at every separation. Taking the square root of that covariance's Fourier spectrum gives a filter for the seeded noise. Two passes, one per axis, account for both grain strength and the correlation between pixels. A crop at native size uses the original coordinates. Changing resolution preserves statistics, while individual specks can move.

### Results at fixed film area

Fit the slide multipliers at 3 µm using 6,400 apertures per seed and seeds 137–139. Hold out seeds 141–143 and measure 2,304 apertures per seed at 2 and 6 µm. Bin fine **transmission** onto the 6 µm grid first so both measurements use the same 48 µm circular mask. The figures below are means over seeds. The old and new columns both use Grain 0.70. The last column tests the separate full-strength convention.

| Stock | Strength multiplier | Revision 1, 2 → 6 µm | Experiment, 2 → 6 µm | Experiment at Grain 1, 2 → 6 µm |
|---|---:|---:|---:|---:|
| E100 | 1.16147 | 4.83 → 4.27 | 5.61 → 5.55 | 8.02 → 7.93 |
| Provia 100F | 1.10270 | 5.09 → 4.50 | 5.61 → 5.55 | 8.02 → 7.93 |
| Velvia 100 | 1.33603 | 4.20 → 3.71 | 5.61 → 5.55 | 8.02 → 7.93 |
| Kodachrome 64 | 1.69589 | 4.14 → 3.66 | 7.02 → 6.95 | 10.04 → 9.93 |

The slide sampling discrepancy fell from about 11.5% to about 1.1%. At Grain 0.70 the sweep also covered densities 0.4 and 2.0 on each slide. Portra and Original kept their prior strength and received the sampling correction only. At density 1 their respective measurements were 6.78 → 6.71 and 9.01 → 8.94. Across these checks the worst sampling discrepancy was 1.10%, maximum absolute mean density drift was below 0.003 and no concentrations clipped. All four slides passed the 5% checks for absolute and relative granularity at the reference density. Only that reference density has a published target here.

### Preview, color and release decision

The Mac window resizes a native render with Lanczos3. It weights neighbors differently from area averaging. The [interactive preview](../filmcomputer/grain_preview.py) predicts its effect on grain contrast using the native pixel pitch and filter weights. This correction applies only to a temporary preview copy, respects the maximum slider value of 2 and leaves the image resizer, native proof, export and saved controls untouched. At the upper limit there may be less room for compensation.

- On a middle-gray patch 6,000 pixels wide, the largest luminance RMS difference between a quick preview and a resized native render was 1.56% across six films, five gate widths and two display sizes. This tests a uniform tone. Fine subject detail, clipped highlights and nonlinear transforms can produce larger differences.
- Across 60 development images at 960 pixels, all six films, gates of 8 and 36 mm and automatic adjustments off, the largest shift in frame-average linear luminance was 0.00019 on a 0–1 scale. The maximum shift of a channel mean was below 0.00028. These checks use the compiled renderer.
- The pinned comparison changed all 48 film crops with effects active. The 35 plain and Neutral proofs matched the baseline exactly. The strongest visible difference was the extra texture on Kodachrome 64.

**Keep the strength fits experimental.** The sampling checks pass independently. The four strength fits depend on a simulated densitometer, a chosen slider convention and assumed grain size and color correlation. They do not establish physical fidelity across exposure or independently identify silver-halide crystals. Reconsider the default when independent evidence supports the stock response and the regression checks still pass. Keep physical photographic validation deferred. Diffusion, halation and spectral profiles are unchanged.

### Exposure check before publishing

Exposure controls how much light the simulated film receives before development. On the same gray patch, −2 EV gives the film a quarter of the light, 0 EV keeps the starting amount and +2 EV gives it four times as much. The amount of dye formed changes with exposure. Density describes how much light the developed film blocks. The two quantities have different scales, and each stock has its own response curve.

Grain can legitimately look different in a shadow and a highlight. At **each** exposure we want the quick preview to agree with the same recipe rendered at native size and then resized. Require the experimental renderer to stay within 5% in every case and reduce the mean absolute mismatch across the test. Measure grain contrast as the standard deviation of linear display luminance on a uniform patch, excluding borders.

| 36 mm format, Grain 0.70 | Mean absolute mismatch | Worst mismatch |
|---|---:|---:|
| Revision 1 | 9.63% | 13.91% |
| Revision 2, original strengths | 0.19% | 1.39% |
| Stock grain experiment | 0.19% | 1.39% |

The test used 18% gray, 6,000 pixels reduced to 2,000, Lab Tech off, and seeds 913, 2901 and 11729. Six films at five settings from −2 through +2 EV gave 90 comparisons per renderer. The four slides accounted for most of the improvement. Portra's worst mismatch changed from 1.38% to 1.39%. Both pass.

**Use revision 2 sampling by default.** These checks establish consistency across render sizes. The published granularity figures above each describe one developed density. An independent series of grain measurements at several exposure levels would let us test how well the simulated change in grain strength tracks each film.

## Diffusion and halation

Run every material on a 36 mm gate at 6 µm per pixel, seed 137, no filter or automation. Measure the response to a neutral step ±8% about 18% gray with Diffusion 1 alone. Report the fraction of the total display luminance step between the two samples straddling its center. This includes the renderer's adjacency effect. A larger fraction indicates a steeper edge in this test.

Separately, enable only Halation 1. Add isolated red, green, blue and white linear sRGB points converted to Rec.2020 at 512 times middle gray on a background five stops below gray. Average the excess linear **red output** 24–96 µm from each point. The table uses units of 0.00001 of display white. The full check records all three output channels. Negative values can result from color conversion and are not negative incident light.

| Material | Center step retained | Red point | Green point | Blue point | White point |
|---|---:|---:|---:|---:|---:|
| Neutral | 100% | 0 | 0 | 0 | 0 |
| Portra 400 with Endura | 73.57% | 10.28 | 2.43 | 0.02 | 10.11 |
| E100 | 71.48% | 6.63 | 1.34 | −0.03 | 5.74 |
| Provia 100F | 70.42% | 8.67 | 1.85 | 0.04 | 7.62 |
| Velvia 100 | 71.49% | 0.90 | 0.18 | −0.01 | 0.78 |
| Kodachrome 64 | 71.98% | 6.98 | 1.79 | 0.00 | 6.42 |
| Original 01 | 57.52% | 51.17 | 18.60 | 0.13 | 61.44 |

The slides retain similar edge contrast. Their displayed halos vary even with the same return weights. The light spectrum, dye response and tone curve affect the final result. Inferring backing reflectance or diffusion radius directly from these output values would be unreliable. Keep the shared slide optics until a model can explain independent edge and point-light evidence. See the [optics proposal](Grain-and-halation.md) and [800T evidence review](CineStill-800T.md).

## Reproduce

From Bash in the project root, the first command after setup prints the synthetic measurements without reading photographs. Recording a trial appends a new private run each time. Preserve existing captures.

```bash
source env.sh
"$PY" -m research.stock_texture
"$PY" -m research.grain_resolution --fit
"$PY" -m research.grain_resolution
"$PY" -m research.grain_resolution --sampling
"$PY" -m research.grain_resolution --previews
"$PY" -m research.grain_resolution --exposures
"$PY" -m research.visual_log record --isolate --label "Separate effects" --note "Revision 1, same seed and gates."
"$PY" -m research.stock_texture --record-trial
"$PY" -m research.visual_log record --label "Revision 2 sampling" --note "Original strengths at both gates."
"$PY" -m research.visual_log record --stock-grain --label "Experimental slide strengths" --note "Fixed Grain 0.70 at both gates."
"$PY" -m research.visual_log verify
```

Use the [stock history and rollback procedure](../README.md#stock-history-and-rollback) for any future calibration change. Physical validation and Adaptive detail preservation remain [deferred](../Film-Computer-Strategy.md#nice-to-have).
