# Independent E100 R6

Research revision, 25 December 2026 UTC. **Keep R5 as the better candidate for gray balance.** R6 investigates why the unadjusted model looks blue. The released look, CPU and GPU paths, and all saved recipes remain unchanged.

## What the two graphs tell us

A gray card goes through a camera and the whole development process. A dye chart starts at the other end, with the dyes already formed. We previously assumed that one particular exposure of the gray card must produce the exact mixture shown on the dye chart. Kodak never specifies that exposure.

- [E-4000 page 3](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3) plots three instrument readings against a shared daylight exposure. A lower reading means the slide lets more light through that filter.
- [E-4000 page 4](https://kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=4) shows the amounts of three dyes normalized to make a visual neutral at density one under a 5000 K viewing light. [Kodak's reference guide, printed page 58](https://www.kodak.com/content/products-brochures/Film/kodak-essential-reference-guide-for-filmmakers.pdf#page=60) explains this convention for reversal films. The viewing light describes how we inspect the transparency after processing.

The model can reconstruct these two experiments separately, to the precision below. They cannot be the very same patch under our instrument model.

| Instrument density | Red | Green | Blue |
| --- | ---: | ---: | ---: |
| Published exposure curves at 0.10 lx·s | 0.9844 | 1.0128 | **0.9511** |
| Computed from the plotted neutral mixture | 0.9536 | 1.0190 | **1.0821** |
| log₁₀ exposure each individual filter would need | −0.9766 | −1.0043 | −1.0916 |

The blue filter admits about **35% more light** at our nominal middle exposure than through the neutral mixture. This is the ratio of two filtered transmissions, calculated as 10 raised to the difference in density. It is not a percentage change in the displayed blue channel.

[The audit](e100/r6_check.py) converts the combined density trace to transmission, integrates it through the three normalized Status A spectral products, then takes the negative base-ten logarithm. The exposure comparison reads the original page 3 lines directly. No RAW, dye reconstruction, color adaptation, camera, display, grain or user photograph enters this part of the test.

We minimize the largest of the three absolute discrepancies over the entire printed range. Between adjacent knots that quantity is the maximum of six straight lines. Testing every endpoint and every intersection within each interval gives a global minimum of **0.079534 D** at log₁₀ H = −1.037052. The three residuals are +0.079534, +0.047816 and −0.079534 D. Even a freely chosen common exposure leaves a gap. This bound applies to the digitized curves and our instrument approximation.

## A clue in an older Kodak sheet

The exposure figure F009_0524AC in the 2018 sheet also appears for **E100GX** in [E-4024, September 2005, page 5](https://125px.com/docs/film/kodak/e4024-Ektachrome_E100G.pdf#page=5). Both earlier films, E100G and E100GX, share one normalized dye diagram F009_0527AC despite their different characteristic curves and stated color balances. The [Kodak Professional E100 FAQ](https://kodakprofessional.com/sites/default/files/wysiwyg/E100%20FAQs%20PDF%202024.pdf#page=2) also discusses continuity of dye sets across generations.

For a numerical check, we joined the historical vector paths, converted graph coordinates using their own printed frames and compared at the union of both sets of exposure knots. Peak deviations are 0.000070, 0.000090 and 0.000095 D. There is no fitted color or exposure offset. The close agreement shows that the figure predates today's film. It cannot establish why Kodak reused it, how close a modern coating is to it, or the measured appearance of today's E100 gray card. No historical measurements were substituted in the renderer.

## What changed

| Revision | Dye absorption | Daylight exposure mapping | Grain |
| --- | --- | --- | --- |
| [R4](Independent-E100-R2.md) | K3 Ektachrome-family spectra | Page 3 as drawn | Earlier per-dye noise |
| [R5](Independent-E100-R5.md) | Same K3 basis | Three fixed shifts fitted to the page 4 neutral color | Two physical scales |
| [R6](e100/r6.py) | Three individual E100 dye curves as drawn | Page 3 as drawn | Same R5 fields and physical strength |

R6 inverts all 72 published exposure positions for nonnegative dye quantities, retaining small local reversals. There is no separate measured base spectrum, so all absorption is represented by the effective dyes. The renderer interpolates quantities in log exposure and holds each endpoint beyond the plotted range. It uses the unmodified individual page 4 curves. The combined curve is excluded from the scene solve. The R5 reference is still used within the frozen grain model. Tests replace the combined curve with invalid values and disable R5's exposure adjustment during grain-free reconstruction to check that separation.

- **Page 3** round-trips within 2 × 10⁻¹⁵ D at the 72 input knots. Across 8,193 evenly spaced samples, maximum interpolation error is below 0.000060 D. This is a numerical check on a curve we used directly.
- **Page 4** gives a near-neutral sum of the three individual plotted dyes. Without correcting any trace, the sum differs from the plotted combined density by 0.01276 D RMS and at most 0.01530 D over 400–700 nm. Its D50 Lab is (37.09, −0.24, +0.09), versus (37.63, −0.24, +0.18) for the combined trace. This checks consistency within the same drawing. Outside that range the spectral calculation holds the endpoints.
- **Gray card** under D55 with 0.10 lx·s and D50 viewing gives b* −7.39 in R4, +0.18 in R5 and −7.70 in R6. Negative values indicate blue. The cast survives removal of the camera, the K3 optical fit and grain. R5 improved neutral appearance by changing the relative layer exposures. R6 deliberately leaves this discrepancy visible.

## Cross-checks and limits

Six [ColorReference K3 batches](https://www.colorreference.de/targets/index.html) outside the three used for the earlier K3 optical model give an empirical check. In each batch interpolate the published Lab values as a function of the three measured densities, using tetrahedra inside the measured range. At the page 3 middle readings, all six predict blue, with b* between −7.49 and −7.05. At the page 4 readings they predict +0.54 to +0.65. Reintegrating 1,728 measured spectra gives blue density RMS discrepancy 0.00358 D against published labels. This is small compared with the 0.1310 D gap. K3 labels describe a film family and do not establish any incident exposure or a specific coating.

| Gray scale check at matched lightness | R4 | R5 | R6 |
| --- | ---: | ---: | ---: |
| Median ΔE00, lower is better | 7.64 | **1.48** | 7.85 |
| 95th percentile | 10.67 | **5.18** | 10.79 |

138 of 144 gray patches fall in the common L* range 0.34–86.90. These reference targets have designed gray scales and are already known from the R5 study. They test gray balance at matched brightness, with no proof that an entire photographed scene matches E100.

Changing the assumed chart light also changes how we map daylight to exposure. For an identical D55 neutral scene, assuming D50, D55, D65 and D75 as the **chart** illuminant gives b* −11.94, −7.70, −1.38 and +3.19. We keep the existing D55 convention. Selecting D65 merely because it gives a grayer result would introduce an unsupported adjustment. [ISO 7589](https://standards.iteh.ai/catalog/standards/iso/a476b180-e9b6-42e1-9374-85c5e4db06e5/iso-7589-2002) describes photographic daylight through a standard lens. The exact lab spectrum, process and relationship to current production are unknown. The evidence locates the cast in our use of the published exposure readings. It does not identify a defect in any particular film, camera or lab.

### Grain

The R5 field generator, cell sizes, covariance, strength envelope, random seed and measuring aperture are unchanged. An initial trial copied the old amplitude directly into the new dye units. This increased the measured RMS to 8.39. That rejected trial and its proofs are retained privately. The final renderer uses the same physical rule as R5, computing one scalar from the visual instrument's sensitivity to these dyes at density one. This converts fluctuations on all three layers equally. It operates only on grain and the associated mean-transmission compensation. It never changes exposure or fits to the photographs.

Averaging five 1024 × 1024 simulations at each pitch, the final visual RMS is 8.0200 at 11,664 pixels and 8.0246 at 6,016 pixels across 36 mm. Both round to 8.02 at two decimals. The E100 sheet specifies 8 through a 48 µm aperture. The emulsion geometry, coupling and density trend remain estimates, as documented for R5. Identical stochastic fields need not produce identical RGB differences through different dyes.

### Camera reconstruction

The following median ΔE00 values compare each camera estimate to the same revision's full-spectrum simulation. The reference changes along with the model. These are input sensitivity tests with known D55 white. They do not rank whole-scene accuracy.

| Input set | X2D R4 / R5 / R6 | Q1 R4 / R5 / R6 |
| --- | --- | --- |
| 1,620 skies | 1.39 / 1.58 / 1.37 | 1.74 / 1.93 / 1.72 |
| 632 natural surfaces | 1.47 / 1.28 / 1.48 | 1.43 / 1.26 / 1.45 |
| 11,234 skin samples | 1.96 / 1.61 / 1.98 | 1.91 / 1.59 / 1.94 |

Sources and preparation follow the [R5 audit](Independent-E100-R5.md#camera-uncertainty). [Physical validation](Physical-validation.md) remains deferred. Matched exposures of current E100 with known illumination and measured slide spectra would distinguish the remaining hypotheses.

## Reproduce privately

Use Bash, the independent Python environment and the earlier proofs in the [R5 instructions](Independent-E100-R5.md#reproduce-locally). Set `X` and `Q` to the local RAW paths. Start with a fresh output folder and keep all personal data and proofs private. The R5 preparation switch supplies the same eight checked public inputs for R6. The legacy PDF and held-out data are optional and only enter the analysis.

```bash
set -e
umask 077
unset FC_HOME FC_DATA FC_LAB FC_PYTHON PYTHONPATH
PY="$PWD/.work/e100-env/bin/python"
"$PY" -m research.e100.prepare --r5 --fetch
out=output/E100-R6
for raw in "$X" "$Q"; do
    "$PY" -m research.e100.r6 camera "$raw" --archive
done
for cam in x2d q1; do
    proof="$out/$cam-camera.json"
    "$PY" -m research.e100.r6 project "$proof" --smooth --folder "$out/smooth"
    "$PY" -m research.e100.r6 project "$proof" --view lab_scan --folder "$out/scan"
    "$PY" -m research.e100.r6 bracket "$proof" --ev 0 --folder "$out/replay"
    "$PY" -m research.e100.portable "$proof"
done
"$PY" -m research.e100.r6_gallery --points .work/r5-points.json
node tests/e100_r6_gallery_check.cjs "$out/index.html"
"$PY" -m research.e100.r6_check --grain
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
```

For the extended audit, prepare the R5 audit and field datasets and place the linked 2005 sheet at `.work/cameras/E4024.pdf`. Run `"$PY" -m research.e100.r6_check --legacy .work/cameras/E4024.pdf --k3 --colors --grain`. The checksum is verified before reading that document. Where a separate Slide 1 reader checkout is available, run `"$PY" -m research.e100.verify_exchange ../../spec/v1 "$out/$cam-camera"` for each camera.

The offline viewer compares the same native RAW exposure, D50 Lightbox, 36 mm long edge and seed 137. Its exposure slider is a separate gray-card demonstration. The RAW images remain fixed. The linked crops and wipe use the same source coordinates. Use the 16-bit TIFFs for measurements.

For each new calibration use the app environment, set `FC_VISUAL_LOG` to the shared private root and run `"$PY" -m research.e100_log --separate --note "…"` and `"$PY" -m research.visual_log verify`. Keep rejected runs. Follow the [rollback procedure](../README.md#stock-history-and-rollback) before any default change.
