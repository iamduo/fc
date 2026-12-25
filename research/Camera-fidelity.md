# From camera RAW to film exposure

**Research only · 25 December 2026 · X2D 100C and Leica Q (Typ 116)**

For the follow-up with as-shot daylight, measured slide transmission and an independent E100 renderer, see [independent E100 R2–R4](Independent-E100-R2.md). The original study below uses a fixed D55 calibration.

A direct fit from camera readings to film-layer exposures reduced average error for both cameras in this simulation. Portra 400 showed the clearest single-camera gain. E100 on the Q1 barely improved, and it missed by more than a stop on one additional sample. Keep the current renderer and recipes unchanged.

This study stops at the three layer exposures. It runs without Spektrafilm profiles, code or lookup tables. The optional controls use the existing installations. The [independent E100 proof](Independent-E100.md) takes those exposures through development and viewing in a separate research renderer. The apps still use their existing profiles.

## Results

Each row covers [99 CIE color samples](https://cie.co.at/datatable/spectral-radiance-factors-99-test-samples-cie-colour-fidelity-index-calculation) under 14 light spectra, for 1,386 cases per camera and film. Each cell gives **exposure RMSE in stops / cases with a layer more than one stop off**. Smaller is better.

| Stock and simulated sensor | Spektrafilm 0.3.3 | Current FC | FC with independent curves | Direct |
|---|---:|---:|---:|---:|
| E100 · X2D | 0.318 / 51 | 0.325 / 64 | 0.327 / 65 | 0.303 / 45 |
| E100 · Q1 | 0.306 / 40 | 0.309 / 49 | 0.311 / 49 | 0.303 / 41 |
| Portra 400 · X2D | 0.303 / 54 | 0.304 / 57 | 0.298 / 57 | 0.268 / 43 |
| Portra 400 · Q1 | 0.290 / 42 | 0.286 / 38 | 0.281 / 40 | 0.260 / 29 |

Changing only the curves made little difference here. Bypassing the intermediate RGB conversion and fitting directly to the layer targets helped more. On the three daylight illuminants, worst-layer p95 fell on every pairing compared with both existing engines. But the X2D E100 daylight count rose from three severe misses for Spektrafilm to four for Direct. LED-RGB1 alone accounted for 27 of Direct's 45 X2D E100 misses. Across a second set of 16 fluorescent and high-pressure lamps, Direct reduced RMSE against Spektrafilm by 9.6–11.7%. These are descriptive results on repeated colors and related light families. The samples do not establish statistical independence or physical fidelity.

### What additional information buys

| Additional input | E100 | Portra 400 |
|---|---:|---:|
| X2D with a separate six-color reference | 0.265 / 42 | 0.238 / 38 |
| Q1 with a separate six-color reference | 0.262 / 37 | 0.230 / 29 |
| Both cameras, exactly aligned | 0.231 / 15 | 0.210 / 12 |
| Both cameras, trained with perturbed sensitivities | 0.263 / 28 | 0.231 / 19 |

These runs had more input information. The paired case assumes noiseless capture of the exact same surface under identical lighting. It uses X2D green for scale, so changing the second camera's overall exposure has no effect. Small errors in **relative channel gains** matter. Raising only the Q1 red gain by 5% drove paired E100 error from 0.231 to 0.377 stops and the severe count from 15 to 70. The augmented fit reached 0.321 stops and 49 misses under the same perturbation. Both lose to the single Q1 direct fit at 0.295 stops under that perturbation. The two-camera method needs independent calibration before it can guide real photographs.

## Protocol

- **Reference.** Multiply the known light spectrum by each reflectance. Integrate directly against the independent film curves on an 81-band grid at 5 nm spacing. Normalize each layer to a flat D55 reference. This is a relative, chart-defined model of exposure. It cannot validate the charts themselves, film chemistry, speed, printing or visual preference.
- **Camera input.** Simulate each sensor from the same spectrum and normalize to D55. Both camera profiles are estimates. The RGB controls share one camera-to-linear-Rec.2020 least-squares fit on the training samples, weighted by inverse green, with a fixed D55 gray anchor. Negative RGB components are clamped for those controls, affecting two X2D and four Q1 cases out of 1,386. Direct sees the three camera channels before that conversion. This compares input pipelines, without running either RAW developer's full defaults.
- **Fits.** Use 24 BabelColor Average swatches under 56 light spectra from Colour, including D60 and D75. Exclude SA because it duplicates A and LPS because the digitized curves give zero blue exposure. Direct fits log₂ layer-to-green ratios from log₂ red/green and blue/green and their quadratic terms. A zero intercept preserves D55 gray and a ridge penalty of 0.001 times the sample count stabilizes the fit. The separate linear control minimizes relative error and can produce impossible negative exposures. Count those as infinite error and severe misses.
- **Assisted.** Estimate a nonnegative mixture of training illuminants using noiseless readings of blue, green, red, yellow, magenta and cyan reference patches. Refit a three-channel linear transform for that light using training reflectances only. The simulated chart readings are additional information about each test light.
- **Paired.** Fit the two cameras' four chromatic ratios together. The augmented version adds training examples with one camera shifted ±2.5 nm at a time. Evaluation shifts one sensor by ±5 nm with fresh D55 calibration, or changes red gain by ±5% without recalibration. These checks explore sensitivity to assumptions. They do not define confidence intervals.
- **Tests.** The main set uses D50, D55, D65, A, FL11 and [nine CIE LEDs](https://cie.co.at/datatable/relative-spectral-power-distributions-illuminants-representing-typical-led-lamps). Daylight is a subset. The extra set uses the remaining 11 FL1–FL12 lights and HP1–HP5. None of the 30 spectra are training inputs, although similar lamps occur in training. All lights have equal photopic luminance. Score RMSE over all layer log₂ errors and p95 over each case's largest absolute layer error.
- **Camera files.** The optional RAW check reads complete 16×16 blocks of the visible Bayer mosaic, uses both green phases and drops blocks touching black or clipping. It compares two gain assumptions, the predicted D55 neutral and the file's as-shot neutral, only inside the training chromaticity hull. The embedded ColorMatrix describes a color transform. It cannot substitute for measured spectral sensitivity. Unlabeled calibration light remains unknown. The check prints aggregate differences, never a physical accuracy score. It requires neither matched exposures nor a camera pair.

## Data sources

- The two camera estimates come from Solomatov and Akkaynak, [Spectral Sensitivity Estimation Without a Camera](https://color-lab-eilat.github.io/Spectral-sensitivity-estimation-web/), ICCP 2023. [RawSpeed](https://github.com/darktable-org/rawspeed/blob/e45d1091f5ed56d8a1485a29d49cc5300af1cfe6/data/cameras.xml#L18389-L18414) identifies the original X2D with the 100-20-Coated6 family. The second profile is for the original Leica Q (Typ 116). Interpolate the 400–700 nm predictions linearly and assume zero outside. The kit does not redistribute these tables.
- [Kodak E-4000, August 2018, page 4](https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=4) supplies E100. [The extractor](e100_chart.py) samples the vector paths at the plotted wavelength, converts log sensitivity to linear and assumes zero beyond the plotted curves. A new edition requires checking chart geometry and the pinned hash.
- Portra 400 uses the local [Film Scan Calibration](https://github.com/OwlMightyCh/film-scan-calibration/blob/3716966fbc82760ed9be38362519689ff2aca811/DATASHEETS.md) digitization of [Kodak E-4050, page 4](https://kodakprofessional.com/sites/default/files/2025-07/e4050.pdf#page=4) by OwlMightyCh © 2026 under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Convert the log curves to linear, sample at 5 nm and treat absent tails as zero.
- [Optional comparison](camera_compare.py) uses the existing Film Computer exposure mesh and [Spektrafilm 0.3.3](https://github.com/andreavolpato/spektrafilm/tree/v0.3.3) by Andrea Volpato, with Hanatos 2025 and its default input settings. Both controls use their regular sensitivity profiles. Related Kodak charts may underlie both sets of curves.

## Reproduce

From the worktree root in Bash, use the project research environment. Set `FC_LAB` to the existing lab directory before sourcing `env.sh` when the checkout is away from the lab. The independent E100 run only needs Python with Colour 0.4.7, NumPy and SciPy after extraction. The optional RAW reader uses rawpy and tifffile. Keep all source data in ignored local storage.

```bash
source env.sh
mkdir -p .work/cameras
base=https://raw.githubusercontent.com/COLOR-Lab-Eilat/Spectral-sensitivity-estimation/e9958089605676c27437ea98665490d40f104d5d/data/predictions
curl -fsSL "$base/predicted-Hasselblad-100-20-Coated6.csv" -o .work/cameras/x2d.csv
curl -fsSL "$base/predicted-LEICA-Q-%28Typ-116%29.csv" -o .work/cameras/q1.csv
curl -fsSL https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf -o .work/cameras/E4000.pdf
# Use an interpreter with pdfplumber 0.11.9 for this one step.
python3 research/e100_chart.py
"$PY" -m research.camera_fidelity --stock e100
# Both stocks need the lab's Portra400_spectral_sensitivity.json in FC_DATA.
"$PY" -m research.camera_fidelity --by-light
# Optional controls require the separately installed reference profiles and code.
"$PY" -m research.camera_fidelity --compare --by-light
"$PY" -m unittest discover -s tests -p 'test_camera*.py'
```

Use `--raw path/to/file` once per camera file. The script checks data hashes and writes no images. In the output, `mesh` uses the existing reconstruction with the independent sensitivity curves. `fc-current` uses the released profile. Paired rows identify the sensor being perturbed, with the unperturbed pair printed just once under X2D.

## Decision

Keep the direct fit as the single-camera research baseline. Compare each camera's predicted gains with a neutral and a color target in a fixed setup, repeat with a new light and reserve a separate scene for evaluation. Preserve the original RAWs privately. Any replacement for the released stock would still need recipe compatibility and the project's [validation protocol](Physical-validation.md). Physical photographic validation remains deferred.
