# Independent E100 R5

Research revision, 25 December 2026 UTC. [R2 through R4](Independent-E100-R2.md) remain reproducible. The released stock and all existing recipes stay in service.

R5 changes two things. It balances the film against Kodak’s picture of neutral gray. It gives each spot of grain an area on the film, so its color and brightness continue into neighboring pixels. The same rules apply to every camera and every picture. There is no image-specific white balance, stock lookup from SpektraFilm or extra blur on the finished photograph.

## Reading the proofs

Open `output/E100-R5/index.html` locally. The first view preserves each camera’s RAW meter reading, with 0 EV added. All three have a 36 mm long edge on the virtual film, D50 Lightbox viewing, full grain and seed 137. The released renderer uses its ordinary input and finishing pipeline, with assistance off. R4 and R5 start from identical camera-specific layer exposures and retain R4’s optical spread. A seed identifies a reproducible pattern within each renderer. Different algorithms produce different patterns.

- **Matched middle gray** gives the same brightness to a theoretical 18% D55 gray card. The released renderer gives Y = 0.14197. R4 and R5 give 0.10098 and 0.10051. The optional offsets are +0.369629 EV and +0.373890 EV. They are fixed across cameras and separate from the zero-offset proofs.
- **Color only** projects the R4 and R5 dye masters without grain. **R5 · grain off / on** isolates texture. **R5 · daylight** replaces the estimated scene light with D55. **R5 · slide view** changes the white reference after development.
- Click a point on a frame or move any detail crop. At 100% a source pixel maps to a display pixel. Detail tiles use the nearest 8-bit sRGB code from the full 16-bit TIFF. Overviews are smaller JPEGs. Use the TIFFs for quantitative work.

## What agrees with measured data?

| Check | Current | R4 | R5 | Reference |
| --- | ---: | ---: | ---: | --- |
| Gray color error, median ΔE00 | 3.27 | 7.64 | 1.48 | 0, at matched lightness |
| Gray color error, 95th percentile | 6.34 | 10.67 | 5.18 | Same 138 patches |
| Visual RMS at 11,664 pixels across 36 mm | 7.04 | 8.05 | 8.02 | 8 |
| Visual RMS at 6,016 pixels across 36 mm | 6.90 | 8.06 | 8.02 | 8 |
| Adjacent lightness correlation | 0.32 | 0.01 | 0.52 | 0.55 in comparison scans |
| Adjacent red–green Lab component correlation | 0.33 | 0.02 | 0.53 | 0.50 |
| Adjacent yellow–blue Lab component correlation | 0.33 | 0.01 | 0.45 | 0.59 |

Each row tests one property. A lower gray error does not establish that a whole scene matches film. The RMS and spatial checks probe different scales. A field can have the right average strength over a large circle and still look like colored pixel noise.

### Balance and its tradeoff

[Kodak E-4000, pages 3–4](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) gives two constraints. The first is a set of daylight characteristic curves read through Status A instrument filters. The second is a combined spectral dye density normalized for a visually neutral D = 1 under a 5000 K viewing light. A visual neutral does not require three equal instrument readings.

R4’s nominal D55 gray at 0.10 lx·s projects to CIE Lab (37.93, −0.35, −7.39) under D50. Negative b\* means blue. The combined trace is close to neutral. [Balance](e100/balance.py) solves for three fixed exposure multipliers to match the chromaticity of that trace at R4’s original Y. They correspond to +0.0872, +0.0065 and −0.3694 stops on the red-, green- and blue-sensitive layers. The same factors precede every development, including non-neutral scenes. The sky estimator, emulsion sensitivity, dye spectra, response shapes and clear and dark limits remain unchanged.

| Neutral exposure | −3 | −2 | −1 | 0 | +1 | +2 | +3 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| R4 b\* | −0.96 | −4.67 | −7.15 | −7.39 | −7.40 | −5.66 | −2.22 |
| R5 b\* | 0.02 | 0.17 | 0.06 | 0.18 | 0.70 | 0.72 | 1.04 |

The middle value is a calibration point. The other six are consequences of the same offset. Maximum change in L\* on this ladder is 0.12. R5 sacrifices the near-exact R4 agreement with the page 3 readings **at the same nominal exposure**. Density RMSE becomes 0.0271, 0.0059 and 0.1274 in R, G and B, with a peak blue discrepancy of 0.212. The underlying curves still reproduce their own instrument steps. The mapping between that instrument exposure and a D55 scene is uncertain. The published visual-neutral trace alone cannot prove the mapping.

We used six [Wolf Faust K3 Ektachrome-family batches](https://www.colorreference.de/targets/index.html) outside the three used for the R3 dye basis. For every GS patch we interpolate the neutral ladder to the measured L\*, then compare a\* and b\* with CIEDE2000. Six of 144 grays lie outside the common lightness interval [0.34, 86.99] and are excluded. R5 lowers median error on all six batches. No GS label entered the R5 balance solve. A K3 target is designed to have a gray scale, has unknown incident exposure and may use another Ektachrome emulsion. It checks transmitted color at a known brightness. It cannot establish the exposure scale or general color rendition of E100.

### Grain and its limits

1. [Kodak E-4000](https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) specifies diffuse visual RMS 8 at gross visual density one with a 48 µm aperture. We approximate the visual instrument with CIE Y and illuminant A. We average **transmitted light** in a circular aperture, take −log₁₀, then multiply standard deviation by 1,000. The table averages 1,024² fields at seeds 11, 41, 137, 809 and 3011. The current baseline uses released reference dye noise and a common 1 nm density measurement.
2. [Stephenson and Saunders](https://diglib.eg.org/items/15089eaf-32cd-48d2-ae81-19e313cf0d2f) describe a two-scale noise power model for negative film. We use their 6.5 and 15 µm diameters as a starting assumption. [Emulsion](e100/emulsion.py) takes the square root of the power response and bounds additional spread by each E100 layer’s measured modulation transfer, assuming no compensating gain. This gives Gaussian standard deviations of 4.08, 3.22 and 2.64 µm for the fine fields and 5.96, 5.41 and 5.09 µm for the larger clusters. These are estimates. Kodak does not specify E100 cloud geometry.
3. Each physical cell contributes a centered, three-valued density fluctuation. Philox addresses the fixed 2 and 4 µm lattices by position. Gaussian integrals cover the entire pixel. The covariance calculation integrates both the square pixel and the circular measuring spot. A second-order correction limits changes to mean spectral transmission, including cross-channel terms. Above 12 µm per pixel a separate coarse sampling approximation preserves per-layer power, with different phase. All gallery crops and previews come from native renders.
4. For the strength away from D = 1, we use only the **relative shape** from [Kodak 5294/7294, page 3](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-EKTACHROME-100D-5294-7294-technical-information.pdf#page=3). Each channel is normalized at density one. Pool the median over D = 0.2…2.6, enforce monotonicity, join to zero and hold the last value past the common range. A record’s concentration relative to its neutral concentration stands in for density. This is a transfer assumption from a related motion picture film. At D = 3.4 the modeled visual RMS drops from about 26–27 in R4 to 16 in R5. Only the D = 1 anchor has a direct still-film specification.

[PhotonFolly](https://www.photonfolly.com/analog/examples/Kodak_Ektachrome_100/Kodak_Ektachrome_100.html) offers full-resolution scans of six 35 mm E100 exposures at box speed, developed and scanned by Nimmfilm. [The scan check](e100/scan_check.py) linearizes the tagged Adobe RGB TIFFs, removes clipped, extreme and visibly structured patches, detrends each 48 × 48 sample, applies a Hann window and keeps frequencies at or above three cycles per patch. Lag one averages the two axes. We assume 36 mm across the 5,362-pixel long edge.

The six frames yielded 0, 0, 60, 8, 0 and 13 usable samples. The only parameter taken from them is a shared drive fraction. Comparing the three median log-RGB correlations in frame 3 with the dye Jacobian at D = 1 gives 0.115, rounded to 0.1. Frames 4 and 6 supplied the other 21 samples. This is a small same-lab comparison, with no claim of a blind test or of independent pixels. The simulated reference uses 144 neutral patches at D = 1. The three color-channel correlation errors together give RMSE 0.153 in R4 and 0.078 in R5.

As a second check we solve a flat dye mix for each comparison patch’s measured mean RGB and render eight realizations. Adjacent L\* correlation stays at 0.52. The ratio of pixel-scale to 48 µm density variation is 3.09 for both R5 and the scans, versus 6.52 for R4. **Absolute contrast is weaker in R5.** The median high-frequency L\* standard deviation is 0.98 for R5, 2.05 for R4 and 1.87 for these scanned patches. The scans include scene detail, unknown tone curves, optics and scanner noise. We retain Kodak’s physical amplitude instead of raising it to match a scanner.

### Camera uncertainty

The two camera sensitivities are estimates. We tested the effect of converting three camera channels back into film exposures with known D55 white. For each revision we compare its camera prediction to its own direct spectral prediction through identical development. The input errors in stops are unchanged. Their visible consequences change with the balance. These are simulated input checks using measured spectra, separate from photographic validation.

| Data | X2D median ΔE00 R4 → R5 | Q1 median ΔE00 R4 → R5 |
| --- | ---: | ---: |
| 1,620 [sky radiances](https://github.com/spectralskylight/sky-measurements-2014/tree/f915674fc632593b03edd3068d09902924449bd9) normalized to 18% Y | 1.39 → 1.58 | 1.74 → 1.93 |
| 632 [natural surfaces](Independent-E100-R2.md#independent-checks-and-boundaries) | 1.47 → 1.28 | 1.43 → 1.26 |
| 11,234 [CIE skin records](https://doi.org/10.25039/TR.256.2025.DS1) | 1.96 → 1.61 | 1.91 → 1.59 |

The sky regression is real in this test. The camera data alone cannot distinguish all spectra. An exact comparison with the photographed scenes would need matched physical transparencies and known viewing conditions. [Physical validation](Physical-validation.md) remains deferred.

## Reproduce locally

Run in Bash from the repository root. Keep all downloads, images, archives, logs and crop points inside ignored private directories. Use fresh output folders. R5 needs eight public inputs and the dependencies in [requirements.txt](e100/requirements.txt). The scan study is optional. Neither those pictures nor the released stock library are opened during R5 rendering.

```bash
set -e
umask 077
uv venv --python 3.13.12 .work/e100-env
PY="$PWD/.work/e100-env/bin/python"
uv pip install --python "$PY" --only-binary :all: -r research/e100/requirements.txt
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
"$PY" -m research.e100.prepare --r5 --fetch
# Set X and Q to the private 3FR and DNG paths.
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r5 camera "$raw" --archive
done
```

For a single TIFF and preview omit `--archive`. The archive keeps both pre-development exposures and the full precision dye image. The default is D50 Lightbox. As in R4, use `project` to change backlight or view and `bracket` to change exposure. Both can run without the original RAW. R5 also supports `project --smooth` to suppress grain.

### Comparison viewer

Start from archived R4 camera proofs and the R4 matched bracket described in the [R4 instructions](Independent-E100-R2.md#reproduce-locally), using the same RAWs. Then add the following R5 controls. The released comparison and optional baseline audit are the only commands below that require the separate app environment.

```bash
out=output/E100-R5
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r5 d55 "$raw"
done
for cam in x2d q1; do
    proof="$out/$cam-camera.json"
    "$PY" -m research.e100.r5 project "$proof" --smooth --folder "$out/smooth"
    "$PY" -m research.e100.r5 project "$proof" --view lab_scan --folder "$out/scan"
    "$PY" -m research.e100.r5 bracket "$proof" --ev 0 --folder "$out/replay"
    "$PY" -m research.e100.r5 bracket "$proof" --ev 0.373890 --folder "$out/matched"
    "$PY" -m research.e100.portable "$proof"
done
(
    # Set FC_LAB here if the app lab is elsewhere.
    source env.sh
    "$PY" -m research.e100.r5_control --proof "$X"
    "$PY" -m research.e100.r5_control --proof "$Q"
    "$PY" -m research.e100.r5_control
)
"$PY" -m research.e100.r5_gallery --smooth-r4
"$PY" -m research.e100.r5_gallery --points .work/r5-points.json
node tests/e100_r5_gallery_check.cjs "$out/index.html"
```

The private points file is a JSON object with keys `sky`, `detail` and `shadow`. Each has `x2d` and `q1` entries containing normalized [x, y] centers from the top left. The viewer checks input and renderer identities, file hashes, equal R4/R5 exposure layers, and full-frame replay at 0 EV. It checks every PNG tile against the corresponding TIFF pixels. R5 [Slide 1](https://github.com/iamduo/fc/blob/a8a73c9/spec/v1/Slide.md) files use the same 81-band exchange as R4. They approximate the 401-band model for two D50 views.

### Audits

```bash
"$PY" -m research.e100.prepare --audit --fetch
"$PY" -m research.e100.field --fetch
"$PY" -m research.e100.r5_check --grain --colors
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
# Optional, six original public TIFFs from PhotonFolly, in page order.
"$PY" -m research.e100.scan_check "$SCANS"/Kodak_Ektachrome_100_example_{1..6}.tif
# Set SLIDE to the directory containing the Slide 1 reader scripts.
for cam in x2d q1; do
    "$PY" -m research.e100.verify_exchange "$SLIDE" "$out/$cam-camera"
done
```

For every new calibration, follow the [private visual log](../README.md#private-visual-log) procedure. Set `FC_VISUAL_LOG` to the shared private root, use the app environment and run `"$PY" -m research.e100_log --emulsion --note "…"`, then `"$PY" -m research.visual_log verify`. This compares both views against their pinned baselines, latest accepted versions and earlier independent proofs. Keep the released look and all existing recipes intact. The [rollback procedure](../README.md#stock-history-and-rollback) applies before any future default replacement.
