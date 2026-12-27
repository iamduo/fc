# Independent E100 for daylight RAWs

**R4 · Research renderer · 25 December 2026 UTC · X2D 100C and Leica Q (Typ 116)**

A camera gives us three numbers for each pixel. Film would have received a whole spectrum of light. We estimate what each film layer would have seen, use Kodak’s exposure curves to work out how much dye survives development, then shine a virtual lamp through those dyes. Saving the film exposures and the developed dyes separately lets us change the exposure or the viewing lamp later.

**R4 is the preferred outdoor experiment.** It handles blue skylight more accurately than R3 in the field checks below. For a known studio lamp, R3 accepts its measured spectrum directly. Both use the same film. Neither changes the released E100, existing recipes or either app. See [R1](Independent-E100.md), the [earlier camera study](Camera-fidelity.md) and the [revision register](../filmcomputer/stock_versions.json).

## Reading the comparison

Start with **Current vs independent R4**. Both sides use one RAW, as-shot white balance, the same meter and framing, zero extra exposure, a 36 mm film width, seed 137, Lightbox and no Lab Tech. The left side uses the actual released recipe, including its own grain, diffusion and halation. The right side uses film-layer spread and grain without an extra halo. The two ends of the comparison therefore include more than one change.

- **Matched gray** gives R4 an extra 0.369629 stops before development. This matches the released brightness of one 18% gray card in D55 daylight. Both cameras use the same offset, computed without the photos. Scene brightness and color can still differ. This is a comparison option only.
- **Same RGB input** sends exactly the same linear Rec.2020 pixels to both film models. This isolates the effect of changing the film pipeline.
- **R2 vs R3** isolates the measured transmission model. **R3 vs R4** isolates the sky hypothesis. R3 and R4 give the same pixels for a shared RGB input.
- **D55** fixes the assumed daylight. **−½ and +½** redevelop the saved layer exposures. **Lab Scan** changes only the viewing white. These controls help distinguish a color difference from a brightness difference.
- Inspect matching details with the split view, wipe or linked native zoom. The overview JPEGs are previews. Native PNG tiles are lossless 8-bit sRGB converted from the 16-bit TIFFs. The TIFFs retain full output precision.

The lower middle tones have a physical reason in this model. At the nominal 18% input, modeled Lightbox luminance relative to the lamp is 14.20% in the release, 12.59% in R1 and 10.10% in R4. A clear R4 frame passes about 70.0% of the lamp’s luminance. The absolute placement of middle gray is still a calibration assumption. We did not fit exposure or color to either photograph.

## How close is it?

Here are two different tests. One measures how accurately we predict a film exposure from a camera. The other starts with an already developed slide and asks how accurately we predict its color. A gain in either test is specific to that step.

### 1. Camera readings to film exposure

In the D55 test every method starts with the same light and the same flat gray reference. The target is the integral of each measured scene spectrum against Kodak’s published film sensitivities. The metric is root mean squared log₂ error across all three layers, in stops. Lower is better.

| D55 sample | Estimated camera | SpektraFilm 0.3.3 | Released FC | R3 | R4 |
| --- | --- | ---: | ---: | ---: | ---: |
| 632 natural surfaces | X2D | 0.1650 | 0.1912 | 0.1048 | 0.1048 |
| 632 natural surfaces | Q1 | 0.1586 | 0.1748 | 0.1035 | 0.1036 |
| 1,620 sky directions | X2D | 0.1225 | 0.1556 | 0.1639 | 0.0941 |
| 1,620 sky directions | Q1 | 0.1184 | 0.1528 | 0.1834 | 0.1041 |
| 307 Japanese surfaces | X2D | 0.2653 | 0.2617 | 0.1694 | 0.1700 |
| 307 Japanese surfaces | Q1 | 0.2671 | 0.2547 | 0.1692 | 0.1700 |
| 11,234 skin records | X2D | 0.1880 | 0.2056 | 0.0960 | 0.0960 |
| 11,234 skin records | Q1 | 0.1818 | 0.1997 | 0.0937 | 0.0937 |
| 99 CIE test colors | X2D | 0.2429 | 0.2498 | 0.2035 | 0.2064 |
| 99 CIE test colors | Q1 | 0.2332 | 0.2365 | 0.2026 | 0.2056 |

[The optional comparison](e100/exposure_check.py) runs the installed engines’ exposure functions. Both RGB methods get one camera-to-Rec.2020 conversion fitted on the same 922 training surfaces, weighted by group and inverse green with an exact neutral constraint. Negative values are clamped in 7 X2D and 5 Q1 Japanese samples. No other rows needed clamping. R3 and R4 get the three camera readings directly. This comparison excludes the RAW developer, development curves, grain, display and metering choice.

As a stronger RGB control we also gave the two engines exact CIE colorimetry, bypassing the camera. On the natural set this gives 0.1302 and 0.1286 stops. On CIE 99, both outperform the estimated cameras at 0.1959 and 0.1808. The exact colorimetric control uses information unavailable in a RAW.

**Testing the sensor assumption.** Neither of these two cameras has a measured response in our data. We also simulated 41 measurements of 33 other camera models. Here the RGB bridge gets measured responses and R4 still fits from estimated responses. We average repeats within each model, then report the median model error. R4 beats the SpektraFilm control on 24 of 33 models for each set and the released control on 28 for surfaces and 30 for sky. On natural surfaces the medians are 0.1597, 0.1840 and 0.1364 stops respectively. R4’s 95th percentile across models, 0.1988, is worse than SpektraFilm’s 0.1743. A better sensor characterization remains important.

### 2. Developed film to viewed color

We gave each optical model three rounded Status A densities per patch, solved for nonnegative dye amounts, and predicted the color under a D50 lamp. We compared with the target maker’s published Lab measurements using CIEDE2000. The 576 readings are **96 reserved patch positions repeated across six withheld production batches**. Colors and batches are correlated. These are Ektachrome-family targets with no known input exposures.

| Optical model | Median ΔE00 | 95th percentile | Density RMS, 420–680 nm |
| --- | ---: | ---: | ---: |
| Released FC | 0.5513 | 1.2147 | 0.03809 |
| R1 | 0.4253 | 0.8127 | 0.03717 |
| R2 | 0.4337 | 0.8152 | 0.03716 |
| R3 and R4 | 0.2365 | **0.6254** | 0.01415 |

The median error fell **57% from the release** and improved in all six batches. The release could not realize 87 readings exactly with nonnegative dyes. It received the nearest bounded fit. Restricting to the 489 readings representable by every model gives 0.5313 versus 0.2292. Across all 1,728 patches, including positions also present in training, the medians were 0.5604 and 0.2355. Recomputing densities from the reference spectra reduces the effect of 0.01 rounding and gives 0.5298 and 0.1101. That last test reuses the measured spectra and is secondary.

Under other lamps we compare with color computed from the full measured spectra. Median ΔE00 fell from 0.529 to 0.228 under D65, 0.712 to 0.241 under tungsten A, 0.874 to 0.251 under FL11 and 0.972 to 0.245 under LED-B1. The improvement at the edges of the full 380–780 nm interval is larger than in the visible center. The narrower density comparison above avoids overstating that benefit.

**A fourth reading.** The targets also provide visual density, which plays no role in solving for dyes. We approximate the [ISO visual response](https://preview.sist.si/sist-preview/52915/fed16a10b2884f89840a0daa8c480143/ISO-5-3-2009.pdf#page=15) with photopic luminance under illuminant A. The RMS error fell from 0.00691 to 0.00441 density over the same 576 readings and improved in all six batches. Even using the measured spectra gives 0.00282 against the rounded labels. This is an additional observable from the same targets.

**What these checks cannot settle.** No paired real E100 frame of the scene is available. Even noiseless sensor RGB can hide different spectra. [The metamer check](e100/field.py) constructs pairs of smooth, bounded reflectances with the same predicted camera response to within 10⁻¹². Their blue film exposures differ by 1.49 stops on X2D and 1.41 on Q1. The viewer shows these examples. They illustrate ambiguity and do not estimate its prevalence. A claim of exact reproduction or a hundredfold improvement would go beyond this evidence.

## What changed

### R2 · Camera calibration, exposure and texture

[The 2018 E-4000 still-film sheet](https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) supplies the sensitivity, exposure, absorption, sharpness and granularity targets. We integrate the drawn log sensitivities against piecewise linear spectra with eight-point Gauss–Legendre quadrature between each trace or wavelength knot. This preserves fractional endpoints. We sample from 380 to 780 nm at 1 nm intervals. Sampling a graph this finely cannot recover factory precision. The camera estimates cover 400–700 nm. We hold the endpoints of measured reflectances where they do not cover a film sensitivity tail.

The camera images use LibRaw’s linear demosaic, as-shot white and highlight blend. For the direct path we keep its three camera channels. We estimate daylight temperature from the file neutral and inverse color matrix with Robertson’s method. The Q1 has A and D50 calibrations, interpolated in reciprocal temperature. The X2D has one matrix with an unspecified calibration light. An assumed daylight spectrum can be very wrong indoors, with mixed sources or when white balance is biased.

[Solomatov and Akkaynak’s camera estimates](https://color-lab-eilat.github.io/Spectral-sensitivity-estimation-web/) supply the responses. [RawSpeed’s mapping](https://github.com/darktable-org/rawspeed/blob/e45d1091f5ed56d8a1485a29d49cc5300af1cfe6/data/cameras.xml#L18389-L18414) links the original X2D to 100-20-Coated6. For each daylight, simulate a balanced camera and unbalanced film using 24 BabelColor Average patches and the 494 Derby and 404 Keele spectra from [Westland, Cheung, Shaw and Owens](https://stephenwestland.co.uk/spectra/index.htm). Each collection gets equal total weight. Regress log film exposure relative to camera green on quadratic log channel ratios and 24 Gaussian corrections of width 0.40 stops. Constrain the neutral exactly, regularize with a 0.001 ridge penalty and ease out beyond the calibration hull. Scaling the input still scales film exposure identically.

A common log exposure axis places D55 18% gray at 0.10 lux seconds for EI 100. This is a meter convention with a secondary check against the stop scale for [related motion stock 5294](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-EKTACHROME-100D-5294-7294-technical-information.pdf#page=3). R1 had shifted the three records by +0.350, +0.240 and −0.059 stops for a neutral scan. We remove that adjustment. R2 apportions the small mismatch between Kodak’s three dye traces and their plotted sum equally. R3 refines the shapes as described below.

For each of 72 neutral exposure steps we solve simultaneously for nonnegative cyan, magenta and yellow amounts. We integrate the transmitted light through [Status A numerical products](https://github.com/JanLohse/spectral_film_lut/blob/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut/core/densiometry.py) from Jan Lohse, using cubic interpolation in log space, endpoint slopes and Simpson integration. This approximates [transmission densitometry](https://cdn.standards.iteh.ai/samples/52915/fed16a10b2884f89840a0daa8c480143/ISO-5-3-2009.pdf#page=14) without certifying an instrument. Isotonic regression pools small reversals. We interpolate concentrations against log exposure and hold at the chart ends. The bright trace is still falling at its endpoint. We cannot infer the exact clear base or color-dependent chemical interactions from neutral steps.

- The RMS difference from those steps is 0.000087 density for R2 and 0.000083 for R3/R4. R1 with its shifts removed was already at 0.000140. Refit with only 25 steps and the 47 omitted readings give 0.00317 RMS and 0.00850 maximum error. These measure chart reconstruction.
- A [Wratten 80-series](https://www.kodak.com/content/products-brochures/Film/Color-Conversion-Filters-W2-80-series.pdf) cross-check combines independent filter and lamp spectra. At 3200 K with 80A and 3400 K with 80B, interlayer spreads fell from 1.75 and 1.48 stops to 0.16 and 0.21. The implied speed indices were 28.8 and 33.7 against Kodak’s 25 and 32.
- For spatial spread we fit nonnegative, energy-preserving radial kernels in each layer. Testing 37 orientations and 128 frequencies at the two native sampling pitches reduced maximum directional variation from 12.03 to 0.034 percentage points and from 14.40 to 0.481. The worst layer RMS error against the chart fell from about 0.045 to 0.0102 and 0.0109. This does not undo lens blur already in a RAW.
- Grain is a repeatable Philox field per dye with 1.5 µm Gaussian spread, density-dependent amplitude and a correction for mean transmitted light. At density 1 the 48 µm aperture gives 7.94 and 8.00 RMS granularity under the D50 calibration lamp. A separate visual instrument calculation under illuminant A at its own density 1 gives 7.97 and 8.02 against Kodak’s 8. The grain size, spatial spectrum and correlations remain assumptions. The separate 5294 check only tests relative trends.

### R3 · Measured dye transmission

[Kodak’s E100 FAQ](https://www.kodakprofessional.com/sites/default/files/wysiwyg/E100%20FAQs%20PDF%202024.pdf#page=2) discusses the dye set shared with earlier Ektachromes. We use [Wolf Faust’s K3 transmission references](https://www.colorreference.de/targets/index.html) for the optical shapes only. They describe a family. Exact emulsion, age, processing, opal geometry and incident exposures are uncertain. No scene response is fitted from these targets.

Training uses 192 of 288 IDs from each of E180301, E201020 and E240220. We interpolate 10 nm transmission samples in optical density, calculate Status A, then use R2 dye coordinates to fit three nonnegative absorptions and a fixed spectrum by weighted least squares. The common offset is a model parameter. Bare support was unavailable. We refit the same E-4000 neutral steps and reset the granularity gain. The held-out batches were E190304, E190811, E200408, E210526, E211127 and E220910. We selected every third ID for exclusion from every training batch before scoring them.

Projection applies the same developed film to a D50 or user-supplied lamp. A CIE 1931 2° observer and Bradford adaptation map it to the display. Lightbox uses the lamp as white. Lab Scan uses the clearest modeled film over that lamp. Neither view changes development.

### R4 · Blue skylight

A blue patch might be blue paint, a neutral surface in cool shade or sky itself. R4 tests up to 32 progressively cooler CIE daylight spectra in reciprocal temperature up to 25,000 K. It compares the camera’s log R/G and B/G to that curve. Right on the curve, the two exposure hypotheses get equal weight in stops. The skylight weight falls off smoothly with distance and returns to zero on the warm side. This is a prior. There are no scene masks or per-photo adjustments. A sampled stress test inside the calibration hull at 55 temperatures found positive chromaticity determinants and same-channel slopes for both sensors.

[The 20 Cornell sky sweeps](https://github.com/spectralskylight/sky-measurements-2014/tree/f915674fc632593b03edd3068d09902924449bd9) were checked after choosing the R4 rule and weights. Each contains 81 directions. The collection spans two dates. We normalize radiance to a common luminance to isolate spectral effects. Sky error fell in every sweep at each of four assumed whites, D50, D55, D65 and D75. D55 errors fell about 43% relative to R3. Using each sweep’s mean sky as camera white and supplying only its color temperature shrinks the gains to 0.0621 → 0.0560 and 0.0637 → 0.0576 stops. A later guard removes duplicate daylight knots near the upper temperature limit.

The other sets are diagnostics for R4. On [GLORIA](https://doi.pangaea.de/10.1594/PANGAEA.948492) we kept unflagged, complete measurements with matching downwelling spectra. Sky error on 695 readings fell from 0.138 to 0.086 and 0.150 to 0.091 stops. On 773 water readings it stayed near 0.080 and 0.084. Across D50, D55 and D65 the 1,326 [SFU surfaces](https://www2.cs.sfu.ca/~colour/data/colour_constancy_synthetic_test_data/) went from 0.113 to 0.116 and 0.112 to 0.114. On 443 [soil chart colors](https://zenodo.org/records/8346858) both cameras lost about 0.0002 stops. The rule can mistake blue material for sky.

## Independent checks and boundaries

- The 632-surface diagnostic includes 302 plants, 167 animals and 63 stones from [Gutiérrez et al.](https://doi.org/10.1038/s41597-025-04675-9) ([data v4](https://doi.org/10.6084/m9.figshare.25705380.v4)) and [100 NIST skin reflectances](https://www.nist.gov/publications/reference-data-set-human-skin-reflectance). Average repeated measurements per object. Treat [CIE 99](https://cie.co.at/datatable/spectral-radiance-factors-99-test-samples-cie-colour-fidelity-index-calculation) as development colors.
- After choosing the R2 fit, test 307 distinct [Morimoto et al. materials](https://zenodo.org/records/5217752) under 118 measured daylights per camera. With the supplied temperatures and ideal white balance, R1 → R2/R3 → R4 yielded 0.3011 → 0.1746 → 0.1751 stops on X2D and 0.3343 → 0.1749 → 0.1756 on Q1. Cases over a stop off in any layer fell from 1,369 to 264 and 1,719 to 239. Worst R4 misses exceed two stops. A 500 K temperature error raises R2/R3 RMS to about 0.20.
- The separate [CIE 256:2025 skin database](https://doi.org/10.25039/TR.256.2025.DS1) has 11,234 usable spectral records. We omit one nonnumeric row. Under three known daylight spectra R1 → R4 gives 0.190 → 0.096 and 0.189 → 0.094 stops. Records are not unique people. Test spectra stay outside the renderer.
- Real scenes have unknown lighting, object spectra, lens transmission, exposure and sensor response. Noise, clipping, a camera’s estimate of white and mixed lights all matter. These component checks cannot establish a global ranking. [Physical photographic validation](Physical-validation.md) remains deferred.

## Reproduce locally

Use Bash from a fresh worktree on macOS. The instructions use Python 3.13.12, uv, curl and the system libarchive tar. Node is only needed for the viewer and independent slide checks. The first preparation command downloads seven public inputs into ignored storage. Review the [source list and editions](e100/prepare.py) and respect their terms. It checks hashes and reads only data, including a numeric literal from the MIT-licensed instrument source. Without `--fetch` preparation is offline. Rendering itself is offline.

```bash
umask 077
uv venv --python 3.13.12 .work/e100-env
PY="$PWD/.work/e100-env/bin/python"
uv pip install --python "$PY" --only-binary :all: -r research/e100/requirements.txt
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
"$PY" -m research.e100.prepare --fetch
```

Set `X` and `Q` to private RAW paths. Run the two camera proofs below. Use an empty output directory each time. Omit `--archive` for a single TIFF and preview per camera if you do not need replay. Full-size masters and all viewer controls together require tens of gigabytes.

```bash
out=output/E100-R4
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r4 camera "$raw" --archive --folder "$out"
done
```

Each archived proof keeps exposure layers in float32 and pre-grain dye amounts in float64. The sidecar identifies source, meter, model, light, settings and hashes. Changing exposure redevelops from layers. Changing view or lamp reads only the developed dyes, then regenerates the seeded grain. For a new projection lamp use `project --lamp D65` or `--measured` with a two-column wavelength and power CSV. Give each replay its own folder.

```bash
for cam in x2d q1; do
    proof="$out/$cam-camera.json"
    "$PY" -m research.e100.r4 project "$proof" --view lab_scan --folder "$out/scan"
    "$PY" -m research.e100.r4 bracket "$proof" --ev=-0.5 --folder "$out/minus"
    "$PY" -m research.e100.r4 bracket "$proof" --ev=0.5 --folder "$out/plus"
    "$PY" -m research.e100.r4 bracket "$proof" --ev=0.369629 --folder "$out/matched"
    "$PY" -m research.e100.portable "$proof"
done
```

The authoritative 401-band model stays with the archive. [Slide 1](https://github.com/iamduo/fc/blob/a8a73c9/spec/v1/Slide.md) copies carry their own 81-band optical data. We solve for three printable dye amounts per pixel that preserve the D50 XYZ values of the textured slide. Other projection lamps may differ slightly. The small reader copy averages transmitted light before solving. Use it with the 960-pixel browser reader. With a separate checkout of the linked reader set `SLIDE` to its `spec/v1` directory.

```bash
for cam in x2d q1; do
    "$PY" -m research.e100.verify_exchange "$SLIDE" "$out/$cam-camera"
done
```

Verification included both cameras at native resolution. Zero-offset exposure replay, unchanged lamp replay and the independent environment render each matched every output TIFF code. The standalone reader’s JavaScript at 4,617 positions per native file agreed to one 16-bit code in both views. Maximum native XYZ error before display was below 2 × 10⁻⁸. RMS spectral transmission differences at sampled wavelengths were 0.00091 and 0.00061. The compact representation is optimized for that viewing light.

### Full comparison and audits

First add the optional test data. The [field inputs](e100/field_data.py) include separate sky, water and surface measurements. Preparation also extracts the original R1 tables.

```bash
"$PY" -m research.e100.prepare --fetch --audit
"$PY" -m research.e100.benchmark
"$PY" -m research.e100.checks
"$PY" -m research.e100.target_check
"$PY" -m research.e100.field --fetch
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
```

For the viewer use the same RAWs for all controls. The released left-hand proof and the two optional installed-engine comparisons run inside a subshell with the normal lab environment. These are the only commands here requiring released stock data. The `exposure_check` comparison additionally needs the existing SpektraFilm 0.3.3 installation. The R4 renderer neither imports it nor reads its data.

```bash
(
    # Set FC_LAB here if the lab is outside the default sibling directory.
    source env.sh
    for raw in "$X" "$Q"; do
        "$PY" -m research.e100_proof current "$raw"
    done
    "$PY" -m research.e100.target_check --controls --out .work/e100-baseline-audit.json
    "$PY" -m research.e100.exposure_check
)
for raw in "$X" "$Q"; do
    for mode in shared camera; do
        "$PY" -m research.e100_proof "$mode" "$raw"
    done
    "$PY" -m research.e100.proof camera "$raw"
    "$PY" -m research.e100.capture camera "$raw"
    "$PY" -m research.e100.r4 d55 "$raw" --folder "$out"
    "$PY" -m research.e100.r4 shared "$raw" --folder "$out"
done
"$PY" -m research.e100.gallery --third output/E100-R3 --folder "$out"
node tests/e100_gallery_check.cjs "$out/index.html"
```

The gallery verifies metering, dimensions, registered revisions and settings, plus source and output hashes from R2 onward. The earlier comparison files lack source hashes. We rendered the original and R1 controls again from the same RAWs and checked every output TIFF pixel. The JS harness checks controls, linked inspection and local paths using a simulated DOM. An offscreen Mac WebKit check with synthetic image tiles also exercised 600 layouts at five screen widths. Open `index.html` from the output folder to inspect the actual photographs.

For each new calibration use the [existing private visual log](../README.md#private-visual-log) and set `FC_VISUAL_LOG` to its root in a linked worktree. The adapter’s `--precision`, `--measured` and `--daylight` switches select R2, R3 and R4. Supply a descriptive `--note` and run `python -m research.visual_log verify`. The pinned study uses the same RGB input in both views, so it checks film changes independently of camera estimation. Preserve the baseline, previous accepted version, intermediate candidates and rejected runs. No photos, private comparisons, target files, archives or generated builds belong in source control.
