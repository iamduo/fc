# Independent E100 R10

26 December 2026 · Research only · [Mac and iPad status](../README.md#mac-and-ipad-parity)

**Keep the release stable.** R10A carries forward R8’s close match to Kodak’s neutral dye spectrum and grain strength. R10B shows we can replace the stock profile while keeping Film Computer’s slide engine. B comes closest on one exposure test, but a small change in the assumed exposure reverses that ranking. A and R8 give the smallest typical gray errors among these four. Both are too blue in bright grays relative to the measured targets.

## Two independent approaches

**[R10A](e100/r10a.py) changes the light that reaches the simulation.** The starting point is the camera’s white-balanced sensor data. [R8](Independent-E100-R8.md) uses a temperature estimate. A also keeps the green–magenta component of the recorded white. It solves for a spectrum in the three CIE daylight basis functions on the working grid. It refits the material prediction for that light and retains the earlier relative sky adjustment. White balance is an estimate. Camera sensitivity estimates and a daylight model cannot recover the exact light spectrum.

A keeps R8’s six-coat interaction model, [R7’s dye formation](Independent-E100-R7.md) and [R6’s unmodified dye spectra](Independent-E100-R6.md). The historical [Kodak test coating](https://patents.google.com/patent/US5399466A/en) is a proxy. A keeps the two-scale [R5 grain](Independent-E100-R5.md) fields and sets the strength in the new coating’s own units. It removes the older grain calibration’s dependence on K3. There is no separate halation pass.

**[R10B](e100/r10b.py) changes the stock inside the Film Computer process.** The starting point is the usual scene-linear Rec.2020 RAW conversion. B builds a 5 nm film layer from [Kodak E-4000](https://business.kodakmoments.com/sites/default/files/files/products/e4000_ektachrome_100.pdf) and the Status A measurement weights. It integrates the 1 nm D55 sensitivity against the 5 nm interpolation functions, uses monotone dye amounts inferred from the daylight steps before R7’s formation adjustment, and accounts for the clear base once.

B calls the Film Computer CPU slide operations with explicit inputs. It keeps the normal gray balance, color interaction, optics, halation, adjacency, area grain and viewing process. The log₁₀ exposure offsets from its gray solve are −0.89469, −0.92589 and −1.01444. They align the three records to 18% before switching to Lightbox. In an isolated control test, substituting the released layer back into this adapter reproduced the standard renderer pixel for pixel in both views, plain, default and grain off.

**Independence.** Only the released v3 Lightbox control reads the SpektraFilm 0.3.3 E100 profile. Neither candidate reads a released film profile or uses the K3 targets in development or rendering. The RAW runs used a separate environment and a fresh data directory with only eight derived tables for A or three for B. A Python audit hook rejected network connections and attempts to open installed stocks or target archives. The two [recorded identities](../filmcomputer/stock_versions.json) cover the render code and inputs. The released stock registry entries, shared renderer and previous recipes are unchanged.

## What Kodak can check

For the reversal exposure midpoint we used the two density increments in [ISO 2240, §5.6.3](https://preview.sist.si/sist-preview/34533/dfcdba1e25d14634a488a1c2141d7ee4/ISO-2240-2003.pdf). We approximate diffuse visual measurements using illuminant A times the photopic response, and approximate minimum density by the clear endpoint. This is an estimate of a useful reference exposure. It cannot certify an ISO speed.

* Clear density is 0.15747 D. At 0.20 and 2.00 D above it the exposures are 0.39504 and 0.02500 lux-seconds. Their geometric mean is 0.09938 lux-seconds.
* The Film Computer meter aims at a trimmed, weighted mean of 0.16 linear. A maps that value to the midpoint. R8 maps 0.18 to 0.10 lux-seconds. The difference is `log2((0.099384 / 0.16) / (0.10 / 0.18))`, or **+0.161 stop**. The new mapping is a hypothesis. The software meter has no calibration to actual film-plane exposure.
* At a **fixed physical exposure**, R8 and A develop identically on the 72 sampled neutral points. Their Status A errors in red, green and blue are 0.0226, 0.0046 and 0.0996 D RMS. B’s unbalanced layer reconstructs its own inputs at 0.0013 D pooled RMS. Those same inputs built the layer, so this measures reconstruction.

The [independent audit](e100/r10_check.py) and [released control](e100/r10_control.py) use the same instrument. The first row below maps the printed exposure axis to digital input using the midpoint hypothesis for **all four**. Lower error is better. In the second row the combined dye trace has no corresponding exposure label. We match D50 luminance alone before measuring color. The third row simply describes output brightness.

| Measurement | Film Computer v3 | R8 | R10A | R10B |
| --- | ---: | ---: | ---: | ---: |
| 72 steps × 3 density records, pooled RMS in D | 0.0904 | 0.1078 | 0.0590 | 0.0537 |
| Combined dye trace, D50 ΔE00 | 2.23 | 0.11 | 0.11 | 1.69 |
| Lightbox luminance for an 18% neutral input | 14.20% | 9.93% | 11.56% | 12.57% |

The difference between R8 and A on the first row comes from exposure mapping alone. B’s unbalanced layer gives 6.78 ΔE00 on the second row. Film Computer’s gray solve reduces that error at the expense of the near-exact density fit. The combined trace shares the individual dyes used in construction and supplies a consistency check.

### How fragile is the ranking?

Shift the shared digital input by the same amount for every model. Keep the 72 Kodak values and model settings fixed. These offsets apply to the test only. The entries are again pooled RMS in D.

| Common input shift | Film Computer v3 | R8 | R10A | R10B |
| --- | ---: | ---: | ---: | ---: |
| −⅓ stop | **0.1030** | 0.2357 | 0.1726 | 0.1390 |
| −⅙ stop | **0.0691** | 0.1704 | 0.1098 | 0.0806 |
| None | 0.0904 | 0.1078 | 0.0590 | **0.0537** |
| +⅙ stop | 0.1444 | **0.0579** | 0.0641 | 0.0923 |
| +⅓ stop | 0.2069 | **0.0655** | 0.1181 | 0.1529 |

A one-sixth-stop change is enough to change the leader in either direction. There is no measured basis for choosing a different offset per model or using this table to select an exposure for a photograph.

## What ColorReference can check

[Wolf Faust’s K3 files](https://www.colorreference.de/targets/index.html) describe developed Ektachrome-family targets. They provide densities, spectra and D50 color. They leave the patch lighting, original exposure and exact modern formulation undetermined. We use the [R7 grouping and duplicate checks](Independent-E100-R7.md) with six newer and ten older comparison batches. The three calibration batches used in earlier research are reported separately. Prior revisions have already been evaluated on these targets.

**Gray balance.** Interpolate each model’s D50 neutral scale to the measured L\* and compare color with ΔE00. Of 144 newer and 240 older gray patches, 138 and 230 fit the shared range. A global EV offset cannot change this comparison. R8 and A share the same neutral curve, so they share one column.

| Median ΔE00, lower is closer | Patches | Film Computer v3 | R8 and R10A | R10B |
| --- | ---: | ---: | ---: | ---: |
| Newer, all | 138 | 3.27 | **1.80** | 2.94 |
| Below 30 L\* | 59 | 1.22 | 0.73 | 0.87 |
| 30 to below 70 | 61 | 3.84 | 2.81 | 3.59 |
| 70 and above | 18 | **6.24** | 8.11 | 6.48 |
| Older, all | 230 | 2.84 | **1.66** | 2.51 |
| Below 30 L\* | 99 | 2.51 | 1.09 | 1.74 |
| 30 to below 70 | 93 | 2.97 | 2.15 | 2.86 |
| 70 and above | 38 | **2.89** | 4.66 | 3.15 |

The highlight errors are easy to miss in the overall median. A’s median b\* difference in the bright group is −8.53 and −4.82 in the two sets. B’s is −6.82 and −3.28. The simulations look bluer there. The 95th percentile of gray ΔE00 for A is 8.22 and 5.17, compared with 6.51 and 3.91 for B. B’s unbalanced layer alone has median gray errors of 7.86 and 7.11. These results give no basis for applying a global yellow filter. [R5](Independent-E100-R9.md#how-much-does-colorreference-tell-us) still has smaller overall gray errors in the earlier experiments.

**Dye optics.** Separately, infer only the three dye amounts from each patch’s three density readings, bounded by the clear and dark endpoints. Predict the spectrum and color without using those values as inputs. Keep every one of the 4,608 patches. This bypasses the camera and development and cannot establish which light formed a given patch.

| Set | Patches | A median / p95 ΔE00 | B median / p95 ΔE00 | A / B beyond 0.005 D in any record |
| --- | ---: | ---: | ---: | ---: |
| Newer | 1,728 | 0.497 / 3.74 | 0.497 / 3.74 | 451 / 451 |
| Older | 2,880 | 0.558 / 4.62 | 0.555 / 4.63 | 828 / 831 |

## Grain and sharpness

[Kodak E-4000](https://business.kodakmoments.com/sites/default/files/files/products/e4000_ektachrome_100.pdf) gives granularity **8** at gross visual density 1 through a 48 µm aperture. We average transmission through a circular aperture before converting to density. The table shows 1,000 times the standard deviation, averaged across five 640 × 640 simulated fields at seeds 11, 41, 137, 809 and 3011. A 36 mm film width determines the sampling pitch.

| Long edge | Film Computer v3 | R8 | R10A | R10B |
| --- | ---: | ---: | ---: | ---: |
| 11,664 pixels | 7.03 | 8.01 | 8.02 | 5.52 |
| 6,016 pixels | 6.86 | 8.01 | 8.02 | 5.39 |

A’s [grain calibration](e100/r10_grain.py) targets 8 by design. Its two spatial scales and color coupling remain assumptions, and the relative intensity away from density 1 relies on [Kodak 5294/7294](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-EKTACHROME-100D-5294-7294-technical-information.pdf). A scan includes the scanner’s own texture and the original subject. Matching the aperture statistic cannot prove the shape or color of individual grain clusters.

For a small horizontal modulation around density 1, the pooled response errors over 128 chart frequencies are 0.0109 and 0.0117 for A, 0.1536 and 0.1701 for B in the same width order. A inherited optics fitted to these curves. B keeps the general slide optics. This check omits the taking lens, scanner and display.

## How much does the light estimate help?

The [daylight audit](e100/r10_light.py) supplies the actual white of measured illumination to both direct camera methods. For a perfect diffuser, compare the predicted three layer exposures with the full measured spectrum integrated against the Kodak sensitivities. Errors are RMS in stops.

| Light samples | Count | R8 | R10A | A closer on |
| --- | ---: | ---: | ---: | ---: |
| [SKYSPECTRA horizontal irradiance](https://zenodo.org/records/8147546) | 1,799 | 0.0383 | 0.0170 | 1,765 |
| [Morimoto et al., Japan](https://zenodo.org/records/5217752) | 118 | 0.0375 | 0.0433 | 88 |

SKYSPECTRA covers three sites here. We excluded 4,169 incomplete spectra with missing wavelength coverage. On the second dataset a few large errors outweigh A’s more frequent smaller gains. An actual camera also has to estimate white.

For 307 measured reflectances under all 118 Japanese lights we simulated noiseless sensor readings, 36,226 combinations per camera. Layer exposure RMS for R8 / A / B is 0.175 / 0.176 / 0.325 stop for the X2D model and 0.176 / 0.177 / 0.321 for the Q model. B uses a D55-calibrated RGB transform as a proxy in this test. It bypasses the application RAW converter. These figures concern reconstruction of input light alone. They omit gray balancing, chemistry, viewing and grain.

## Photographs and decision

The private viewer places v3 Lightbox, R8, A and B together. Each starts from the same file and meter reading, D50 backlight, 36 mm gate, seed 137 and 0 EV manual adjustment, with assistance off. A second set of full-resolution TIFFs isolates grain. The current control with metering enabled also matched a fresh render from the current app source pixel for pixel. A separate no-meter comparison uses the default for new RAW imports on main.

The blind review used independently coded images, rotating each version through all four positions. Four isolated reviewers from the same AI model family compared visual resemblance with photographer-identified E100 scans. Two additional camera files from [raw.pixls.us](https://raw.pixls.us/) were rendered after the models were fixed. No photo or vote informed a parameter change. The comparisons are qualitative. Unrelated scans cannot establish the true appearance of the same scene on a physical slide. Photographs, inspection coordinates, review notes, ballots and logs stay private.

**Next question.** How reliably can an as-shot white distinguish illumination from camera white-balance error? Keep the exposure change separate from tint in that test. Preserve the R8 neutral comparison and recheck bright grays before considering any change. Known incident spectra and exposures paired with developed current E100 would resolve much of the ambiguity. [Physical photographic validation](Physical-validation.md) remains deferred.

## Reproduce privately

Follow the [R5 environment setup](Independent-E100-R5.md#reproduce-locally) with the pinned [dependencies](e100/requirements.txt). Set `X` and `Q` locally to the native X2D and original Q RAW paths. Use an empty, ignored output folder. The shared preparation command also verifies earlier revisions, so it obtains additional historical inputs. The RAW commands themselves need no installed profile. For the optional SKYSPECTRA check use the original horizontal CSV from [Balakrishnan et al.](https://zenodo.org/records/8147546) locally, subject to its license. Pass its path to `r10_light` with `--horizontal`.

```bash
set -e
umask 077
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
RP="$PWD/.work/e100-env/bin/python"
out=output/E100-R10
"$RP" -m research.e100.prepare --fetch --r5 --audit
"$RP" -m research.e100.r7_history --fetch
"$RP" -m research.e100.r10_check --k3 --grain > .work/r10-audit.json
"$RP" -m research.e100.r10_light > .work/r10-light.json
for raw in "$X" "$Q"; do
    for variant in a b; do
        "$RP" -m research.e100.r10 "$variant" "$raw" --folder "$out/assets"
        "$RP" -m research.e100.r10 "$variant" "$raw" --folder "$out/assets" --smooth
    done
done
"$RP" -m unittest discover -s tests -p 'test_e100*.py'
```

The optional comparison requires the installed Film Computer environment for the v3 control. Set `FC_LAB` inside the subshell if necessary. The generic [offline viewer](e100/r10_gallery.py) accepts optional private inspection coordinates with `--points`. It works without private review material. Select a point or drag a crop to compare native detail. TIFFs and inspection tiles require several gigabytes.

```bash
(
    source env.sh
    "$PY" -m research.e100.r10_control > .work/r10-release.json
    for raw in "$X" "$Q"; do
        "$PY" -m research.e100.r10_gallery --folder "$out" --controls "$raw"
    done
    "$PY" -m unittest discover -s tests -p 'test_e100_r10.py'
)
"$RP" -m research.e100.r10_gallery --folder "$out"
node tests/e100_r10_gallery_check.cjs "$out/index.html"
```

Both candidates have separate verified entries in the [private visual log](../README.md#private-visual-log). It uses the pinned shared RGB input, both views, and comparisons with the original and latest accepted renders. For a new calibration set the shared private log root, use `research.e100_log --r10 a` or `--r10 b` with `--note` and run `research.visual_log verify`. Preserve all previous runs and use the [rollback procedure](../README.md#stock-history-and-rollback) before replacing a released stock.
