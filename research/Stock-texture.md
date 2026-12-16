# Stock-specific grain, diffusion and halation

**Priority 2 · 16 December 2026 · Revision 1 · Experiment**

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

Both checks use seed 140, reserved from fitting. All four moved closer to the working target at both pitches. At 6 µm the trial values still fall about 13% short. Aperture sampling and the renderer's discrete grain field both contribute uncertainty. This is a change of sampling and random seed within one simulation. It supplies no independent film validation. The remaining work is to compare a single fine realization averaged down against direct rendering at each pitch, then repeat across densities before considering a different grain model.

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
"$PY" -m research.visual_log record --isolate --label "Separate effects" --note "Revision 1, same seed and gates."
"$PY" -m research.stock_texture --record-trial
"$PY" -m research.visual_log verify
```

Use the [stock history and rollback procedure](../README.md#stock-history-and-rollback) for any future calibration change. Physical validation and Adaptive detail preservation remain [deferred](../Film-Computer-Strategy.md#nice-to-have).
