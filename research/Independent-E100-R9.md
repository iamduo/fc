# Independent E100 R9

26 December 2026 · Research only

**Retain R8 as the stronger interaction candidate.** R9 got closer on one red-to-green prediction. It got worse on the four green-to-blue points and the full set of 16 measurements from another coating. The order holds across all eight simulated test lights. Neither of those historical Kodak test films is identified as current E100. R5 remains closer to the measured grays on the two target sets. No defaults or earlier recipes changed.

## Why green-to-blue went the other way

In a step-flash test the experimenter varies green light while keeping a blue flash constant. The blue-sensitive layer makes yellow dye, which absorbs blue light. The reported change is the final density at high green exposure minus the density at low green exposure. Positive means the receiver blocks more light. See [Kodak’s definition and example, Fig. 1](https://patents.google.com/patent/US5932401A/en) and [the two experimental controls in Tables 2 and 3](https://patents.google.com/patent/US6737229B2/en).

Three effects can have opposite directions.

1. **Development.** More exposure develops more silver in the green-sensitive layer and releases iodide. This slows first development nearby. More material remains to make yellow dye during color development. In our simulations this effect raises blue density.
2. **Light.** A green test beam can expose some blue-sensitive grains directly. That reduces the yellow dye left after reversal. Holding the blue lamp steady does not hold the blue-sensitive layer’s total exposure steady.
3. **Readout.** Magenta dye also absorbs some blue light. Increasing green exposure leaves less magenta. A blue filter looking through the entire slide can therefore report a decrease even when yellow dye increases.

[R8](Independent-E100-R8.md) changed an internal layer drive and measured the receiver dye alone. This isolates the first effect. The historical procedures describe incident light. We cannot determine their exact spectra, exposure limits or dye separation for this test. A sign change from a different measurement is a diagnostic, never a reason to flip a coefficient.

| Starting blue density | Kodak 2-1 | Kodak 3-1 | R8 isolated | R9 isolated | R9 with 2-1 geometry | R9 with Wratten 58¹ |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.5 | 0.00 | +0.16 | +0.115 | +0.119 | +0.144 | +0.081 |
| 1.0 | −0.08 | +0.18 | +0.171 | +0.205 | +0.215 | +0.059 |
| 1.5 | −0.14 | +0.13 | +0.187 | +0.248 | +0.250 | −0.075 |
| 2.0 | −0.22 | +0.05 | +0.161 | +0.239 | +0.237 | −0.261 |

All changes are in optical density units (D). ¹ The last column is a light-source experiment on the six-coat R9 model with opaque unplotted filter tails. The eight-coat column changes the stack alone. Neither is applied to photographs.

## What changed in the renderer

[Kodak’s discussion of physical development](https://patents.google.com/patent/US4082553A/en) describes silver deposited on existing development sites and inhibition by iodide. [R9's solver](e100/physical.py) splits the prompt formation of metallic silver from subsequent growth. R8 allowed inhibition throughout. R9 assumes that the prompt reaction seeds all later growth. With remaining silver halide fraction `s`, normalized drive `h`, local mobile iodide inventory `i` and effective gelatin width `w`, the assumptions are

```text
s at the start of growth = exp(−h × relative speed)
ds/dt = −g × s × (1 − s) / (1 + k × i / w)
```

When there are no metallic seeds, the growth term vanishes. The growth rate law, prompt timing, diffusion length, local silver supply, complete reversal and dye yield are approximations. Dissolved silver transport, sensitizer competition, multiple inhibitor species, chemical scavenging and film-specific process conditions remain unresolved. The renderer uses no SpektraFilm components.

R9 keeps R8’s Film 201 coating, six-minute time scale, 48 transport steps, inhibition coefficient (303.058) and optical units. It solves for a growth rate of 2.319 using the **same** red-to-green reference that previously set inhibition. This single constraint cannot identify the two coefficients independently. We invert [R7’s neutral response](Independent-E100-R7.md) for effective prompt drives. [R6’s Kodak spectra](Independent-E100-R6.md), [R5’s grain](Independent-E100-R5.md), camera exposures and lightbox remain fixed. No green-to-blue point, K3 color patch, photograph or choice of simulated test light sets the new rate.

| [Kodak Film 201, Table 3](https://patents.google.com/patent/US5399466A/en) | Observed | R8 | R9 |
| --- | ---: | ---: | ---: |
| Red → green at 1 D, calibration | +0.310 | +0.310 | +0.310 |
| Red → green at 2 D, previously seen, excluded from fit | +0.350 | +0.297 | +0.386 |

The absolute error at 2 D falls from 0.0526 to 0.0358 D, a 32% reduction on **one** measurement. R9 overshoots. On control 2-1, the isolated green-to-blue RMS error rises from 0.286 to 0.338 D. Across red-to-green, green-to-red, red-to-blue and green-to-blue, the 16-point RMS rises from 0.157 to 0.191 D. For control 3-1 it rises from 0.080 to 0.106 D.

## Checking the actual test coating

[The separate coating test](e100/coating_probe.py) replaces the six imaging coats of Film 201 with the eight imaging coats and eleven sensitized grain populations described for element 2-1, equivalent to 1-1. It uses published silver loads, grain diameters, iodide fractions and gelatin coverages. Grains in one coat see the same iodide. The simulation approximates speed by area and retains R9’s dye yield scale and transport convention. It omits the non-imaging overcoat silver, separate inhibitor chemistry and support-side antihalation volume. We use 0.98 gelatin units at the surface and repeat with 1.40 extra because the first overcoat gelatin is unspecified.

An independent adaptive integrator on six coats agrees with R9 within 0.0016 D on all 16 isolated changes. Moving to the eight coats gives 0.186 D pooled RMS and 0.342 D green-to-blue RMS. Both surface assumptions leave all four green-to-blue changes positive.

Kodak also changed only the laydown or placement of non-imaging fine grains. At density 1, adding 0.32 g/m² as Ag in mid-magenta shifted the measured response from −0.08 to +0.15 D. A simple model where the fines release iodide with their host layer gives +0.215 to +0.270 D, only 0.055 D of the observed 0.23 D shift. Placing the same mass in mid-cyan instead gave Kodak −0.19 D. The simulation gives essentially zero shift because the cyan record receives no drive in this test. That failure distinguishes a missing mechanism or exposure from a wrong layer count. It does not identify which mechanism dominates.

## What the test lamps change

[The light tests](e100/step_flash.py) integrate incident spectra against [E100’s spectral sensitivities](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3). We lack the actual 2-1 sensitivity curves. The broad bands are 400–500, 500–600 and 600–700 nm, upper endpoints excluded. Each beam is normalized to its intended record. We approximate a 0–3 D step tablet with a 1000-fold range and a peak at the last calibration exposure (1.033 lx·s equivalent). The flash intensity is solved separately for each prescribed receiver density at the dim end. The flash then stays fixed. The factor-of-two trials only change peak and minimum donor light.

[Kodak’s 3000 K protocol in another experiment](https://patents.google.com/patent/US5399466A/en) motivates using Wratten 29 and 99. [A reversal test](https://patents.justia.com/patent/4729943) also uses 98. We read [modern Kodak Wratten 2 charts](https://www.kodak.com/en/motion/page/wratten-2-filters/) for red 29, blue 98, and green 99 or 58. In [the extraction code](e100/r9_filters.py) the two tail assumptions assign zero or 0.1% transmission beyond the plotted range. Neither endpoint is a measured leakage value.

| Beam model | R9 green → blue at 2 D | Same test excluding direct green-beam exposure of blue | R8 green → blue RMS | R9 green → blue RMS | R8 all 16 RMS | R9 all 16 RMS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| D55 broad | +0.057 | +0.326 | 0.203 | 0.260 | 0.394 | 0.418 |
| 3000 K broad | +0.145 | +0.339 | 0.248 | 0.315 | 0.451 | 0.473 |
| D55 broad × ½ | +0.136 | +0.279 | 0.226 | 0.290 | 0.291 | 0.316 |
| D55 broad × 2 | −0.136 | +0.352 | 0.138 | 0.171 | 0.501 | 0.511 |
| 3000 K 99, opaque | +0.244 | +0.246 | 0.291 | 0.343 | 0.184 | 0.215 |
| 3000 K 99, 0.1% | +0.110 | +0.276 | 0.226 | 0.275 | 0.243 | 0.273 |
| 3000 K 58, opaque | −0.261 | +0.249 | 0.084 | 0.089 | 0.130 | 0.149 |
| 3000 K 58, 0.1% | −0.283 | +0.259 | 0.086 | 0.091 | 0.165 | 0.184 |

The opaque-tail simulations give about 0.004% and 1.30% blue drive per unit green drive with 99 and 58 respectively. Removing this direct exposure reverses the 58 result. That establishes a cause **in the simulation**. Picking 58 because it comes close to −0.22 D would turn the test into a fit. R8 performs better under that same assumption.

For the same samples at an isolated 2 D yellow baseline, reading the full slide through Status A blue produces −0.261 D in R9. Its starting composite density differs, so that value is not a matched prediction. When the broad D55 experiment sets the initial **composite** density to 2 D, it gives −0.428 D. The 0.5 D composite baseline is unattainable in that setup and remains missing. The full-slide readout alone cannot verify the interaction.

## How much does ColorReference tell us?

[The K3 reference files](https://www.colorreference.de/targets/index.html) give measured properties of finished Ektachrome-family targets. They constrain transmission and color at the end of development. They do not give us the incident spectrum and exposure that made every patch or establish that a given coating is modern E100. The chemistry uses no K3 fit. The existing grain normalization retains R5’s training data.

* The [audit](e100/r9_check.py) rechecks 6 newer and 10 older distinct batches. At matched brightness, median D50 ΔE00 on the 138 and 230 usable grays is 1.48 and 1.22 for R5, 1.80 and 1.66 for both R8 and R9. Lower is better. On 72 Kodak neutral steps, R8 and R9 both give 0.0226, 0.0046 and 0.0996 D RMS in red, green and blue. They share a neutral response by construction, including the remaining blue error.
* Of 4,608 measured patches, 3,310 lie inside the common dye range. We independently inferred a set of three exposures per patch per model. Both R8 and R9 reproduce all 3,310 density triples to within 0.00001 D, allowing light spectra in the convex hull of normalized monochromatic responses. For 810 of them at least one inferred exposure differs by over 0.1 stop. The tolerance measures numerical inversion, far below the files’ 0.01 D rounding. No recovered exposure enters photographic rendering.

**Yes, this is inverse modeling.** We infer rates from measured outputs and then run the model forward. Many combinations of light and chemistry can explain the same finished patch. The most useful missing evidence is a set of paired input spectra, exposures, E-6 process conditions and developed spectral transmissions on identified current E100, especially a fixed blue flash with stepped green light. The [physical validation plan](Physical-validation.md) remains deferred.

## Engineering checks

* On 2,048 random off-grid exposures the 80³ interpolation differs from the direct solver by at most 0.0152 ΔE00. Quadrupling the time resolution changes a dye amount by at most 0.00294. Silver balances to within 3 × 10⁻¹⁶ in the model’s units.
* The private viewer compares R5, R8 and R9 at 0 EV, with identical latent exposure hashes, D50 projection, 36 mm gate, seed 137 and R5 grain. It includes linked native crops, a wipe and grain-free copies. Both files replayed pixel-for-pixel, including independent offline execution. The Slide 1 reader matched within one 16-bit code at the tested positions. The photographs have no matched film exposure and are a visual comparison only.
* The pinned photograph was logged and verified in both views with previous comparison runs retained. The viewer and archives stay private. [Mac and iPad](../README.md#mac-and-ipad-parity) retain the released look. The research revision is opt-in via the CLI.

## Reproduce privately

Use the [R7 environment and public inputs](Independent-E100-R7.md#reproduce-privately) with pdfplumber 0.11.9. Retain [R8’s proofs and controls](Independent-E100-R8.md) for the gallery. Only the filter preparation command needs network access after that setup. For a four-light audit without those PDF inputs, omit that command and the `--filters` flag. Supply the local RAW paths in `X` and `Q`. The optional `--colors` flag needs the R5 field datasets.

```bash
set -e
umask 077
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
PY="$PWD/.work/e100-env/bin/python"
out=output/E100-R9
"$PY" -m research.e100.r9_filters --fetch
"$PY" -m research.e100.r9_check --k3 --history --grain --filters > .work/r9-complete.json
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r9 camera "$raw" --archive
done
for cam in x2d q1; do
    proof="$out/$cam-camera.json"
    "$PY" -m research.e100.r9 project "$proof" --smooth --folder "$out/smooth"
    "$PY" -m research.e100.r9 project "$proof" --view lab_scan --folder "$out/scan"
    "$PY" -m research.e100.r9 bracket "$proof" --ev 0 --folder "$out/replay"
    "$PY" -m research.e100.portable "$proof"
done
"$PY" -m research.e100.r9_gallery --points .work/r5-points.json --audit .work/r9-complete.json
node tests/e100_r9_gallery_check.cjs "$out/index.html"
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
```

For the separate Slide 1 reader use `"$PY" -m research.e100.verify_exchange ../../spec/v1 "$out/$cam-camera"` per camera. For each new calibration use the app environment and shared private root, run `"$PY" -m research.e100_log --physical --note "…"` and verify with `"$PY" -m research.visual_log verify`. Preserve rejected trials and follow the [rollback procedure](../README.md#stock-history-and-rollback) before changing defaults.
