# Film Computer · Phase 0 review protocol

**Decision.** Does evaluating candidate prints through the selected material improve a photographer’s first result over a strong single correction? Test that first. A second decision concerns how efficiently to find those settings. A third concerns whether estimated spectral ambiguity helps us avoid mistakes.

**Status · 15 December 2026.** Architecture review closed. The [Phase 0A blind review](phase0a/Review/index.html) contains proofs from 12 development RAWs. File and calibration checks passed. The human selection and recheck are pending. [Organizer notes](phase0a/README.md) contain the method and scoring rules.

| Phase | Evidence required | Decision |
|---|---|---|
| 0A | Blind human selections and later comparisons with the default, using one negative and paper. Evaluate slides separately. | Can photographers repeatedly find a meaningfully better print? |
| 0B | A permanent FP32 research renderer for a wide-latitude negative and paper, a directly viewed reversal and an original digital material. Compare the named processes with physical measurements and the original material with approved targets. | Is the reference accurate enough to evaluate production approximations? |
| 0C | An exploratory study on 60 photographs with five separate comparisons. | Which components improve zero-edit acceptance and reduce severe failures? |

Film rendering and intelligent editing proceeded in parallel while the Phase 0A ballots remained open. The [Phase 0B renderer](research/Materials.md) now serves as the computational reference. [Phase 0C engineering results](results/Results.md) cover 60 development photos. Independent photographer ratings and matched physical negatives, prints and slides remain outstanding. The external renderer used in Phase 0A remains separate. See the [current build and evidence](README.md).

## 1. Establish the best achievable result

Freeze one negative with one specified paper and one reversal material with a defined light source and viewing transform. Reserve an original digital stock for a transfer test. A shared material interface should expose only controls meaningful to each material. [Darktable’s film simulation manual](https://docs.darktable.org/usermanual/development/en/module-reference/processing-modules/spektrafilm/) illustrates the distinction between printing a negative and viewing a slide directly.

Start with 12 challenging originals from independent shoots. Include both accidental underexposure and intentional darkness, faces under mixed light, vivid signs, delicate whites and a scene consisting largely of midtones. Before viewing any automatic results, ask the photographer to record what must survive the edit.

For each negative, produce a contact sheet of five film exposures spanning ±1 stop around the calibrated default. Initially match a reference middle gray using print exposure. Then allow a separate print brightness trim. Include an unchanged control. Evaluate the slide through its own exposure and viewing path. Randomize labels. Allow “no meaningful difference” and “none acceptable.”

Have the photographer select a candidate on one pass and compare it blindly with the default on a later pass. This is a diagnostic of what the controls can achieve. Keep these photos out of the later independent evaluation. If good candidates are absent, investigate the stock, finish or control range before optimizing the search.

## 2. Keep the recommendation small and inspectable

- **Variables.** Use film exposure, print exposure and two independent filtration controls for the negative. Account for any neutral density introduced by the filters. When the two exposure controls have nearly identical effects after compensation, prefer the stock’s nominal film exposure. A reversal has no automatic paper exposure. Define its permitted adjustments separately.
- **Objective.** Evaluate subject separation, tonal headroom, color evidence and the size of the intervention. Use ranges, including a minimum separation for textured whites. Preserve existing differences in skin lightness. Avoid a universal skin brightness target. Without reliable color evidence, hold filtration fixed.
- **Decision.** Always include the unchanged edit. First respect user locks and explicit intent. Then compare the best feasible candidate with the unchanged edit. Abstain if the gain is small, the answer is unstable or everything violates a protected constraint. Keep the reason distinct from a confident zero correction.
- **Reference.** Differentiate the smooth, deterministic pointwise model. Rerank the finalists with representative full-resolution crops including scatter, halation and spatial development. For grain, evaluate the same seeds across candidates and additional seeds for sensitivity. Keep negative granularity upstream of printing. Measure any change in candidate order between proxy and final render.
- **Uncertainty.** Test whether plausible spectra that reproduce the same observed camera signal would reverse the recommendation. Use their disagreement as a sensitivity measure until calibrated against actual failures. See [Lin and Finlayson on plausible spectral reconstruction](https://openaccess.thecvf.com/content_CVPRW_2020/papers/w31/Lin_Physically_Plausible_Spectral_Reconstruction_From_RGB_Images_CVPRW_2020_paper.pdf).

## 3. Separate the comparisons

Use the proposed 60 photographs for diagnosis. If the first 12 come from this pool, mark them as development cases. Split by shoot and keep the same material, output target, crop and saved manual settings within each comparison.

| Decision | Compare | Record |
|---|---|---|
| Is stock awareness useful? | Shared metering versus per-stock trial prints, with the same scene measurements | Blind preference, ties, zero-correction acceptance, correction time and lost stock character |
| Do semantics help? | Identical solver with statistical regions versus semantic regions | Missed subjects, loss of mood, severe errors and gains by scene |
| Which solver works best? | Coarse test strips alone, bounded gradient refinement from nominal, and the same refinement seeded from test strips | Solution quality relative to an offline sweep, stability to small perturbations, and wall time on the same hardware |
| Does uncertainty help? | Same solver with and without abstention based on changes in recommended exposure and filtration across plausible spectra | Compare errors at equal automation coverage, plus overall outcomes including abstentions |
| How much improvement remains available? | Automatic choice and expert choice from the same candidates, each rechecked against the same default | Repeatable human gains, missed opportunities, ties and cases with no acceptable option |

Report coverage as the proportion of eligible photos automatically adjusted. Track failures among adjusted photos and among all photos. This prevents apparent wins from simply abstaining more often. The [risk and coverage framework](https://proceedings.neurips.cc/paper/2017/hash/4a8423d5e91fda00bb7e46540e2b0cf1-Abstract.html) is a useful starting point. Choose a primary outcome, smallest worthwhile gain and acceptable harm before the independent study. Estimate its size using shoot and reviewer clustering.

## Numerical check · why two exposure controls can be ambiguous

Use stops for scene level x, film offset e, print exposure p and negative attenuation A. The log exposure reaching the paper is p − A(x + e). In the straight part of a curve, A(x) ≈ a·x + b. Raising film exposure by one stop and print exposure by a stops then cancels across that region. Both controls may be numerically precise while the photograph supplies almost no evidence for choosing between them.

Reproduce the illustration with Python and NumPy. This smooth toy curve is deliberately simple and has no measured film data.

```python
import numpy as np

def attenuation(x):
    return 0.15 * (np.logaddexp(0, 4*(x+4)) - np.logaddexp(0, 4*(x-4)))

print_offset = attenuation(1) - attenuation(0)
for span in (1, 5):
    x = np.linspace(-span, span, 101)
    baseline = -attenuation(x)
    adjusted = print_offset - attenuation(x+1)
    print(span, np.max(np.abs(adjusted - baseline)))
```

The largest difference in paper exposure is about 0.00005 stops over ±1 stop and 0.60 stops over ±5 stops. These are differences before the paper response. The example demonstrates the ambiguity, without predicting its magnitude for a real stock.
