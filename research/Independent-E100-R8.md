# Independent E100 R8

26 December 2026 · Research only

**R8 tests a mechanism for how one layer changes another during development.** It can predict a change in magenta when only the red-sensitive record receives more light. We have evidence for this mechanism in reversal films. Its magnitude in current E100 remains unknown. Keep the released renderer and recipes unchanged.

## What the model actually does

In [Kodak’s E-6 process](https://125px.com/docs/unsorted/kodak/z119-1.pdf#page=2), first development converts exposed silver halide into silver. The reversal bath prepares the remaining halide for color development. As the color developer reduces that halide, oxidized developer reacts with couplers to form dye. Bleaching and fixing remove the silver image.

[Shuto, Kuwashima, Bando and Takada](https://www.imaging.org/common/uploaded%20files/pdfs/Papers/1997/IST-0-4/62.pdf#page=2) describe iodide released during first development moving to neighboring emulsions and inhibiting development there. The receiving layer retains more halide and can form more dye after reversal. Earlier [Ektachrome interimage measurements](https://opg.optica.org/josa/abstract.cfm?uri=josa-42-9-663) document interactions between color records. Neither source supplies a complete current E100 calibration.

R8 keeps [R7’s](Independent-E100-R7.md) daylight gray response, the individual Kodak dye spectra from [R6](Independent-E100-R6.md), [R5 grain](Independent-E100-R5.md), the camera models, 36 mm frame, seed 137 and D50 viewing conditions. The only new image-dependent step is development in depth. It does not borrow a Spektrafilm profile, coupling parameter or renderer.

| Input | Source or assumption |
| --- | --- |
| Layer sensitivities, neutral density steps, individual absorption spectra and MTF | [Kodak E100 E-4000, pp. 3–4](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) with R7’s explicit reference-gray assumption |
| Fast and slow silver load, grain sizes, iodide fractions and gelatin | [Kodak US5399466A, Example 2, experimental film 201](https://patents.google.com/patent/US5399466A/en), a historical proxy |
| Inhibition strength | One red-to-green change at starting magenta density 1 from that patent |
| Diffusion length, boundary conditions, rates and relative dye yields | Assumptions described below. No separate E100 measurements available to us |
| ColorReference | Checks on finished targets only. No parameter in R8’s chemistry comes from them. The frozen grain normalization retains R5’s three training archives |

### Six emulsion coats

The code in [reversal.py](e100/reversal.py) pairs a slow coat with a fast coat in each red, green and blue record. The six silver loads sum to 4.09 g/m² as Ag in the historical test coating. The projected grain area sets the relative fast and slow drive. Two sizes in a slow coat get equal weights because the mixture ratio is unavailable. Gelatin mass per area approximates distance, sharing each gap between adjacent cells.

For each coat, let `s` be the fraction of silver halide remaining, `i` its mobile iodide inventory in silver-equivalent units, and `w` its effective gelatin width. Over one normalized six-minute first developer the model uses

```text
ds/dt = −rate × s / (1 + k × i / w)
iodide released = silver load × iodide mole fraction × (−ds)
```

Each of 48 time intervals has two half-steps of linear diffusion around the reaction. The solver uses an exponential update with inhibition sampled at the estimated midpoint. The support reflects ions and the outer surface can lose them to the bath. The assumed free RMS travel in six minutes equals the thickness of the six modeled coats including gaps. Diffusion is through the film depth only.

For each equal-exposure daylight step we infer three effective rates that reproduce the three R7 dye amounts after the coupled simulation. This avoids applying a second change to the gray scale, which already includes development. A colored exposure selects each record’s drive separately and runs the coupled reactions together. The uncoupled comparison uses R7.

The model assumes complete reversal, complete color development of the remaining halide, a constant effective dye yield per unit of silver within each record and complete silver removal. It maps each record’s remaining silver fraction into R7’s clear-to-dark range. It does not solve individual coupler reactions, spectral changes with concentration, developer exhaustion, lateral diffusion, extra inhibitor species, fogged populations or grain formation from individual crystals. These are effective rates and optical amounts. No parameter should be interpreted as a recovered E100 manufacturing formula.

### A color experiment

Start all three records at 0.10 lx·s, then double only the red-sensitive exposure. An idealized intervention on a record differs from shining red light on the film, since spectral sensitivities overlap.

| Developed amounts at the increased red exposure | Cyan | Magenta | Yellow |
| --- | ---: | ---: | ---: |
| R7 | 0.621 | 0.984 | 0.985 |
| R8 | 0.597 | 1.023 | 1.010 |

The R8 viewer runs the bath solver for each step of this demonstration. The photographs use an 80³ table with tetrahedral interpolation of changes from R7, including the neutral diagonal. Its grid contains the original 72 log-exposure knots and eight extra points near the clear end. Amounts stay within R7’s limits.

## What we verified

### Kodak interaction measurements

[US5399466A, Table 3](https://patents.google.com/patent/US5399466A/en) gives a green flash and varies the red exposure from zero to full. We approximate receiver density using magenta alone under the green Status A filter. The patent does not fully specify the separation in this example. The other record stays unexposed. For each test the starting density determines the receiver’s fixed drive. Only the first change below fits the inhibition constant.

| Test film 201 | Reported change | Simulated change | Use |
| --- | ---: | ---: | --- |
| Starting density 1 | 0.310 D | 0.310 D | Fit |
| Starting density 2 | 0.350 D | 0.297 D | Separate check, 0.053 D low |

The fitted strength is 303.06 in this model’s inventory and width convention. Keeping it fixed and changing the assumed RMS travel to half or 1.5 times the stack thickness changes the second prediction to 0.251 or 0.231 D. The first example constrains the combination of transport and inhibition.

A filter also sees absorption by the other dyes. If we instead read the whole slide through the green filter at those same drives, its change is −0.083 or −0.069 D. Comparing a receiver-only prediction with a composite density can even reverse the sign.

A separate Kodak formulation in [US6737229B2, Example 2, Table 2, control 2-1](https://patents.google.com/patent/US6737229B2/en) gives four starting densities from 0.5 to 2. Without retuning, receiver-only RMS discrepancies are 0.096 D for red → green, 0.083 D for green → red, 0.025 D for red → blue and **0.286 D for green → blue**. The last interaction changes sign relative to the reported data at three steps. For example, at density 2 the model predicts +0.161 D against −0.220 D. Different coatings and the uncertain separation protocol prevent a direct inference about E100. This simple positive inhibition mechanism cannot reproduce the full range of results under our receiver-only convention.

### E100 and ColorReference

| Test | R5 | R7 | R8 |
| --- | ---: | ---: | ---: |
| Kodak red density RMS | 0.0271 | 0.0226 | 0.0226 |
| Kodak green density RMS | 0.0059 | 0.0046 | 0.0046 |
| Kodak blue density RMS | 0.1274 | 0.0996 | 0.0996 |
| Six newer K3 sets, 138 grays, median ΔE00 | **1.48** | 1.80 | 1.80 |
| Ten older sets, 230 grays, median ΔE00 | **1.22** | 1.66 | 1.66 |

R7 and R8 match by construction on all 72 Kodak neutral steps. Their largest absolute blue density error is 0.1731 D. They also match at equal lightness on grays, including R7’s remaining blue highlight bias. The independent optical checks, which infer mixtures directly from target readings and bypass development, give unchanged median color errors of 0.427 and 0.463 ΔE00. These controls cannot select between the two development laws.

[ColorReference K3](https://www.colorreference.de/targets/index.html) provides finished Ektachrome-family densities, colors and spectra. The [R7 audit](Independent-E100-R7.md) lists the cohorts, duplicate handling and limitations. The same datasets were used in earlier work. The original exposures and exact coating are unknown.

**Can both models explain the same measured densities?** Invert the readings using the common dye basis. For each interior mixture, independently estimate exposures for R7 and R8. Check a maximum density discrepancy below 0.00001 D and require both exposure ratios to lie inside the convex hull of the film’s normalized monochromatic sensitivities. This allows any nonnegative incident spectrum on the sampled grid. It does not establish the actual spectrum or process.

| Sets | All patches | Inside dye range | Two feasible solutions found | Differ by over 0.1 stop in at least one record |
| --- | ---: | ---: | ---: | ---: |
| Newer | 1,728 | 1,272 | 1,271 | 695 |
| Older | 2,880 | 2,038 | 2,033 | 1,089 |

Both models reproduced 3,304 measured triples given individually estimated exposures. In 1,784 cases the estimates differed by more than 0.1 stop in at least one layer. This illustrates the ambiguity of the missing exposure data. The numerical tolerance describes a round trip, not the precision of measurements rounded to 0.01 D. We found no joint solution in six interior cases with this procedure. We cannot conclude that no solution exists.

### Numerical and camera checks

Across 2,048 reproducible random triples, the median and maximum error of table evaluation against the direct 48-step solver were 0.0016 and 0.0187 ΔE00. Refining from 48 to 192 integration steps at fixed rates changed a dye amount by at most 0.00341. First and color silver summed to initial silver within 2.3 × 10⁻¹⁶ g/m² in this calculation. The mobile inventory never exceeded released iodide. These check arithmetic and model behavior.

Under known D55, comparing a reconstructed spectrum to the full input through the same model shows a small increase in camera reconstruction error. Source sets follow [R5](Independent-E100-R5.md#camera-uncertainty).

| Median ΔE00 | X2D R5 / R7 / R8 | Q1 R5 / R7 / R8 |
| --- | --- | --- |
| 1,620 skies | 1.58 / 1.60 / 1.71 | 1.93 / 1.96 / 2.13 |
| 632 surfaces | 1.28 / 1.29 / 1.33 | 1.26 / 1.30 / 1.36 |
| 11,234 skin samples | 1.61 / 1.62 / 1.70 | 1.59 / 1.60 / 1.68 |

The missing decisive evidence is a series of known, unequal exposures of current E100 with measured developed spectra. [Physical validation](Physical-validation.md) remains deferred. Camera reproductions and visual comparisons are separate from this test.

## Reproduce privately

Use the [R7 environment, controls and reference downloads](Independent-E100-R7.md#reproduce-privately). Retain all earlier proofs. Supply the local RAW paths in `X` and `Q`. The optional `--colors` flag needs the R5 field datasets.

```bash
set -e
umask 077
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
PY="$PWD/.work/e100-env/bin/python"
out=output/E100-R8
"$PY" -m research.e100.r8_check --k3 --history --grain > .work/r8-data.json
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r8 camera "$raw" --archive
done
for cam in x2d q1; do
    proof="$out/$cam-camera.json"
    "$PY" -m research.e100.r8 project "$proof" --smooth --folder "$out/smooth"
    "$PY" -m research.e100.r8 project "$proof" --view lab_scan --folder "$out/scan"
    "$PY" -m research.e100.r8 bracket "$proof" --ev 0 --folder "$out/replay"
    "$PY" -m research.e100.portable "$proof"
done
"$PY" -m research.e100.r8_gallery --points .work/r5-points.json --audit .work/r8-data.json
node tests/e100_r8_gallery_check.cjs "$out/index.html"
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
```

For the separate Slide 1 reader use `"$PY" -m research.e100.verify_exchange ../../spec/v1 "$out/$cam-camera"` per camera. For each new calibration use the app environment and shared private root, run `"$PY" -m research.e100_log --chemistry --note "…"` and verify with `"$PY" -m research.visual_log verify`. Preserve rejected trials and follow the [rollback procedure](../README.md#stock-history-and-rollback) before changing defaults.
