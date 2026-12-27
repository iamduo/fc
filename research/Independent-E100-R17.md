# Independent Ektachrome E100, R11 through R17

**R16 is the reference experiment for Kodak’s published exposure interval. R17 adds a testable highlight hypothesis. Keep v3 Lightbox in the apps.** On the part of the gray ramp that Kodak shows, R16 and R17 give exactly the same answer. R17 can make substantially more of the colors in the Ektachrome-family archive. It costs some accuracy on Kodak’s wavelength test. The evidence does not identify a universal winner.

## What would settle the question?

The [long-term E100 development experiment](E100-development-experiment.md) records the follow-up checks on this frozen model and the measurements that could distinguish the remaining explanations.

Photograph the **same scene** on current E100 and the digital cameras under measured light. Record exposure brackets, process, film lot and the spectra transmitted by the developed slides. Predict those slides from the digital data before opening the answers. Keep the whole scene, roll and lighting setup out of the calibration set. Compare transmission first, then color under a specified light and image texture at a specified magnification. [Physical photographic validation](Physical-validation.md) remains [deferred](../Film-Computer-Strategy.md#nice-to-have).

The evidence available now answers several smaller questions.

| Test | What goes in | What it tells us |
| --- | --- | --- |
| [Kodak E-4000](https://business.kodakmoments.com/sites/default/files/files/products/e4000_ektachrome_100.pdf#page=3) | Known daylight exposure or wavelength | Consistency with the curves used to build the model |
| Hidden intervals | Earlier points of a known curve | How well an extrapolation recovers the missing points retrospectively |
| [ColorReference K3](https://www.colorreference.de/targets/index.html) gray steps | Lightness of a developed patch | How far its predicted hue and saturation miss at that brightness |
| K3 colors | Three measured densities of a developed patch | Whether a possible set of three layer exposures can produce those readings and predict a similar color |
| Independent spectral scenes | A known spectrum and simulated camera signals | How well three channels recover the exposures a given film model would see |
| Blind inspection | Matched photographic proofs and examples of real slides from other scenes | Plausibility and visible artifacts under the particular reproduction conditions |

K3 supplies the **output** of a photographic process. It does not say how much light of each wavelength reached each patch. Recovering one possible exposure per layer is an inverse problem. The three inferred exposures need not correspond to any natural subject. Even a perfect K3 density match cannot validate the scene-to-slide transformation. All ΔE00 values below use CIEDE2000 before display clipping unless explicitly described as TIFF measurements. A smaller error means better agreement on that particular test.

## What changed

Each step extends [R10A](Independent-E100-R10.md) or its descendants. The released control alone requires the installed SpektraFilm profile. The new fits use no released output or blind ballots. R5 provides a separate comparison because its optical calibration uses three K3 archives.

| Version | Change | Decision and uncertainty |
| --- | --- | --- |
| [R11](e100/r11.py) | Register relative first-development rates using the unit mixture of the three individual Kodak dyes. Keep geometric mean gain one. | The inferred common exposure is 0.09347 lx·s, with multipliers 1.137, 1.063 and 0.828. Kodak does not say this is the exposure of its normalized dye mixture. |
| [R12](e100/r12.py) | Average two daylight estimates, one using the as-shot chromaticity and one using temperature. | A fixed midpoint helps with some white-balance errors. It regresses on measured direct sunlight. |
| [R13](e100/r13.py) | Bound the sky correction using local support in the training colors and the derivative of the camera mapping. | Small average gain on proxy sensors. The two actual camera sensitivities remain estimates. |
| [R14](e100/r14.py) | Solve for layer inputs before the records inhibit each other, using the developed 1.0 equivalent neutral density thresholds. | This avoids treating the observed threshold as a direct measurement of initial absorption. A conservative alternate. |
| [R15](e100/r15.py) | Allow first development on red and green to slow the blue reaction through one extra signal. | Rejected. The estimated isolated red-to-blue effect is much too large on a historical comparison. |
| [R16](e100/r16.py) | Limit how rapidly that signal can form. Keep the same single blue calibration condition. | Retain as the in-range reference. The response law and rates are hypotheses. |
| [R17](e100/r17.py) | Predict remaining dye beyond the last printed exposure. Recompute available silver and the same blue constraint. | Better color range. The extra stop is unmeasured. Keep this extension separately identifiable. |

All seven keep the R10A meter and spatial grain, the individual E-4000 dye shapes, the historical six-coat approximation and its primary iodide inhibition strength. No K3 file, photographic proof or released profile is needed to render a new frame. The two-scale grain model inherits R5’s scan-informed coupling and the [5294/7294 trend](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-EKTACHROME-100D-5294-7294-technical-information.pdf#page=3). A related motion product and an older coating are imperfect proxies.

### Keeping the tests separate

The original plan for R11–R16 required a monotone gray scale with unchanged endpoints, improvement on both K3 cohorts in median and bright gray error against R10A, reporting of dark and tail errors, fixed-exposure RMS no worse than 0.05902 D, combined dye error below 0.2 ΔE00 and granularity within 5% of 8. The neutral change meets these criteria. None of them guarantees scene accuracy. The earlier R5 control still wins on some tests.

R16 was fixed before examining the Q60, direct solar, Dutch daylight and forest sets. R17 is a separate follow-up motivated by the previously observed bright limit. It preserves the observed endpoints as samples but deliberately tests a wider exposure domain. Results on those earlier sets for R17 are rechecks. The additional early K3 archive comparison was specified after R17 was fixed and before obtaining those files. The violet test was formulated later. We report its failure on visible color separately. The private decision notes and every intermediate proof stay local.

## Reading the Kodak measurements

[The response audit](e100/series_response.py) evaluates each published, positive sensitivity sample as a triangular 1 nm exposure. It solves for the extra stops needed to reach one unit after development. The conversion uses 0.683 from the radiant exposure units and the photometric scale. Each layer is normalized once to unit D55 response after inversion. We expose the residual discrepancy from that normalization. The spectral shape and the isolated blue condition are calibration inputs.

| Check | R8 / R10A | R11–R13 | R14 | R15 | R16 | R17 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 77 wavelength thresholds, RMS stops | 0.445 | 0.411 | 0.318 | 0.107 | 0.107 | 0.116 |
| 72 daylight steps × 3 records, RMS D | 0.0590 | 0.0560 | 0.0560 | 0.0560 | 0.0560 | 0.0560 |
| Combined dye at equal D50 luminance, ΔE00 | 0.107 | 0.140 | 0.140 | 0.140 | 0.140 | 0.140 |

The [daylight test](e100/series_check.py) keeps every measured log exposure unchanged. RMS errors for the red, green and blue readings go from 0.0226, 0.0046 and 0.0996 D to 0.0474, 0.0215 and 0.0818 D. Better blue agreement outweighs worse red and green in the pooled error. The combined dye check gets slightly worse. See [R6](Independent-E100-R6.md) for why the Kodak normalized dye mixture and a specific exposure cannot safely be equated.

The [app comparison](e100/series_control.py) converts these exposures into scene input levels using the R10A meter. Under that convention v3 scores 0.0904 D, R8 0.1078, R10A 0.0590, R10B 0.0537, and R11–R17 0.0560. The direct R10B layer scores 0.00128 D on the curve used to make it. The app has no corresponding direct physical-exposure input. Keep the meter and direct comparisons separate.


### What convergence means

The [agreement test](e100/series_agreement.py) compares the frozen models after calibration. Film Computer v3 reads the E100 profile by [Andrea Volpato, SpektraFilm](https://github.com/andreavolpato/spektrafilm). Its metadata credits data sheets and other technical sources. It gives no per-curve provenance. Film Computer supplies its own RAW path, exposure model, development, grain and display. A comparison with v3 cannot establish what the full SpektraFilm application would predict.

Weight each channel by D55 and scale it to unit area. Sum the pointwise minimum of the two resulting distributions. This removes absolute speed. The common 1 nm grid linearly interpolates v3's 5 nm sensitivities. An alternate check contracts R17's integrated sensitivity onto the original 5 nm basis for piecewise-linear input.

| Shape overlap | Red | Green | Blue |
| --- | ---: | ---: | ---: |
| Film Computer and R17, 1 nm | 98.95% | 98.81% | 98.29% |
| Film Computer and R17, 5 nm | 98.44% | 98.49% | 98.24% |
| Film Computer and E-4000, 1 nm | 99.26% | 99.25% | 98.60% |
| R17 and E-4000, 1 nm | 99.48% | 98.97% | 98.94% |

Kodak's graph specifies a **developed** threshold. Comparing input shapes tells us only which wavelengths contribute. To compare the predictions after development, assign each model its own unit of [equivalent neutral density](https://downloads.bbc.co.uk/rd/pubs/reports/1975-16.pdf#page=9). Solve for the three dye amounts that jointly transmit one tenth of each XYZ component of the chosen white, including the profile's fixed absorption. This is a reproducible approximation to visual neutrality. The following values use an assumed exposure scale for v3. Neither model received an additional fit to minimize the errors.

| 77 published samples, RMS stops | Film Computer v3 | R17 |
| --- | ---: | ---: |
| D50 neutral | 0.404 | 0.114 |
| D50 after removing one global speed difference | 0.375 | 0.113 |
| D55 neutral | 0.403 | 0.119 |
| D65 neutral | 0.401 | 0.130 |
| Illuminant A neutral | 0.412 | 0.107 |

R17's 0.116 in the first table uses Kodak's dye units directly. The two tests differ slightly by construction. The result favors R17 on the data it used to infer both spectral inputs and inhibition. The graph was measured at 1/10 s. The characteristic curves specify 1/100 s.

For a separate exercise, use the reflectance spectra of 532 natural objects from [Gutiérrez et al.](https://doi.org/10.6084/m9.figshare.25705380.v4) and [100 NIST skin samples](https://www.nist.gov/programs-projects/reflectance-measurements-human-skin). Bypass RAW conversion, automatic scene metering, grain and spatial effects. Use one exposure convention and a common D50 observer. At reference exposure, the median output difference is **3.01 ΔE00** under D55, 2.78 under D65 and 4.01 under illuminant A. Under D55 the RMS layer differences are just 0.001, 0.004 and 0.012 stop respectively. Giving both models exactly the same D55-relative channel values still leaves 2.99 ΔE00 under D55, whether using v3 or R17 inputs.

At the other end of the process, give both models the same measured Status A densities. Limit dye amounts to the neutral endpoints and remove patches that either optical model cannot reach to within 0.005 D per channel. Among 1,338 of the 1,584 newer colored patches, the two predicted colors differ by a median **0.52 ΔE00**. Median errors against the supplied labels are 0.51 for v3 and 0.42 for R17 on this conditional subset. Including all 1,584 gives 0.55 and 0.46. This points to exposure-to-density behavior as an important source of disagreement. The two populations differ, so subtracting their errors would be meaningless.

### Where the layer model fails

[R16](e100/r16.py) limits an auxiliary inhibitory signal released from the red and green records. Each donor's fractional reaction rate v per bath enters as v/(1+v). The blue multiplier comes from one integrated condition on Kodak's blue sensitivity. There is no measured per-layer rate law for present-day E100 here. See [the historical emulsion example](https://patents.google.com/patent/US5399466A/en), [the reversal interimage discussion](https://www.imaging.org/common/uploaded%20files/pdfs/Papers/1997/IST-0-4/62.pdf#page=2) and [R8](Independent-E100-R8.md).

At the second position from [US6737229B2, Table 2](https://patents.google.com/patent/US6737229B2/en), the historical red-to-blue response is +0.22 D. R15 predicts +0.536, R16 +0.223 and R17 +0.232. The green-to-blue entry is **−0.08**. R16 predicts +0.196 and R17 +0.204. The sign remains wrong in this isolated test. The flash spectra, isolation method and earlier coating matter. These values cannot identify the current coating's chemistry.

[Process perturbations](e100/series_process.py) use the E100G strips in [Kodak Z-119 chapter 15](https://125px.com/docs/techpubs/kodak/z119-15.pdf#page=12) with the [chapter 13 control levels](https://125px.com/docs/techpubs/kodak/z119-13.pdf#page=3). Comparing six-component directions at the outer temperature settings gives cosines of 0.992, 0.994 and 0.997 for R14, R16 and R17. The bath comparison gives 0.976, 0.947 and 0.955. A high cosine only tests direction. A [separate 5294 graph](e100/series_motion.py) favors R10A over R16/R17 using both Status A and M assumptions. It covers 292 of 338 columns with all three colors legible. Testing different ink thresholds and small plot shifts preserves that ordering.

### Why R17 extends the bright end

Holding the last plotted value forever forces an abrupt stop to a falling curve. R17 fits the last nine **unregistered** effective dye amounts per record and preserves every R16 registered gray sample. Beyond the plotted end Hₑ ≈ 1.033 lx·s it evaluates

    A(H) = A(Hₑ) × [ f + (1 − f) × (H/Hₑ)^(−k) ]

The common residual fraction f is 0.307. The three rates k are 1.179, 1.072 and 1.027. A distribution of reaction rates among surviving grains can produce this law. The fit measures neither grain rates nor the actual film base. R17 uses the implied asymptote in its remaining-silver calculation, solves the original isolated blue constraint again, then limits each exposure to one additional stop. The blue multiplier moves from about 6.70 to 6.36. Non-neutral predictions can therefore change even inside the original interval.

The [forecast audit](e100/series_highlight.py) temporarily removes the final four or eight steps and repeats the fit on the remaining data. The following are errors in Status A units. These are retrospective forecasts, with overlapping test intervals.

| Extrapolation | Last four, window 8 | Last eight, window 8 | Worst across windows 6, 8, 10, 12 |
| --- | ---: | ---: | ---: |
| Flat | 0.0334 | 0.0811 | 0.0811 |
| Exponential | 0.0039 | 0.0216 | 0.0255 |
| Power, R17 | 0.0044 | 0.0069 | 0.0073 |
| Reciprocal | 0.0046 | 0.0068 | 0.0080 |
| Hill | 0.0027 | 0.0108 | 0.0109 |

Other laws win individual windows. The power law limits the worst error here. The related motion graph provides no complete later exposure triple to verify it. Across 4,096 test inputs, maximum lookup versus direct development error was 0.025 ΔE00 in R16 and 0.021 in R17. This checks implementation accuracy only.

## Testing with developed slides

[Wolf Faust's K3](https://www.colorreference.de/targets/index.html) is a 35 mm IT8.7/1 target. The supplied files identify the Kodak Ektachrome product family. They do not identify each sample as today's E100. A file may describe a batch of slides. Patches within a file and files sharing production dates are correlated.

Exclude the three R5 calibration archives and the one duplicate found in [R7](Independent-E100-R7.md). Sort by patch ID before checking fingerprints of measured color labels in the [32 earlier archives](e100/series_archive.py). All 32 were distinct from each other and the earlier study. They span 15 production months. The six newer files span just two. Twenty-one of the additional files also give the three density readings required for the color test.

### Color of gray at the same brightness

Compare the D50 color of a predicted gray ramp to the labeled gray patches inside the previous common interval, L* 0.322 to 86.904. All entries are median ΔE00. Counts give included versus available steps. The last two rows use separate historical materials.

| Sample | Film Computer | R5 | R10A | R10B | R16 and R17 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Newer K3, 138/144 | 3.27 | 1.48 | 1.80 | 2.94 | 1.77 |
| Newer K3, 18 bright | 6.24 | 5.04 | 8.11 | 6.48 | 4.73 |
| Newer K3, 59 dark | 1.22 | 0.79 | 0.73 | 0.87 | 0.62 |
| Historical K3, 230/240 | 2.84 | 1.22 | 1.66 | 2.51 | 1.36 |
| Early K3 with densities, 483/504 | 1.97 | 1.19 | 1.20 | — | 1.09 |
| Early K3 without densities, 253/264 | 1.79 | 1.33 | 1.19 | — | 1.20 |
| Kodak Q60 E3, 345/360 | 1.56 | 1.54 | 1.75 | 1.57 | 1.54 |
| Kodak Q60 E1, 1,450/1,512 | 1.37 | 1.63 | 2.09 | 1.76 | 1.87 |

Against R10A, the new ladder improves on bright grays in all six newer files. Its overall median improves in four. The production group from May 2019 regresses from 1.177 to 1.213. The newer 95th percentile improves from 8.22 to 5.07, with v3 at 6.34. The [Q60 archive](https://github.com/gingerbeardman/Kodak-Q60-IT8-Reference-Files) gives a separate check across 15 E3 and 63 E1 files. E3 bright gray improves in 14 files, with the pooled median going from 3.31 to 1.56. Dark gray worsens from 1.24 to 1.33. E1 favors v3. See [Kodak's target types](https://scarse.sourceforge.net/docs/kodak/Q60-order.pdf#page=2).

**What the common interval hides.** Restore every step and use the nearest predicted endpoint where needed. On the six newer clearest steps, R17 reaches all six brightnesses that R16 missed, yet the median error falls only from 12.14 to 11.37. The simulated clear end is too blue relative to those patches. The overall median across all 144 remains 1.87. On the ten historical clearest steps the median falls from 8.42 to 6.58 and nine still exceed R17's range. Dividing each spectrum by the clearest step before comparing the remaining grays favors R10A on the newer set, 5.03 versus 5.97 for R16 and 5.33 for R17. [Minimum density need not be neutral](https://cdn.standards.iteh.ai/samples/2079/3b30a26a9a9349e1bf8fce9a0750699d/ISO-12641-1997.pdf#page=7). We do not neutralize the slide in the renderer.

### Which colors can the model make?

[Fit three independent layer exposures](e100/series_gamut.py) per colored patch to its measured Status A densities, within each model's exposure range. Pass those exposures through the actual development function. Leave the color labels and measured transmission spectra out of the solver. Count a match when all three absolute density errors are at most 0.005 D. Report the color error on **all** patches, including misses. Failures to converge are counted separately. All final fits converged.

| Group | Colors | R16 matches | R17 matches | Median ΔE00, R16 → R17 | 95th percentile, R16 → R17 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Newer | 1,584 | 1,139 | 1,453 | 0.506 → 0.436 | 3.80 → 0.95 |
| Historical | 2,640 | 1,827 | 2,232 | 0.570 → 0.505 | 4.66 → 1.28 |
| Early, opened after R17 | 5,544 | 3,943 | 5,219 | 0.688 → 0.604 | 4.18 → 1.28 |
| All | 9,768 | 6,909 | 8,904 | — | — |

The gain is 1,995 matches with zero lost. The 95th percentile improves in each of the 21 additional files. At 0.001 D the totals are 6,855 versus 8,787. At 0.010 D they are 6,990 versus 9,104. The gain persists across tolerances. The inference has three free inputs and three readings, and the color data describe the same developed patch. This is evidence for an expanded attainable range. It gives no percentage accuracy for a scene. [The private swatch viewer](e100/series_patches.py) exposes each included patch and marks display clipping.

### An optical change we rejected

Historical film 201 includes UV absorbers in [US5399466A](https://patents.google.com/patent/US5399466A/en). [The violet diagnostic](e100/series_violet.py) adds a hypothetical fixed absorption edge, using only R5's 576 original calibration positions to estimate it. Ten different files without supplied densities provide 2,880 spectra. Infer nonnegative dye amounts at 450–690 nm only. Predict 400–430 nm without looking at those bands.

RMS density error in violet falls from 0.269 to 0.058 D across these files. All ten improve, including the eight that explicitly state opal geometry in the spectral file. But the 72-step Kodak error worsens from 0.05595 to 0.06044 D and the newer median color error for unbounded nonnegative dye mixtures rises from 0.427 to 0.497. The edge might be a feature of the substrate, coatings, measurement apparatus or these particular batches. It remains an evaluation-only hypothesis. It made no change to the registered renderers.

## Light, cameras and grain

An RGB camera collapses the spectrum to three numbers. [The camera audit](e100/series_camera.py) simulates cameras with known responses to the same light and checks predicted layer exposures, including the response to perturbations. The reference for each model is its own direct spectral integral. This does not establish the correct rendering of a real E100 slide.

* On 41 pairs of proxy sensors, R13 reduces the sky RMS from 0.1402 to 0.1388 stop and improves 25 of 33 model groups. A [white-balance constraint](e100/series_white.py) improved only 8 groups with appropriate matrices. It improved 29 with deliberately different matrices and none after a 0.05 stop error in the D55 condition. We did not add that constraint.
* In [the independent checks](e100/series_external.py), 1,056 [forest reflectances](https://zenodo.org/records/3269920) under D55 give 0.0351 → 0.0344 stop for the X2D and 0.0373 → 0.0367 for the original Q, from R10A to R17. The files start at 390 nm. Endpoint extension below this wavelength is an assumption.
* [Balakrishnan et al., SKYSPECTRA](https://zenodo.org/records/8147546) and the [CIE 2023 paper](https://doi.org/10.25039/x50.2023.OP026) provide separate direct and horizontal irradiance. In the direct set, 2,066 of 2,083 measurements passed the light checks. On the measured 420–780 nm region the daylight midpoint regressed from 0.0111 to 0.0198 stop. The [Dutch daylight set](https://zenodo.org/records/7328594) improved from 0.1012 to 0.0895 across 1,637 of 2,022 samples, with a regression in shade. The 118 [Japanese illuminants](https://zenodo.org/records/5217752) improved from 0.0433 to 0.0311.
* [Morimoto et al., outdoor scenes](https://zenodo.org/records/13384475) supply measured radiance over 400–700 nm. On [49,152 spatial samples with five reported whites](e100/series_maps.py), R10A, R16 and R17 all land around 0.12 stop against the same R16 reference. A direct white-balanced approximation gives about 0.28 stop. The spatial samples are correlated and the camera whites are synthetic.

[The grain check](e100/series_check.py) measures about 8.02 at both native sampling pitches, against Kodak's 8 at a 48 µm aperture and gross visual density 1.0. This is a calibration condition. [The texture check](e100/series_texture.py) separately compares smooth 48-pixel squares from [PhotonFolly's examples](https://www.photonfolly.com/analog/examples/Kodak_Ektachrome_100/Kodak_Ektachrome_100.html). In 21 eligible regions from two frames, neighboring lightness residuals have median correlation about 0.55. At matched mean colors, R10A through R17 give about 0.52. The scan lightness residuals also have higher RMS, about 1.87 versus 0.99. Scanner processing, sensor noise and fine scene details can all contribute. Scaling grain to the apparent variance of a scan would bake these effects into the film.

## Photographic controls

The private study uses 16-bit sRGB TIFFs, a D50 lightbox, 36 mm gate, zero manual EV and no assistance. Preserve the original image orientation, shared input gain, D50 and full-frame noise coordinates within a row. Compare Fit first and 1:1 separately. Keep Auto and Camera Exposure separate. The [native grid](e100/series_photos.py) samples every nineteenth pixel in both directions. Its ΔE00 measures movement, with no correct answer implied.

The v3 controls come from the earlier R10 study. [Replaying the release](e100/series_replay.py) verifies the input and every native channel on both metered images. In the profile-swap control, reinsert the real v3 profile in the R10B adapter. Both cameras reproduce the original v3 TIFF pixels exactly under Auto, Camera Exposure v1 and Auto with grain off. This isolates the profile change, including the gray solve it induces. The second comparison keeps R17 fixed and changes its input between the Film Computer scene-linear RGB path and direct camera reconstruction. This includes the illuminant and spectral estimation. Neither comparison isolates an individual chemical parameter.

Camera Exposure v2 on main at `8fb82fb` changes the X2D's fixed +2 EV to a luminance-dependent gain. It leaves the two Auto results and Q1 baseline unchanged. The original proofs retain v1. [The separate v2 test](e100/series_profile.py) verifies the complete native RGB checksum against the newer app. The shared paths use that RGB image. The direct path applies the same gain at the corresponding native sensor pixels. The change is upstream of the E100 stock.

The first blind review used six separate AI sessions from one model family, balanced placement of six versions and anonymized reference scans of different subjects. Count ties and keep each scene separate. A duplicate-crop check tests whether identical texture is recognized. A second group of four fresh sessions rated magnitude on 816-pixel pairs, with balanced left and right positions and two identical pairs per session. No review was used to adjust a candidate. Individual judgments, the reference credits, photographs and decoded keys remain private. A personal blind viewer records E100 plausibility and preference separately in memory.

**Decision.** Retain R16 for in-range investigations. Retain R17 as the independent extended-range candidate. Preserve v3 as the default, all earlier revision identities and the archived rejected runs. An independent measured exposure series is still needed to resolve the remaining discrepancies. The highest-value observations would combine light spectra and intensity, a series of exposures per color, final transmission spectra, and isolated plus overlapping layer exposures on identified current stock.

## Reproduction

Use the [R5 environment setup](Independent-E100-R5.md#reproduce-locally) and [locked Python packages](e100/requirements.txt). Set X and Q to the two native input files. Keep all data and output local. Run from the root of a clean experimental worktree. The full viewer with large TIFFs and lossless zoom tiles needs substantial disk space. A single proof can run separately.

```bash
set -e
umask 077
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
RP="$PWD/.work/e100-env/bin/python"
U="$PWD/.work/rnext"
V="$PWD/output/E100-Next"
mkdir -p "$U/reserved" "$U/earlier"
"$RP" -m research.e100.prepare --fetch --r5 --audit
"$RP" -m research.e100.r7_history --fetch
"$RP" -m research.e100.series r17 "$X" --folder "$U/example"
"$RP" -m unittest discover -s tests -p 'test_e100_series.py'
```

The shared preparation builds tables for earlier comparisons as well. R11–R17 need only the entries in [INPUTS](e100/spectral.py) and the 5294 grain trend to render. The private renders used a clean data directory with only those files. For a compact proof add `--compact`. Add `--shared` to run the same stock on scene-linear RGB. An existing destination is preserved.

### Recreate the reports

The additional archive inputs stay outside version control. Use the source versions named above. In `$U/reserved` place the Q60 master ZIP (commit `640daa51e6f6bf0a119527b8daeae04c79cb138b`) as `q60.zip`, the Nordic forest `forest380_850_5.tar.gz`, the SKYSPECTRA FR-VLX `spectral_direct_irradiance.csv` as `direct.csv`, `spectra_si.xlsx` and `z119-15.pdf`. The readers check hashes. For optional exercises, put the six numbered `outdoor_sceneN.zip` files under `$U/maps`, set HORIZONTAL to the SKYSPECTRA horizontal file and SCANS to the private directory with the six example TIFFs in source order.

```bash
run_study_report() {
    local module="$1"
    shift
    "$RP" -m "research.e100.series_$module" "$@" > "$U/series_$module.json"
}
run_study_report check --k3 --grain
run_study_report response --filters
run_study_report light --full-color --horizontal "$HORIZONTAL"
run_study_report camera --pairs --slopes
run_study_report clear
run_study_report white --pairs --full-color
run_study_report motion
run_study_report external --folder "$U/reserved"
run_study_report process "$U/reserved/z119-15.pdf"
run_study_report maps --folder "$U/maps"
run_study_report texture "$SCANS"/folio{1..6}.tif
run_study_report highlight --targets --motion --folder "$U/reserved"
run_study_report gamut
run_study_report archive --fetch --folder "$U/earlier"
run_study_report violet --folder "$U/earlier"
"$RP" -m research.e100.series_patches --early "$U/earlier"
```

### Optional full photographic study

First follow [the R10 comparison](Independent-E100-R10.md) to make its metered controls. Set X2 and Q2 to separate supplementary RAWs from each camera. POINTS is a private JSON object with `sky`, `detail` and `shadow` keys. Each contains `x2d` and `q1` arrays of normalized horizontal and vertical positions. Use a fresh output folder. Repeating the same group in place will be refused.

For the baseline controls, set APP to a clean checkout of the original Camera Exposure version (the first run used `6a69a0d`). Use its app Python and installed stock pack. Set FC_LAB if needed. Run the replay as a file so that it imports the chosen checkout's Film Computer. Keep the experimental root as the working directory. The optional second check against `760ad84` uses a new folder and the `check` command. Use the same RAWs.

```bash
release_proofs() (
    local app="$1" folder="$2"
    source "$app/env.sh"
    export PYTHONPATH="$FC_HOME" FC_DETECTOR=cascade
    local sha
    sha="$(git -C "$app" rev-parse HEAD)"
    "$PY" research/e100/series_replay.py live "$X" --camera x2d --commit "$sha" --folder "$folder"
    "$PY" research/e100/series_replay.py live "$Q" --camera q1 --commit "$sha" --folder "$folder"
)
release_proofs "$APP" "$V"
release_proofs "$APP_CHECK" "$U/recheck"
"$RP" -m research.e100.series_replay check "$U/recheck" \
    --commit "$(git -C "$APP_CHECK" rev-parse HEAD)" > "$U/series_live.json"

for raw in "$X" "$Q"; do
    for group in assets plain camera; do
        "$RP" -m research.e100.series_replay "$group" "$raw"
        "$RP" -m research.e100.series_replay "$group" "$raw" --r5-only
    done
    anchor=0
    if [ "$raw" = "$X" ]; then anchor=2; fi
    "$RP" -m research.e100.series r17 "$raw" --folder "$V/assets" --shared
    "$RP" -m research.e100.series r17 "$raw" --folder "$V/plain" --shared --smooth
    "$RP" -m research.e100.series r17 "$raw" --folder "$V/camera" --shared --anchor "$anchor"
    for stock in r16 r17; do
        "$RP" -m research.e100.series "$stock" "$raw" --folder "$V/bracket" --ev 2
    done
done
for raw in "$X2" "$Q2"; do
    "$RP" -m research.e100.series_replay extra "$raw"
    "$RP" -m research.e100.series_replay extra "$raw" --r5-only
    "$RP" -m research.e100.series r17 "$raw" --folder "$V/extra" --shared --compact
done
run_study_report headroom "$X" "$Q"
for report in changes bracket routes; do
    opts=()
    if [ "$report" != changes ]; then opts=("--$report"); fi
    "$RP" -m research.e100.series_photos --points "$POINTS" "${opts[@]}" > "$U/series_$report.json"
done
```

Run the explicit v3 controls in this worktree's **app** environment. Use the pinned research packages on the search path after the app dependencies. The R10 gallery can reuse previously verified supplementary files. Skip writing a supplementary group if it already exists.

```bash
(
    source env.sh
    export FC_DETECTOR=cascade
    stock_report() {
        "$PY" -c 'import site, runpy, sys
site.addsitedir(".work/e100-env/lib/python3.13/site-packages")
runpy.run_module("research.e100.series_"+sys.argv.pop(1),run_name="__main__")' "$@"
    }
    stock_report control --folder "$U/reserved" > "$U/series_control.json"
    stock_report control --optics > "$U/series_optics.json"
    stock_report agreement > "$U/series_agreement.json"
    stock_report archive --folder "$U/earlier" --release --grays-only > "$U/series_arcgray.json"
    stock_report replay adapter "$X" > "$U/series_adapter_x2d.json"
    stock_report replay adapter "$Q" > "$U/series_adapter_q1.json"
    stock_report replay extra-fc "$X2"
    stock_report replay extra-fc "$Q2"
)
```

To include Camera Exposure v2, use an APP_V2 checkout of `8fb82fb`. Keep the v1 files in place for the historical comparison.

```bash
release_proofs "$APP_V2" "$V/profile-v2"
(
    source "$APP_V2/env.sh"
    export PYTHONPATH="$FC_HOME"
    "$PY" research/e100/series_replay.py curve-input "$X" --folder "$V/profile-v2" \
        --commit "$(git -C "$APP_V2" rev-parse HEAD)"
)
for method in r17-rgb r17 r10b; do
    "$RP" -m research.e100.series_profile "$method" --raw "$X"
done
run_study_report profile audit --points "$POINTS"
```

Finally build the offline viewer. The private panels, static plates and scan references are optional. Missing panels are hidden. The viewer inspects the data, checks the renderer and proof hashes and verifies each source, input gain and native size within a row.

```bash
"$RP" -m research.e100.series_gallery --include-r5 --shared --points "$POINTS" --audits "$U"
node tests/e100_series_gallery_check.cjs "$V"
```

Each revision, including R15, has a separate [registry record](../filmcomputer/stock_versions.json) and a [private visual log](../README.md#private-visual-log) entry. Both viewing modes use the pinned shared input, with comparisons against the baseline, the last accepted version and prior experiments. Use `research.e100_log --revision` with a note for a new run. Verify with `"$RP" -m research.visual_log verify`. No original, proof, private manifest, chart file, scan or build belongs in a commit.
