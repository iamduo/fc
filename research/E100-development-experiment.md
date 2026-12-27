# E100 experiment · Can we predict a slide from measured light?

27 December 2026 · Long-term proposal · [Physical validation is deferred](../Film-Computer-Strategy.md#nice-to-have)

**The question.** Given the light that reached fresh Ektachrome E100, can we predict what light will pass through the developed slide? Start with bright reds and grays. The [R17 study](Independent-E100-R17.md) gives us a specific prediction to test there.

**Where we left it.** Film Computer v3 Lightbox remains the default. R16 is the reference over Kodak’s published exposure range. R17 tests what happens one stop beyond it. The proposed physical study has yet to run.

## What we know about the chemistry

Consider a bright red car. In [Kodak’s E-6 process](https://125px.com/docs/techpubs/kodak/z119-1.pdf#page=2), the first developer converts exposed silver halide to silver. After reversal, the color developer reacts with the remaining silver halide and the film’s dye-forming compounds. More red exposure generally leaves less cyan dye. Cyan absorbs red light, so the finished slide lets more red through. **How much cyan remains if we double the exposure or add green light?**

| Evidence | What it gives us | What we still have to infer |
| --- | --- | --- |
| [Kodak E-4000, pages 3–4](https://business.kodakmoments.com/sites/default/files/files/products/e4000_ektachrome_100.pdf#page=3) | Daylight exposure curves, wavelength thresholds after development and how the dyes absorb light | How much of each dye forms under a mixture of wavelengths |
| [Kodak’s E100 FAQ, page 2](https://www.kodakprofessional.com/sites/default/files/wysiwyg/E100%20FAQs%20PDF%202024.pdf#page=2) and [earlier reversal studies](Independent-E100-R8.md#what-the-model-actually-does) | Kodak says the dye sets carry over from older Ektachrome films. Earlier work suggests mechanisms for interactions between layers. | Current coating composition, grain populations, reaction rates and how far chemicals travel between layers |
| [ColorReference K3](https://www.colorreference.de/targets/index.html) | Measured results from developed Ektachrome-family targets | The original light and exposure for each patch, and whether the coating matches current E100 |

These sources leave several possible chemical models. Two models can agree on a gray ramp, where all layers receive more light together, and disagree when only the red light increases.

## What the experiments taught us

- [R6](Independent-E100-R6.md) and [R7](Independent-E100-R7.md) separated the absorption spectrum of a dye from the quantity that forms.
- [R8](Independent-E100-R8.md) and [R9](Independent-E100-R9.md#why-green-to-blue-went-the-other-way) investigated how one layer can slow development in another. Increasing green exposure still changed blue density in the opposite direction to [one historical measurement](Independent-E100-R17.md#where-the-layer-model-fails). The test light and the way density is read can also change that direction.
- [R16 and R17](Independent-E100-R17.md#why-r17-extends-the-bright-end) agree on the published gray steps. Kodak’s last plotted exposure is about 1.03 lux-seconds. R17 estimates the remaining dye out to twice that exposure. That extension remains unmeasured.

### Follow-up checks on the frozen R17 model

These checks used the [R17 research revision](https://github.com/iamduo/fc/commit/4a46a4a4f1c2ee8f542d5f79aee475c50885d0f2). They left the renderer, photographs and original scores unchanged.

**Copying the graph.** On the [1 nm grid](Independent-E100-R17.md#what-convergence-means), the normalized sensitivity curves under D55 daylight overlapped by 99.13% for R17 against Kodak, 99.03% for v3 against Kodak and 98.69% between the two models. These are averages across red, green and blue. Normalization removes absolute speed.

Substituting Kodak’s digitized curves directly for R17’s inputs gave 100% overlap. It also raised the root mean square exposure error after development from **0.114 to 0.300 stop** across [77 threshold readings](e100/series_response.py) using the same [D50 neutral reference](e100/series_agreement.py). Kodak’s graph already includes development. This checks consistency with calibration data. None of these percentages measures photographic fidelity.

**Searching for a patch match.** The [original search](Independent-E100-R17.md#which-colors-can-the-model-make) found 8,904 of 9,768 colored patches. We searched the 864 misses again, minimizing the largest of the three absolute density errors. The same limit of 0.005 density units per channel admitted 32 more, for **8,936 matches (91.48%)**. Only the search improved. Each patch still had three freely inferred layer exposures.

| Of the 832 remaining misses | What the follow-up found | What to investigate |
| --- | --- | --- |
| 717 bright patches | Choosing dye amounts independently within R17’s limits could match the readings. The exposure search reached the red-sensitive layer’s bright limit in 702 cases. | Measure residual cyan in highlights. Check whether development or the exposure limit explains the discrepancy. |
| 115 darker patches | No combination of dye amounts within R17’s limits matched the readings. All came from older targets. | Measure current E100 at low exposure before revising maximum dye densities. |

We checked the misses by subdividing R17’s exposure range and bounding the possible density readings in each region. We repeated this check over the allowed dye amounts. All 126 misses in the six newer files were in the bright group. That makes highlights the first test, although the cause on real film remains open.

## How to resume

Start when we have current E100 and controlled exposures, or equivalent samples with both exposure and transmission records. Use the [15-frame pilot](Physical-validation.md#a-practical-15-frame-pilot) for photographs and repeatability. The following optical tests require additional controlled exposures.

1. **Measure both ends.** Record the spectrum and intensity reaching the film plane, exposure time, film format, lot and E-6 processing run. After processing, measure the fraction of light transmitted at each wavelength. Repeat readings and exposures. Keep the original measurements, RAWs, scans and identifying details private.
2. **Test the bright end first.** Expose a neutral step wedge and red-rich patches at several levels below, at and above Kodak’s last daylight step, including R17’s extra stop. Include a low-exposure control. Use the measured spectrum for colored exposures. Equal lux readings can hide different amounts of red light.
3. **Separate interactions.** Measure blue alone, green alone and both together. Hold the blue beam steady while increasing green. Repeat with red as the varying beam. Model how much each beam directly exposes all three records and how much each dye contributes to the instrument reading before attributing any difference to chemistry.
4. **Inverse modeling.** Work backwards from the paired calibration measurements to estimate dye amounts and the rates the data can constrain. Keep Kodak’s dye spectra fixed for the first comparison. Fit a simple model with independent layers and a second model with interactions. Keep SpektraFilm out of both fits.
5. **Forward modeling.** Freeze both models. Give them measured light from unseen exposures and predict transmission before opening the results. Never infer a test exposure from its finished slide. Compare with R16 and R17 on the same inputs. Prefer the simpler predictor if the interaction model adds no measurable benefit.
6. **Test the camera path separately.** Photograph the same scenes with the Hasselblad X2D and Leica Q1. Fix white balance, exposure reference and viewing conditions. Compare direct spectral predictions with RAW-based predictions. If only the RAW predictions fail, investigate the camera conversion before changing the stock. Use v3 solely as a comparison.

## What would count as progress?

Reserve entire scenes, a lighting condition and an independent roll and processing run before fitting. Measure how much repeated readings, exposures and rolls differ. Set tolerances from that pilot before opening the reserved results.

Compare transmission spectra first. Report density errors per channel and median and 95th-percentile color error (ΔE00) under the same D50 viewing light. Break out bright reds, grays, shadows and mixed colors. Record grain and blind visual judgments separately.

The long-term goal is to predict a fresh slide **within the variation seen between repeated real slides** under the same conditions. Report uncertainty across rolls. If the measurements cannot distinguish competing explanations, keep both hypotheses and record which exposure would separate them. A successful prediction would establish accuracy under the tested conditions. It would leave Kodak’s exact manufacturing recipe an open question.
