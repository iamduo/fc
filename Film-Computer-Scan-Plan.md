# Film Computer · Scan workspace plan

**Proposed · 27 December 2026 · Mac and iPad**

Give photographers control over how a developed frame looks on screen and in the exported file. Start with simulated slides in **Lab Scan**. Extend the same controls to negative prints and Lab Scan M once the slide workflow is dependable.

**Scope.** Use photographs already in Film Computer. Physical slide scanning, scanner hardware, new import modes and negative inversion are out of scope. This plan supersedes the build order in the [Negative Lab Pro study](research/Negative-Lab-Pro.md).

## The first photograph to get right

An E100 portrait has a blue sky, a face in shade and a bright white shirt. The photographer likes the sky and the exposure of the slide. They want to brighten the face, keep the shirt texture and remove a cyan cast in the shadows.

1. In **Develop**, choose the film exposure and inspect the slide on **Lightbox**.
2. Open **Scan** and preview **Lab Scan**. Move the brackets to the face and use the five crops to choose a **Midtones** adjustment. Check the shirt with split detail and the clipping overlay.
3. Open **Color**, select **Shadows** and adjust Warmth or Tint. Preview the affected tones and check the sky. The adjustment affects all similar tones in the frame.
4. Compare **Lightbox**, **Lab Scan** and **Adjusted scan** at the same position and zoom. Apply the chosen finish or cancel to restore the entry view and edit.
5. Export the selected view with a recipe. Reopen it on the other device and get the same result without repeating the adjustment.

The [gray-patch comparison](research/Negative-Lab-Pro.md#why-separate-film-exposure-and-midtone-brightness) explains why both exposure and brightness matter. At equal middle gray, lifting midtones preserved more separation in the whites on E100 and Provia. Increasing film exposure separated the dark patches better. Test both choices on photographs before settling the curves.

## Controls

Use one active control, the existing five linked previews, fine ruler, full-range rail and numeric entry. Keep the photograph visible as the photographer moves between **Tone**, **Color** and **Inspect**. Share labels, units, limits, reset values and steps across Mac and iPad. Support hover and keyboard on Mac, and touch preview with slide-away cancellation on iPad.

| Group | Controls | Expected behavior |
|---|---|---|
| Tone | Scan exposure, Midtones, Contrast | Set gain in EV after development. Adjust midtone brightness with fixed endpoints. Vary contrast around middle gray. |
| Tone | Shadows, Highlights, Black point, White point | Shape dark and bright regions independently. Show where the chosen endpoints discard separation. Prevent crossed endpoints. |
| Tone · Advanced | Shadow roll-off, Highlight roll-off | Soften the transition into black or white while keeping the curve monotonic. Leave halation and diffusion unchanged. |
| Color | Warmth, Tint, Saturation, Sample neutral | Adjust the scan independently of Develop. Saturation preserves neutral grays. Sample an area and preview Current, Half and Full correction. Flag clipped samples and leave Mark subject alone. |
| Color · Advanced | Shadows, Midtones, Highlights | Give each range its own Warmth and Tint with smoothly overlapping ranges. Show which tones will change before applying. |
| Inspect | RGB histogram, clipping overlay, comparison wipe | Measure the current output, identify clipped channels and label preview readings. Output clipping alone cannot establish lost sensor detail. |

**Bypass** temporarily shows the unadjusted output. **Reset scan** clears only the current output's scan adjustments and can be undone. Both preserve stock, film and paper exposure, crop, filter, grain seed, Lab Tech decision and locks.

## Delivery sequence

| Milestone | Work | Ready when |
|---|---|---|
| 1 · Slide prototype | Implement Scan exposure and Midtones end to end on E100 and Provia, including compare, undo, inspection, export and replay. Keep this prototype internal. | Changing scan gain by +1 EV doubles linear values before subsequent mapping. Midtone changes hold both endpoints. Bypass exactly restores the original Lab Scan. |
| 2 · Slide release | Complete Tone, Color and Inspect for all supported reversal stocks, versions and Stock Lab variations. Keep the advanced controls collapsible. | The portrait workflow works on both devices. Switching to Lightbox leaves it untouched. Returning to Lab Scan restores the saved finish. |
| 3 · Negative outputs | Compare Endura, Crystal Archive, Kodak 2383 and Lab Scan M with the same developed negative and grain seed. Finish the selected output. | Paper exposure still controls the printing process. The finish applies once after the selected output. Switching outputs preserves each one's edits. |
| 4 · Reuse across a shoot | Add editable tone presets with strength, named proofs, a pinned reference, selective copy or relative adjustment, and export of picks. | A photographer can preview the selection, skip incompatible or protected frames and undo the group once. Every exported recipe replays independently. |

Keep dye purity and overlap experiments in **Stock Lab**. Changes to the emulsion deserve a separate comparison. Consider RGB parade, waveform and suggested adjustments for groups shot in similar light after observing where the manual workflow falls short.

## Rendering and saved edits

- **Place the finish once.** Apply it to floating-point color after the selected slide view or negative output, before final gamut compression and encoding. Start with scan gain, balance, tone, color by tone and saturation, in that order. Share the math across the [reference](filmcomputer/material.py), [accelerated CPU](filmcomputer/fast_kernel.cpp), [Metal preview](native/iPad/Core/Preview.metal) and [independent E100](filmcomputer/Independent.hpp) paths. Use one set of parameters for the whole frame so zooming or cropping cannot change the result.
- **Keep decisions independent.** Add a versioned scan record alongside the existing film finish. Store it per frame and output. Keep Lab Tech's four controls, source exposure and frozen decision intact. Include the effective scan settings in proof and thumbnail cache keys, leaving the [metering key](native/iPad/Sources/Darkroom.swift#L26-L58) unchanged.
- **Preserve the defaults.** New slides still open in Lightbox. Earlier recipes that omit the slide view still use Lab Scan. Leave adjustments dormant on Lightbox and unsupported materials. Previewing another view never changes the export selection. Applying a slide finish explicitly selects Lab Scan.
- **Protect replay.** Preserve the exact legacy path and recipe shape for untouched edits. For a finished output, record the resolved values and finish version separately from the stock revision. Require readers to recognize the new recipe version before rendering. Test unsupported versions and invalid values on [Mac](filmcomputer/darkroom.py) and [iPad](native/iPad/Sources/Recipe.swift). Presets and reference photos must be unnecessary for replay.

## Release checks

- [ ] Compare existing recipes and unadjusted renders across the full stock catalog. Verify unchanged stock identities, defaults, locked totals and legacy replay.
- [ ] Test gray ramps, saturated colors, near-black and near-white patches, extreme settings and combinations. Check monotonic tone response, finite values, neutral preservation and visible clipping warnings.
- [ ] Compare previews, test strips, 1:1 crops, contact sheets and full-size JPEG, PNG and TIFF outputs against the same resolved edit. Exchange recipes in both directions. Run the [Mac checks](README.md#reproduce-the-checks) and [iPad CPU, Metal and UI checks](native/iPad/README.md#verification).
- [ ] Compare Develop alone with Develop plus Scan on the portrait, a sunset, dense foliage and a deliberate silhouette. Record time to an accepted print, unwanted color shifts, lost texture and cases that still need another editor. Keep private proofs local.
- [ ] Check responsiveness during a ruler drag, memory on large RAW files and cancellation of stale previews. Verify the Mac build and Release iPad build on available hardware. Record any intentional difference or unverified device check in the [parity note](README.md#mac-and-ipad-parity).
