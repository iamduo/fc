# What Film Computer can learn from Negative Lab Pro

27 December 2026 · Product study · Mac and iPad at `dc9a295`

**Build a scan finish first.** A photographer likes what E100 did to a blue sky. The face in the shade needs to come up, the white shirt needs to keep its texture, and only the shadows look too cyan. Today the obvious moves are to expose the film more and warm the whole frame. Both can change the sky. Let the photographer keep the developed slide and make a second set of decisions about the scan.

This would help anyone using the existing reversal stocks. It would also give photographers who digitize real slides a reason to open their scans in Film Computer. The two workflows can share finishing controls while keeping their inputs distinct.

## What slide support means

| Starting point | What the software does |
|---|---|
| A digitized slide in Negative Lab Pro | The Lightroom plug-in's **Positive** mode analyzes a positive and adjusts its tonal range and color. **Edit Only** skips analysis and goes straight to manual editing. The author demonstrates this with a camera scan of Provia. [Version 3.1, section 2](https://forums.negativelabpro.com/t/negative-lab-pro-v3-1-new-color-processing-support-for-slide-film-improved-batch-editing-and-more/8492) |
| A scene photograph in Film Computer | The selected reversal film turns scene light into dye densities. **Lightbox** takes the uncovered D50 lamp as white. **Lab Scan** takes clear film as white. Both view the same developed slide. [Viewing model](../filmcomputer/slide_view.py#L16-L37) |
| A digitized slide in Film Computer today | The app can open supported RAW or TIFF photographs of slides. Choosing E100 or Provia simulates another film exposure. Even Neutral has its own display response. There is no dedicated positive-scan input with a choice between direct editing and scan analysis. [Input](../filmcomputer/photo.py#L161-L215) · [Neutral and film rendering](../filmcomputer/material.py#L206-L238) |

The [standalone Desktop announcement](https://forums.negativelabpro.com/t/introducing-negative-lab-pro-desktop/10766) covers RAW processing, grid editing, scopes and color models. Users report [a slide mode](https://forums.negativelabpro.com/t/introducing-negative-lab-pro-desktop/10766?page=5) and [editing a slide cast](https://forums.negativelabpro.com/t/introducing-negative-lab-pro-desktop/10766?page=8). The detailed Positive and Edit Only descriptions above come from the plug-in. I could not verify that every control appears in Desktop's slide mode. This review uses documentation and source inspection, with no hands-on comparison of the two products.

## The control gap

On a slide, the main [Mac](../native/VisualScale.swift#L3-L31) and [iPad](../native/iPad/Sources/Session.swift#L4-L28) adjustments are **Exposure** (±3 EV), **Warmth** (±0.60) and **Tint** (±0.45). Paper (±2 EV) applies to negatives. On released slides those three adjustments act on layer exposure before development. [Reference path](../filmcomputer/material.py#L214-L229) · [iPad renderer](../native/iPad/Core/Render.cpp#L195-L242)

[Stock Lab](../filmcomputer/stock_lab.py#L15-L53) already gives unusually detailed control over each record's sensitivity, contrast, maximum density, dye spectrum and interactions. Changing a dye or the response of the emulsion changes the material. A photographer should also be able to set a black point or remove a cast from one print while keeping that material intact.

The first two columns below compare the [plug-in's editing guide](https://www.negativelabpro.com/guide/basics/), its [3.1 color updates](https://forums.negativelabpro.com/t/negative-lab-pro-v3-1-new-color-processing-support-for-slide-film-improved-batch-editing-and-more/8492) and [Desktop features](https://www.negativelabpro.com/pricing/) with the current apps. The last column proposes original Film Computer controls.

| Negative Lab Pro capability | Closest Film Computer control | What I would add |
|---|---|---|
| Exposure and separate gamma-based brightness | Film Exposure changes where a scene falls on the emulsion curve | **Scan exposure** for overall gain after development and **Midtones** for brightness with fixed endpoints. |
| Contrast, Lights and Darks | Per-record Contrast in Stock Lab | **Contrast** around middle gray, plus **Shadows** and **Highlights** with smooth transitions. Lift faces without moving the entire sky. |
| Whites and Blacks, separate clipping controls | [Mac strips](../native/Studio.swift#L320-L325) show near-white and near-black percentages. [iPad strips](../native/iPad/Sources/Comparison.swift#L76-L109) show EV steps. | **Black point** and **White point** with a live RGB histogram and a hold-to-show clipping overlay. Separate the input range used from the output floor and ceiling in advanced controls. |
| Soft Highs, Soft Lows, Lab Glow and Lab Fade | Halation spreads light spatially. Diffusion softens detail. | **Highlight roll-off** and **Shadow roll-off** reshape tones without adding blur. Show what happens to texture as compression increases. |
| Neutral picker and alternative white balances | Global Warmth, Tint, RAW balance and Lab Tech subject marking | **Sample neutral** with Current, Half and Full proofs. Average a patch, flag clipped samples and preserve intentional warmth. Keep subject marking independent. |
| Shadow, midtone and highlight color balance with adjustable ranges | Warmth and Tint change the whole image | **Color by tone** with the same two familiar axes in each range. Preview the affected tones. Remove cyan in dark cloth while retaining warm skin. |
| Saturation and adjustable color preset strength | Filters, stock choice and layer edits indirectly change colorfulness | **Saturation** that keeps neutral grays neutral. Test reds, foliage, skin and sky before adding finer hue controls. |
| Lab, cinematic and linear tone families | Simulated papers, Lab Scan M, slide viewing options | **Tone presets** with visible settings, strength and bypass. Compare the same frame with a softer shoulder, a harder midrange or no adjustment. |
| Desktop dye saturation, purity and overlap | Stock Lab dye strength, peak, bandwidth and interlayer interaction | Explore linked Stock Lab adjustments on a draft, checking the gray axis. Keep negative-specific dye modeling separate from basic slide correction. |
| Desktop scopes, history, snapshots and cross-frame comparisons | Split inspection, undo, test strips and one-frame comparisons | Save a named proof, pin it beside another frame and compare edits at the same zoom. Add RGB parade after the histogram. |
| Desktop flat-field correction, automatic framing and detail tools | Manual crop, camera framing, simulated grain and native inspection | For real scans, prioritize excluding the mount and correcting uneven illumination with a matching blank exposure. Evaluate sharpening separately from grain simulation. |

The vendor [lists editable curves, full HSL, dust removal and local dodging and burning as forthcoming](https://www.negativelabpro.com/pricing/). I excluded them from the shipping comparison. The plug-in's adjustable HSL preset strength is a narrower feature.

## Why separate film exposure and midtone brightness?

I ran the current reference model on synthetic gray patches, using the same pairs as the [earlier slide study](Slide-character.md#where-to-look). For each film, I matched the brightness of 18% gray two ways. One increases film exposure by one stop. The other leaves exposure alone and applies a simple power curve to the existing scan. A larger gap between two patches means the rendition separates those tones more clearly.

| Lab Scan result | Middle gray L* | Shadow gap ΔL* | Highlight gap ΔL* |
|---|---:|---:|---:|
| E100 · unchanged | 49.50 | 10.19 | 3.83 |
| E100 · film +1 EV | 69.10 | 17.01 | 1.63 |
| E100 · matched midtones | 69.10 | 13.23 | 2.18 |
| Provia 100F · unchanged | 49.50 | 10.49 | 3.52 |
| Provia 100F · film +1 EV | 71.34 | 15.85 | 1.07 |
| Provia 100F · matched midtones | 71.34 | 12.23 | 1.82 |

**At equal middle gray, lifting the scan preserved more highlight separation. Extra film exposure preserved more shadow separation.** Neither choice wins everywhere. A linked strip showing the face and the shirt together would make this tradeoff visible before committing.

To reproduce, pass equal-channel linear Rec.2020 values 0.0225, 0.045, 0.18, 0.72 and 0.90 through [catalog.forward](../filmcomputer/catalog.py) for `reversal` and `provia100f` at 0 and +1 film EV with other controls zero. Take linear sRGB luminance Y. For the illustrative curve raise each zero-EV Y to the power `log(Y₊₁ at 18%) / log(Y₀ at 18%)`. Convert each result to CIELAB L* relative to display white and subtract the two low and two high pairs separately. This isolates tone response. The curve illustrates a possible control. It does not model Negative Lab Pro's algorithm, establish photographic accuracy or measure recovered detail.

## Where the controls belong

1. **Finish a simulated slide.** In Lab Scan, open **Tone** or **Color**. Keep Film Exposure in Develop. Use the existing five-position strip and ruler for one finishing control at a time. Compare Lightbox, the original Lab Scan and the adjusted scan. Bypass the finish in one action. Returning to Lightbox keeps the adjustments dormant.
2. **Open a real slide.** Offer **Slide scan** as an explicit source choice. Start with a supported linear camera RAW or a tagged 16-bit TIFF. Respect the TIFF's existing color rendering. Bypass virtual exposure, stock development, added grain, diffusion and halation. Offer manual editing immediately and optional **Analyze** after excluding the mount. Show the proposed endpoints and color correction individually. A clipped source channel stays clipped.
3. **Reuse the finish.** Let a photographer pin a reference, choose frames made under similar light, preview selected changes on the contact sheet and undo them together. Allow copying a finish or adding a relative adjustment. A +0.05 warmth adjustment turns −0.02 into +0.03. Exclude locked controls and flag exceptions. Keep crops, subjects, source exposure and metering decisions local. Add export of picks with a recipe per original.

For a real slide, distinguish **Balance backlight** from **Sample neutral**. The first uses a blank exposure of the same light source and setup. The second uses a patch the photographer believes should look gray in the picture. Keep the captured color if neither is available. A black mount is unsuitable for either reading.

For negatives, let the photographer compare [Endura, Crystal Archive, Kodak 2383 and Lab Scan M](../filmcomputer/papers.py#L20-L42) side by side with the developed negative and grain seed held fixed. Then try the same finishing controls on the chosen output. Keep paper exposure independent so that the photographer can still choose how the simulated paper responds to light.

The plug-in distinguishes [Sync Settings from Match](https://www.negativelabpro.com/guide/batch/). Match also copies the analysis. Film Computer's [roll](../native/FilmModel.swift#L156-L175) can contain unrelated lighting and different stocks. Start with manual groups and explicit changes. Later, test [shared Lab Tech suggestions by lighting group](../Film-Computer-Strategy.md#sequence-the-research). A [published comparison](https://www.analog.cafe/r/why-are-film-comparisons-so-hard-jpf6) illustrates how two scans can still differ under shared roll analysis. It does not establish how often that happens.

## Build order and checks

1. **First prototype** — Lab Scan midtones, contrast, shadows, highlights, black and white points, saturation, neutral sampling and clipping preview. Compare fixed film exposure against a finished scan on a backlit portrait, bright fabric, dense foliage and a warm sunset. Check whether photographers can finish more frames without leaving the app.
2. **Next** — precise scan gain, separate highlight and shadow roll-off, color by tone, named proofs and the real positive input. Test a clean slide, a faded slide with a cast, a mounted slide and an already corrected TIFF. Keep the unchanged input available. Apply neither negative inversion nor simulated emulsion to a real positive.
3. **Then** — reusable finishes, selective sync and export of picks. Compare time to finish a mixed-light roll, corrections undone and accidental changes to locked frames. Leave real negative inversion, branded scanner matching and automatic detail adjustments for separate decisions.

On Mac and iPad, share the control definitions, limits and versioned finish. Apply it after the viewing transform and before final gamut compression where the working values are still available. Preserve the existing rendering path when the finish is absent or off. Store the resolved values per photograph so that replay needs no other frame or local preset. Keep Lab Tech's current authority unchanged. Test all slide views, old recipes, zoom, strips, export, undo and cross-device replay. Compare untouched outputs across the catalog before modifying any shared path. [Current replay requirements](../Film-Computer-Strategy.md#one-photograph-from-import-to-replay) · [Deferred research](../Film-Computer-Strategy.md#nice-to-have)
