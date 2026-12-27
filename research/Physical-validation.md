# Physical photographic validation

**TODO · DEFERRED · [Nice to have](../Film-Computer-Strategy.md#nice-to-have) · 16 December 2026**

We lack access to a film camera. The following pilot stays on file for when controlled captures or equivalent documented samples become available. It does not block software work or human review. The [private visual log](../README.md#private-visual-log) shows what changes on a familiar photograph. [Archive comparisons](Materials.md#using-film-archives) help us select additional scenes. No independent physical match is claimed.

## First target

The [E100 development experiment](E100-development-experiment.md) records why the first priority is bright reds and grays. It proposes additional controlled exposures to distinguish dye formation from interactions between layers. The 15-frame pilot below remains unchanged.

Start with Ektachrome E100 in 120, exposed in a 6×4.5 camera. Measure the actual image area and use its long edge for the simulated gate. Use 56 mm as a nominal starting point. Keep the 90 mm creative comparison in the visual log. A 120 measurement supports only the tested format and process. Kodak describes the shared origins of the 135 and 120 formulations and specifies the 120 support in its [E100 format FAQ](https://business.kodakmoments.com/sites/default/files/files/products/Ektachrome_120_FAQs_English.pdf).

Define the target as the developed transparency viewed by transmission under a measured D50 source. Calibrate exposure separately from viewing. Record the incident light spectrum or the best available light characterization, the viewing source, the observer and the conversion to display white. Retain unadapted measurements so an automatic neutral balance cannot hide a stock cast. Kodak's [E100 technical data, pages 3–4](https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) provide comparison curves and test conditions. A curve used to construct a profile cannot serve as independent validation of it.

## A practical 15-frame pilot

Use a tripod, stable daylight simulation or measured flash, a calibrated incident meter and a manual digital RAW alongside the film camera. Keep the camera position, scene, light and framing as close as possible. Record lens, aperture, focus, measured light or shutter changes, filters, meter reading and alignment. Use EI 100 for the reference exposure. Lock aperture for the exposure series. Check that the RAW records the chart and highlight detail without clipping.

| Frames | Photograph | Question |
|---|---|---|
| 1–5 | Gray step wedge, measured color patches and white fabric together at −2, −1, 0, +1, +2 EV | Where do the shadows merge, how does color move, and where do white threads disappear? |
| 6–7 | Repeat the zero exposure twice | How much variation appears before any model change? |
| 8–10 | Even, defocused neutral fields at three densities | How strong and how coarse is the grain at each density? |
| 11–12 | Slanted black edge and a small, bright source on black at two levels | How does contrast fall with detail size, and how far does colored light spread? |
| 13–15 | A separate still life or consenting portrait with varied colors, shadow detail and white fabric at −1, 0, +1 EV | Does the change carry over to a real subject? |

Record emulsion lot, expiry, storage, actual frame dimensions, processing lab, date, E-6 process and any deviations. Request normal development and return of the physical film. Keep frame IDs, exposure logs, RAWs, unaltered measurements and scans together privately. Set aside frames 13–15 before fitting. This pilot can expose gross problems. For a release decision, repeat on an independent roll and processing run, with another lot where possible. Hold out entire scenes and rolls, including a second lighting condition. Test the 81C separately with matched filtered and unfiltered pairs and explicit exposure compensation.

## What to measure

1. **Tone and color.** Measure transmitted red, green and blue densities of the step wedge with a calibrated Status A transmission densitometer or compute equivalent responses from spectral measurements. Measure spectral transmission for the color patches if possible. Integrate the measured and simulated transmissions under the same viewing light and observer. Compare density versus log exposure per channel, shadow and highlight separation, and median and 95th-percentile ΔE₀₀ under a common white before display clipping. Keep density and perceived color results separate.
2. **Exposure control.** Use one exposure reference for the series, fixed RAW conversion and white balance, no automatic edits, and a single mapping from the metered reference to scene exposure. For comparison to a bracket, either vary the virtual exposure on one unclipped RAW or use exposure-scaled RAWs with a common anchor. Applying the offset twice or independently normalizing each frame invalidates the test. Where spectra are measured, compare direct spectral input and camera-derived input separately to isolate RGB reconstruction errors.
3. **Detail.** Measure edge contrast by spatial frequency in cycles per millimeter, grain variance and noise power spectrum at matched densities and sampling apertures, and halo intensity by channel versus distance in micrometers. Repeat scans of each field to estimate scanner noise. Compare ensembles of simulated grain seeds with the measured statistics. Pixel alignment of random grains is meaningless.
4. **Measurement limits.** A lens, film and scanner together yield a system measurement. Record optical resolution, flare and focus. Use a controlled projected or contact target and characterize the reader separately before assigning blur or halos to the emulsion. With only a scanner, save fixed-exposure, high-bit-depth transmission scans with automatic color, contrast, sharpening, dust correction and denoising off. Document scanner calibration and report results for that scan workflow. A lab JPEG alone supports a visual comparison only.

## Promotion and rollback

Estimate repeatability from repeated exposures, repeated readings and independent processing. Before seeing the held-out results, specify the targeted improvement, uncertainty range and maximum acceptable regressions. Compare the released and candidate profiles on the exact same inputs. Report errors by scene and exposure with uncertainty across independent rolls. A candidate should improve the targeted measurement beyond the observed variation and stay within the agreed tolerances on other traits. Keep the previous version when the evidence is ambiguous.

Review the familiar image and held-out scenes blind at matched display size, then inspect the native crops. Record preference and measured fidelity separately. If preference and accuracy disagree, preserve both results. Follow the [version and rollback procedure](../README.md#stock-history-and-rollback) before changing a default.

## Other materials

- **Other slides** need their own transparencies and documented processes. If only historical slides are available without exposure or processing records, describe the comparison as limited.
- **Portra 400 with paper** needs two measurements. Measure the processed negative first, then the reflective print made with documented paper, enlarger light, filtration, exposure and processing. A scanner inversion is a separate output. If the exact paper is unavailable, identify the substitute and limit the claim to that combination.
- **Original digital materials** have authored targets. Evaluate repeatability, image quality, intent and photographer preference. Neutral remains the digital control.
