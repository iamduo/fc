# Independent E100 R7

26 December 2026 · Research only

**R7 removes most of R6’s blue cast. Keep R5 as the leading candidate for gray balance.** R7 stays closer to Kodak’s exposure readings than R5, and R6 follows those readings most closely. These are different tests. The apps and earlier recipes are unchanged.

## What changed

A slide starts with three light-sensitive records. During [Kodak’s E-6 process](https://125px.com/docs/unsorted/kodak/z119-1.pdf#page=2), the first developer acts on exposed silver halide. Color development uses what remains. More exposure generally leaves less dye, making the slide brighter. Yellow dye absorbs blue light. A shortage of yellow lets too much blue through.

[Kodak E-4000 page 3](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) supplies three density readings at each daylight exposure. Each instrument filter sees a mixture of dyes. [Page 4](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=4) shows how each dye absorbs light across wavelengths, normalized so the three together make a reference gray. An amount of 1 means one dye’s contribution to that mixture. Absolute mass and the amount of silver consumed cannot be recovered from those charts.

- **R5** estimated absorption spectra from three ColorReference batches and adjusted the three exposure scales to match a reference gray.
- **R6** kept Kodak’s three individual spectra and solved for dye amounts that reproduce the 72 digitized exposure steps. The predicted gray at our middle exposure came out blue. [R6’s audit](Independent-E100-R6.md) shows why equating the two charts exactly fails.
- **R7** keeps R6’s spectra and camera exposures. It changes how much of each dye forms at intermediate exposures. The same development rule applies to both cameras, every scene and every pixel. The D50 lightbox and Lab Scan paths, diffusion and R5 grain model are unchanged.

### The assumption

Kodak gives no exposure for the normalized mixture. We assume the daylight gray step with the same D50 brightness as the **sum of the three individual dyes** should produce one unit of each. This is an explicit constraint on the development model. No source points were moved, no recorded photograph or ColorReference patch supplied a parameter, and the separately drawn combined curve is unused. R7 no longer reproduces every page 3 reading.

1. Invert the 72 Status A triples through the unaltered spectra, using R6’s zero separate base. Pool small reversals to make the inferred amounts decrease monotonically. This changes three inferred values by at most 0.00230 unit. Keep the two end values of each channel. Interpolate on log exposure.
2. Solve for equal D50 luminance by integrating transmitted light against the CIE observer. The resulting reference exposure is 0.0975345 lx·s. Before the adjustment the estimated amounts there are 1.03994 cyan, 1.00318 magenta and 0.85296 yellow.
3. Express each amount as a fraction `f = (amount − clear) / (dark − clear)`. Multiply the odds `f / (1 − f)` by a single constant for that dye. Choose each constant so that the new amount at the reference exposure equals 1. The factors are 0.93824, 0.99505 and 1.27543. The transformed fraction `k f / (1 − f + k f)` preserves both endpoints. The factors apply to odds, so yellow dye does **not** increase by 27.5% everywhere.

A fraction is a convenient description of the observed dye range. It does not measure silver or developer activity. Under colored light each layer still uses its own effective exposure. Historical [Ektachrome interimage research](https://opg.optica.org/josa/abstract.cfm?uri=josa-42-9-663) motivates testing interactions between layers, but gives no coefficients for current E100. On a neutral scale, any interaction proportional to the difference between two layer exposures disappears. The page 3 curve alone cannot identify it.

| Exposure relative to 0.10 lx·s | R6 yellow | R7 cyan | R7 magenta | R7 yellow |
| --- | ---: | ---: | ---: | ---: |
| −3 stops | 2.542 | 2.708 | 2.857 | 2.692 |
| −2 | 1.884 | 2.100 | 2.170 | 2.082 |
| −1 | 1.279 | 1.483 | 1.506 | 1.468 |
| 0 | 0.840 | 0.986 | 0.984 | 0.985 |
| +1 | 0.504 | 0.621 | 0.607 | 0.593 |
| +2 | 0.277 | 0.354 | 0.340 | 0.316 |
| +3 | 0.160 | 0.195 | 0.180 | 0.169 |

At 0.10 lx·s the simulated gray’s D50 b* goes from −7.70 to +0.09 at almost identical lightness. Zero is neutral on the blue–yellow axis. This is an expected consequence of the assumption, so it cannot validate R7.

## Checks against measurements

### Known Kodak exposures

Compare predicted Status A densities at all original exposure steps. The small R6 residual is a numerical round trip through inputs it was built to match.

| Error in density units | R5 | R6 | R7 |
| --- | ---: | ---: | ---: |
| Red RMS | 0.0271 | <0.0001 | 0.0226 |
| Green RMS | 0.0059 | <0.0001 | 0.0046 |
| Blue RMS | 0.1274 | <0.0001 | 0.0996 |
| Largest absolute error | 0.2119 | <0.0001 | 0.1731 |

### Finished ColorReference slides

[Wolf Faust’s K3](https://www.colorreference.de/targets/index.html) is a 35 mm IT8.7/1 scanner target. The reference files describe the Ektachrome family. They do not specify the original exposures, exact emulsion or development history. The six newer sets were already known from earlier work. We froze R7 before examining eleven older archives. E141011 duplicates E140430 across the patch measurements and spectra, leaving ten distinct historical sets. Their production tags span 2011–2017, so treat them only as a family-level check. Both groups exclude all three batches used to estimate R5 optics. R7 still uses the existing R5 grain normalization, which depends on those three batches.

**Gray balance.** For each model, expose a neutral D55 ramp, develop it and project without grain under D50. At each measured gray patch’s L*, interpolate the model color. Compare to the recorded color using ΔE00. Lower is better. Matching lightness removes tone response from this check. One patch per set fell outside the common brightness range, leaving 368 of 384 grays.

| Median ΔE00 | R5 | R6 | R7 |
| --- | ---: | ---: | ---: |
| Six newer sets, 138 grays | **1.48** | 7.85 | 1.80 |
| Dark, L* below 30, 59 | 0.79 | 5.02 | **0.73** |
| Middle, 30 ≤ L* < 60, 43 | **1.49** | 8.38 | 2.07 |
| Bright, L* ≥ 60, 36 | **4.11** | 10.15 | 6.94 |
| Ten older sets, 230 grays | **1.22** | 7.11 | 1.66 |

R5 had the lowest median in all 16 distinct sets. The 95th percentiles for R5 / R6 / R7 were 5.18 / 10.79 / 8.22 on the newer sets and 2.47 / 8.96 / 5.17 on the older ones. Counting the duplicate would give historical medians of 1.21 / 7.12 / 1.66.

**Dye amounts.** Solve for relative amounts from the three measured Status A readings alone with Kodak’s dye spectra. This is an inference conditional on those spectra and the base assumption. The quantities below are medians for GS12 in the six newer sets. The model rows use the measured lightness of each patch. R5’s own density predictions are converted into Kodak units for this comparison.

| GS12 estimate | Cyan | Magenta | Yellow |
| --- | ---: | ---: | ---: |
| Inferred from target | 1.019 | 1.008 | 1.023 |
| R5 | 1.009 | 1.006 | 1.005 |
| R6 | 1.041 | 1.004 | 0.854 |
| R7 | 1.001 | 1.001 | 1.001 |

Testing all eight corners of ±0.005 D label rounding moves the newer GS12 yellow estimate by at most 0.007 unit. This is small compared with R6’s 0.169 deficit. R7’s remaining median yellow shortfall grows to 0.087 unit in bright grays, with median b* error −7.36. The corresponding historical figures are 0.053 and −4.53. The development rule tapers back toward R6 in highlights because it preserves the clear endpoint. These results motivate checking the clear-film spectrum and high-exposure response independently.

**Optics only.** Infer a fresh mixture per patch from its instrument readings, then predict its D50 color and spectrum. This bypasses the exposure and development model. The R6 and R7 scores must be identical. The instrument readings, colors and spectra describe the same physical samples and may share measurement errors.

| D50 ΔE00 median / 95th percentile | R5 optics | Kodak optics, R6 and R7 |
| --- | ---: | ---: |
| 1,728 newer patches | 0.236 / 0.611 | 0.427 / 0.809 |
| 2,880 older patches | 0.252 / 0.654 | 0.463 / 0.894 |

On the newer patches, spectral density RMS over 400–700 nm is 0.121 D for Kodak optics and 0.0128 D for R5 optics. The Kodak discrepancy is concentrated at 400 nm. Restricting to 420–680 nm gives 0.0366 D and 0.0121 D respectively. Report both ranges. For 456 newer patches, at least one inferred amount falls outside R6’s original neutral-step range. This persists for 448 at all eight rounding corners. The count is 842 of 2,880 on the older sets before rounding perturbation. The low color errors obtained by allowing a free mixture do not establish that our development curve can produce it.

## Camera and grain checks

The R5 fields, random seed, layer coupling, 48 µm aperture and R6 conversion to Kodak dye units are unchanged. At visual density one the five-seed mean RMS is 8.004 at 11,664 pixels and 8.009 at 6,016 pixels across 36 mm. Kodak specifies 8. This checks strength at one density. It leaves the shape of real grain uncertain.

With known D55 illumination, compare each camera reconstruction to the full spectrum through that same revision. This checks camera sensitivity to the model. It cannot rank fidelity to real film.

| Median ΔE00 | X2D R5 / R6 / R7 | Q1 R5 / R6 / R7 |
| --- | --- | --- |
| 1,620 skies | 1.58 / 1.37 / 1.60 | 1.93 / 1.72 / 1.96 |
| 632 natural surfaces | 1.28 / 1.48 / 1.29 | 1.26 / 1.45 / 1.30 |
| 11,234 skin samples | 1.61 / 1.98 / 1.62 | 1.59 / 1.94 / 1.60 |

See [R5’s source list](Independent-E100-R5.md#camera-uncertainty). [Matched photographic validation](Physical-validation.md) remains deferred. The visual comparison uses a common input and fixed exposure and is a separate check.

## Reproduce privately

Use Bash and the independent Python environment in the [R5 instructions](Independent-E100-R5.md#reproduce-locally). Keep the [R6 proofs](Independent-E100-R6.md#reproduce-privately) and inspection points. Set `X` and `Q` locally to the two RAWs. Start with a fresh private output folder. The audit switch supplies additional verification files. For the optional camera test prepare the R5 field datasets and add `--colors` to the audit.

```bash
set -e
umask 077
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
PY="$PWD/.work/e100-env/bin/python"
"$PY" -m research.e100.prepare --r5 --fetch
out=output/E100-R7
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r7 camera "$raw" --archive
done
for cam in x2d q1; do
    proof="$out/$cam-camera.json"
    "$PY" -m research.e100.r7 project "$proof" --smooth --folder "$out/smooth"
    "$PY" -m research.e100.r7 project "$proof" --view lab_scan --folder "$out/scan"
    "$PY" -m research.e100.r7 bracket "$proof" --ev 0 --folder "$out/replay"
    "$PY" -m research.e100.portable "$proof"
done
"$PY" -m research.e100.r7_gallery --points .work/r5-points.json
node tests/e100_r7_gallery_check.cjs "$out/index.html"
"$PY" -m research.e100.prepare --audit --fetch
"$PY" -m research.e100.r7_history --fetch
"$PY" -m research.e100.r7_check --k3 --history --grain
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
```

With a separate Slide 1 reader checkout, run `"$PY" -m research.e100.verify_exchange ../../spec/v1 "$out/$cam-camera"` for each camera. The viewer’s gray card slider leaves both photographs fixed. Use the linked 16-bit TIFFs for numerical inspection.

For a new calibration, use the app environment, set `FC_VISUAL_LOG` to the shared private root, run `"$PY" -m research.e100_log --formation --note "…"` and verify with `"$PY" -m research.visual_log verify`. Keep all intermediate runs. Follow [rollback](../README.md#stock-history-and-rollback) before changing a released default.
