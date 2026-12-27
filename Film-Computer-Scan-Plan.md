# Film Computer · Negative Lab Pro feature parity plan

**Proposed for Mac and iPad · 27 December 2026 · Planning only**

**Goal.** Let a photographer finish a single frame, compare alternatives, carry a chosen look through a shoot and export the picks without leaving Film Computer. Start with a working **Scan** workspace for simulated E100 and Provia. Extend it to negative outputs, color and detail tools, proof history, presets, roll analysis, synchronized edits and batch export.

**Boundary.** Start with existing photographs and Film Computer's simulated films. Physical slide scanning, scanner setup and calibration, new scan imports, border sampling, mount detection, negative inversion and hardware integration are outside this plan. The [earlier study](research/Negative-Lab-Pro.md) gives the comparison evidence. This document replaces its proposed delivery order.

[Feature coverage](#feature-coverage) · [Build order](#build-order) · [Workspace](#workspace) · [Tone](#tone) · [Color](#color) · [Output and detail](#output-and-detail) · [Proofs](#proofs) · [Presets](#presets) · [Rolls](#rolls) · [Export](#export) · [Implementation](#implementation) · [Release checks](#release-checks)

## Feature coverage

The target is equivalent photographic control using Film Computer's own rendering and interface. Each row names a milestone and a result the photographer should be able to verify. **Existing** means extend or protect an ability both apps already have. **Partial** identifies a related control that solves only part of the task. **New** identifies a missing workflow. **Study** requires evidence before release.

| Capability | Starting point | Planned result | Milestone |
|---|---|---|---|
| Independent brightness | Partial · film exposure and negative paper exposure | Brighten a finished frame while holding exposure and development fixed | 1 |
| Contrast, lights and darks | Partial · Stock Lab adjusts layer contrast | Shape image contrast, shadows and highlights separately | 2 |
| Black and white clipping | Partial · Mac exposure strips report near-limit pixels | Select the usable input range and see discarded values by channel | 2 |
| Output levels, glow and fade | New | Set the darkest and brightest output values and soften each end independently | 2 |
| Tone families | Partial · simulated paper and scanner outputs | Try editable linear, lab and cinematic interpretations at variable strength | 2, 6 |
| Manual and suggested balance | Partial · Develop warmth, tint, RAW balance and Lab Tech | Sample a neutral area or audition neutral, warmer and cooler suggestions after development | 3 |
| Three-way color and saturation | New | Correct a shadow cast while protecting midtones, control the affected ranges and adjust overall color strength | 3 |
| Slide rendering | Existing · Lightbox and Lab Scan | Compare all three renditions including the adjusted scan at one magnification | 1–3 |
| Negative printing and scanning | Existing · four outputs | Proof the same developed negative through four outputs, then finish each independently | 4 |
| Dye saturation, purity and overlap | Study · individual Stock Lab dye controls exist | Try linked changes to a virtual stock and inspect the gray axis and colors | 4 |
| Scanner detail | New · grain, halation and diffusion already exist | Control edge sharpening, grain smoothing and color speckles separately at native resolution | 5 |
| Scopes and loupe | Partial · split detail, zoom and test strips | Inspect clipping, tone response, spatial brightness and channel balance | 2, 5 |
| History and comparison | Partial · session undo, wipe and four-up | Reopen a named proof, compare against a frame or earlier edit and restore it | 6 |
| Reusable looks | Partial · My Stocks and source-bound recipes | Save and share a selection of finish settings independent of the source | 6 |
| Editing in the grid | Partial · contact sheets, flags and stock actions | Adjust a primary frame while keeping neighboring frames and the selection visible | 7 |
| Copy, Sync and Match | New beyond stock assignment | Copy fields, nudge a group or replace a compatible finish from a reference | 7 |
| Roll analysis | Study · Lab Tech currently evaluates a frame | Offer a shared balance by lighting group with visible per-frame exceptions | 8 |
| Batch delivery | Partial · single-frame export and recipe replay | Export a selection, picks or roll with safe naming, progress and retry | 9 |

### Basis for the comparison

- The [Lightroom plug-in editing guide](https://www.negativelabpro.com/guide/basics/) describes tone profiles, separate brightness and exposure, clipping, roll-off, color sampling and tonal color controls. The [v3.1 announcement](https://forums.negativelabpro.com/t/negative-lab-pro-v3-1-new-color-processing-support-for-slide-film-improved-batch-editing-and-more/8492) covers positive editing, saturation, adjustable color treatments and Match.
- The [Desktop announcement](https://forums.negativelabpro.com/t/introducing-negative-lab-pro-desktop/10766) describes dye controls, scopes, detail, the loupe, grid editing, history and snapshots. The [v3 workflow](https://forums.negativelabpro.com/t/negative-lab-pro-v3-0-the-next-level-of-film-processing/6429) and [batch guide](https://www.negativelabpro.com/guide/batch/) distinguish roll analysis from syncing and matching.
- These sources cover different products and modes. The proposed ranges, profile names, protection rules and interactions below are Film Computer design choices. No exact scanner, proprietary color model or algorithm match is claimed.
- The vendor [lists free-form curves, full HSL editing, dust removal and local editing tools as forthcoming](https://www.negativelabpro.com/pricing/). Those tools, Lightroom catalog migration, DNG delivery and replacement RAW decoding are outside the recommended scope. Keep physical validation and adaptive detail preservation [deferred](Film-Computer-Strategy.md#nice-to-have).

## Build order

Build the corresponding Mac and iPad behavior together. Each milestone ends in a working edit, comparison or export. The final column gives the demonstration required to mark each milestone complete.

| Order | Depends on | Demonstration |
|---|---|---|
| 0 · Preserve the baseline | Current build | Save representative old recipes and expected images privately. Replay them on both platforms. Record stock identities, preview error, memory and timing before changes. |
| 1 · First complete edit | 0 | Adjust scan exposure and midtones on E100 and Provia, inspect at 1:1, cancel, apply, undo, export and reopen on the other device. |
| 2 · Tone and clipping | 1 | Match middle gray two ways. Adjust the white shirt independently of the face. Compare endpoints, soft transitions and profiles on the same frame. |
| 3 · Slide color | 2 | Correct a cast in shade without flattening the sunset. Complete all supported reversal stocks, versions and variations. This is the first proposed public release. |
| 4 · Negative outputs and dye study | 3 | Compare four finishes with fixed development. Apply one, switch away and back, and recover the exact edit. Report the separate dye experiment. |
| 5 · Detail and scopes | 2–4 | Inspect grain beside a sharp edge. Match the native crop to export with detail enabled and show correctly labeled scopes. |
| 6 · History and presets | 3–5 | Save a proof and a reusable finish. Restart, change the preset and recover the earlier proof exactly. |
| 7 · Contact sheet and sync | 6 | Finish selected frames together, preserve protected exceptions and undo the entire group in one action. |
| 8 · Lighting groups | 7 | Compare single-frame edits, manual sync and suggested group balance on mixed light. Record where the suggestion should abstain. |
| 9 · Batch export | 7 | Deliver a mixed selection, interrupt it and retry only unfinished files. Replay each result without access to the roll. |

The dye study and suggested group balance have independent decisions. If either experiment fails its checks, keep the manual workflow available and record the result. Batch export can proceed alongside the lighting-group study.

## Workspace

### A portrait from Develop to export

1. Choose E100 in **Develop**. Keep the film exposure that gives the desired blue sky. Check the simulated transparency on **Lightbox**.
2. Open **Scan**. It starts a draft using **Lab Scan**. Put the brackets over the face in shade and pin a second detail on the white shirt. Each of the five linked previews now shows both details at the same adjustment.
3. Raise **Midtones**, check highlight separation and hold the clipping warning to see which channels reach the limit. Select **Color → Shadows** to correct cyan in the dark cloth. Preview the affected range.
4. Wipe between the original and adjusted scans, or compare both with Lightbox at a shared zoom. **Apply** commits one edit and selects Lab Scan. **Cancel** restores the original view, crop, edit and history.
5. Export the chosen view and load its recipe against the same original on the other device. The second detail, scope, matte and comparison position stay out of the exported pixels.

### What changes and what stays fixed

| Context | Behavior |
|---|---|
| Develop | Camera Exposure, Linear RAW, Auto, film exposure, filtration, grain, diffusion, halation, paper exposure and Lab Tech retain their current meanings. Scan controls have separate names and values. |
| Reversal | Fresh edits still start on Lightbox. Earlier recipes without a viewing choice still use Lab Scan. Lightbox always shows the unadjusted developed film. Switching back to Lab Scan restores its finish. |
| Negative | Scan starts from the effective paper or Lab Scan M. Display the output name throughout. Store a separate finish for each output. |
| Stock or version switch | Keep a frame's finishes by stock, version or virtual stock, and output. A new combination starts unchanged. Returning restores its finish. Offer explicit copy for a compatible destination. |
| Neutral, Original and Instant | Keep the existing behavior. Disable Scan with a short reason. Retain dormant settings when switching away. |
| Editing and navigation | Preview never changes a committed recipe. Keep undo and redo within the draft. On navigation with unfinished changes, offer Apply, Discard or Stay. Cancel pending renders when their edit is superseded. |
| Bypass and reset | Hold Bypass to see the unadjusted output. Reset one control, a group or the current output's whole finish. Keep resets undoable. Leave other outputs and Develop settings alone. |

Use one active control, five previews, the fine ruler, full-range rail and numeric entry. Keep the photograph visible as the photographer moves between **Tone**, **Color**, **Detail** and **Inspect**. Reuse the [Mac scale](native/VisualScale.swift) and [iPad session](native/iPad/Sources/Session.swift) interaction patterns.

| Mac | iPad |
|---|---|
| Hover a sample, click to adopt, step with arrows, drag the ruler or type a value. Pin a comparison from the filmstrip or history. | Sweep across samples, lift to adopt or slide away to cancel. Tap a value for entry. Pin a comparison through the same visible action. |
| Use a side inspector, adjustable split and keyboard-accessible actions. | Use a side inspector in landscape and a collapsible deck in portrait. Preserve the draft, selection and zoom through rotation. |

On both, support a single-detail layout on narrow screens. Expose control name, group, value, unit and reset through accessibility labels. Pair color warnings with text or patterns.

## Tone

The [gray-patch comparison](research/Negative-Lab-Pro.md#why-separate-film-exposure-and-midtone-brightness) showed why this stage matters. With the same middle-gray brightness on E100, a separate midtone lift retained a 2.18 ΔL* gap in the bright pair versus 1.63 with extra film exposure. Extra film exposure gave more separation in the dark pair. This is simulated evidence. Use it to test the distinction and let photographers choose.

### Proposed starting ranges

Treat these as prototype values for evaluating usefulness and precision. Freeze ranges, units, signed direction and reset values together on both platforms before saving a public recipe. Existing controls keep their ranges. A requested edit outside the safe range must show the effective limit before it commits.

| Control | Prototype range and reset | Behavior to test |
|---|---|---|
| Scan exposure | −3 to +3 EV, 0, fine step 0.01 EV | Multiply linear RGB by 2 raised to the EV value. +1 EV doubles the signal before mapping. The developed densities stay fixed. |
| Midtones | −100 to +100, 0 | Adjust brightness with fixed black and white anchors. Test a luminance power curve, with a positive value lifting middle gray. |
| Contrast | −100 to +100, 0 | Change slope about 18% gray. At neutral settings the pivot stays fixed. |
| Shadows and Highlights | Each −100 to +100, 0 | A positive value brightens its range. Blend smoothly into the middle and protect the opposite range. |
| Black clip and White clip | Lower threshold 0–20%, reset 0%. Upper threshold 80–200%, reset 100% | Choose which input luminances map to the output endpoints. Use percent of reference white after gain. Allow highlight headroom above reference white where available. |
| Blacks and Whites | Output floor 0–20%, reset 0%. Output ceiling 80–100%, reset 100% | Lift the deepest black or soften peak white independently of input thresholds. Show the output values separately from clipped-pixel percentages. |
| Shadow and highlight roll-off | Each 0–100, 0 | Round the toe or shoulder. Keep transitions continuous, with no spatial blur. |
| Fade and Glow | Each −100 to +100, 0 | Offer linked adjustments to shadow or highlight compression. Display the affected controls and store their resulting values. Keep optical halation separate. |

Expose the common adjustments first. Put input clipping, endpoint levels and roll-off under **Advanced**. Warn when a threshold discards values. Lowering an output white level cannot recover lost source detail. Use one luminance curve with chroma protection and run monotonicity checks over combined extremes.

**Tone profiles.** Offer Linear, Soft, Lab Standard, Lab Hard, Cinematic Flat and Cinematic Rich as original starting points. Linear adds no correction to the existing output response. Preview at 0–100% strength relative to the current settings. At 0% return precisely to the starting edit. Reveal the resulting values, allow manual refinement and reset the profile without resetting the film.

**Acceptance.** On a 16-bit ramp, changing only Midtones preserves endpoints and changing only Contrast preserves the pivot. Show that clipping two near-white patches merges them, while lowering Whites alone can preserve their separation. Test extreme combinations, very dark inputs, values above reference white, out-of-gamut channels and exact bypass. Match the five previews to the value finally applied.

## Color

| Control | Proposed behavior | Acceptance |
|---|---|---|
| Scan Warmth and Tint | Start at 0. Trial limits of ±0.60 and ±0.45 in equivalent stops with 0.01 steps. Positive moves toward warm and magenta. Preserve luminance as far as the output gamut permits. | A scan adjustment leaves RAW white balance, One-light, Lab Timing, lens filters, film-layer exposure and printing filtration intact. |
| Sample neutral | Sample a small area of the developed output before scan correction. Show the sampled area and Current, Half and Full correction. Let the photographer move or cancel the sample. | A gray patch with a cast moves closer to neutral. An already neutral patch stays neutral. Reject tiny, dark or clipped samples with a reason. Check crop, orientation, zoom and edge coordinates. Leave the subject mark and assistance switch unchanged. |
| Suggested balance | Offer Original, Neutral, Warmer and Cooler proofs on explicit request. Show the proposed numbers and why a suggestion was withheld. Save only the accepted correction for rendering. | Under mixed illumination, dominant neon or sunset light, the original remains selectable. Weak or conflicting neutral evidence yields no automatic change. |
| Color by tone | Provide separate Warmth and Tint for shadows, midtones and highlights. Add draggable range boundaries, feathering and a temporary mask preview. Label both ends of each axis. | Cyan shade can be corrected with limited highlight change. Weights vary continuously and sum to one. Moving the same controls in a different order produces the same pixels. |
| Saturation and color treatment | Trial saturation 0–200%, reset 100%. Provide a separate 0–100% strength for color presets. Scale chroma around the neutral axis, with gamut protection. | 0% saturation yields grayscale. A neutral ramp stays neutral when balance is zero. Test red fabric, foliage, sky, skin and bright signage for abrupt hue shifts. |

Use one luminance measurement after tone and before zonal correction to compute all three weights. Keep masks independent of the color adjustment itself. Show each range's red–cyan, green–magenta and blue–yellow balance as linked readouts of the two color axes. This gives photographers familiar color pairs without adding an accidental brightness change. Show any limited correction instead of claiming complete neutralization.

**Scanner color choices.** Compare Original, Clean Neutrals, Warm Portrait and Vivid Color on the same crop at fixed tone settings. Build these starting points from explicit balance, range and saturation settings. Use separate strengths for color and tone so a photographer can keep the contrast of one proof and the color of another. A zero-strength preview restores the entry edit exactly. Check for skin-tone shifts, flattened reds and loss of yellow–green separation. Keep any treatment that changes the stock's dye model in Stock Lab.

## Output and detail

### Four negative outputs

Show **Endura**, **Crystal Archive**, **Kodak 2383** and **Lab Scan M** in a synchronized grid. Show the stock-native choice, active output, current finish and any draft separately. Allow full-frame and linked detail comparisons. Offer **Same settings** for a controlled comparison and **Saved finishes** to compare the photographer's actual versions.

1. Freeze the original, exposure anchor, stock version, developed film, grain seed, crop, Lab Tech totals and locks for all comparison tiles. Display the same numeric print setting for each compatible tile.
2. Previewing a paper must leave the source edit unchanged. Because paper is a metering input, explicitly hold the accepted decision during comparison. On commit preserve the proofed totals. Offer fresh Lab Tech evaluation as a separate, undoable action with its own preview.
3. Keep positive paper EV's existing darkening behavior on paper. Apply the scan adjustment after the chosen output. [Lab Scan M](filmcomputer/papers.py#L239-L271) already has a scanner transform and tone mapping. Run that stage once.
4. Cancel restores the exact entry state. Applying one output updates only that frame and output. Check switching back, replay, virtual negatives, tungsten lighting, alternate papers, crop and filter combinations.

### Dye controls in Stock Lab

Offer three experimental controls on a virtual copy. **Dye saturation** targets richer color with stable grays. **Purity** changes separation between records. **Overlap** changes how selected dye bands interact, especially in yellows and greens. Give each a neutral position, linked previews, an affected-spectrum view and a parent comparison. Explain that these settings change the simulated material.

First try linked adjustments to [existing dye controls](filmcomputer/stock_lab.py#L15-L53) within their valid ranges. Show the resolved layer deltas and store those values in the variation. The [iPad bridge](native/iPad/Sources/StockHost.swift#L14-L31) expects three ordered sets of eight adjustments plus interaction. If the intended effect needs a different model, version the transform and bridge together before exposing it. Preserve signed dye contributions and test the combined transmission.

**Decision.** Compare the untouched parent, ordinary saturation and each dye treatment on neutral steps, saturated patches, skin and the four negative outputs. Record gray drift, clipping, hue changes and preference. Require exact parent restoration on zero and Cancel. If a control duplicates an existing one or introduces unstable color, keep the study and omit that control from release. Follow the [stock safeguards](#stock-safeguards).

### Manual scanner detail

Start with all amounts at zero. Separate **Edge sharpening** with amount, native-pixel radius and threshold, **Grain smoothing** with an independent amount, and **Chroma smoothing** for isolated color speckles. Offer Off, Gentle and Crisp as editable settings. Changing detail never changes simulated grain generation, format or seed. Keep camera-dependent tuning and automatic sharpness estimation deferred.

Process the finished image at native scale. Use identical edge handling and enough neighboring pixels for the complete filter chain on each tile. Label reduced previews. At 1:1 compare texture with and without detail at the same coordinates. Test fine type, hair, oblique edges, smooth grain fields, saturated borders and every crop edge. Reject visible halos, unexpected color bleeding, seams or a disagreement between native inspection and the exported crop.

## Proofs

**Scopes.** Give each scope a labeled input, a frame or crop scope, and a draft or settled status. Scopes observe the current proof and never change it.

| Tool | What the photographer can check |
|---|---|
| RGB histogram and clipping overlay | Inspect channel distributions, per-channel limits and the percentage of pixels affected. Separate the input range warning from final output clipping. Holding the warning highlights affected pixels. |
| Tone response | Overlay the active tone curve on the input distribution. Mark the gray pivot, endpoint thresholds and selected patch. Label it as the scan adjustment curve. |
| Waveform and RGB parade | Find where tones bunch up in the picture and where channels diverge. Check a left-to-right ramp and a neutral step chart. |
| Vectorscope and color by brightness | Inspect hue and saturation, then identify whether a cast is strongest in dark or light tones. A neutral ramp stays centered. |

**Inspection.** Keep Fit, 1:1, split detail, pan and zoom. Add a movable native-detail loupe and a neutral light, mid-gray or dark surround. Retain the loupe position across changes. If native pixels are still loading, say Preview. Changing the surround, loupe or scopes must never appear in a saved photo.

**History and snapshots.** Record meaningful committed changes per frame and collapse each continuous drag into one entry. Name, rename, duplicate and delete a saved proof. Store its versioned edit and frozen decisions locally. Restore a proof as a new undoable edit, preserving the working version. Keep recent history across restart and keep named proofs until explicitly removed. Missing originals or profiles should show an unavailable proof with a reason.

**Compare.** Pin any history step, named proof or other frame beside the working image. Offer side-by-side, stacked and wipe views, linked zoom and pan, and an independent view for different compositions. Keep the existing Neutral/Film and Lab Tech comparisons. Let the photographer select the comparison baseline explicitly. Never overwrite the pinned proof while editing.

**Acceptance.** Pin a saved portrait, change its stock and output, remove the source preset and restart. The saved proof must still reproduce from its original and required versions. Restore it, undo, and verify the intervening edit. Verify that viewing another frame or a history step leaves the active export untouched.

## Presets

Keep four distinct things easy to recognize.

| Saved item | What travels with it | Where it applies |
|---|---|---|
| My Stock | Parent, revision and material adjustments | Compatible photographs using that virtual stock |
| Finish preset | Chosen tone, color and detail fields, resolved values, compatible outputs and version | Other photographs, with strength and preview |
| Named proof | Frozen edit of one frame at a specific point in history | The same original |
| Export recipe | Exact source, renderer, stock, resolved development, active finish, crop and export settings | Reproduction on a compatible installation |

**Create and use.** Save selected fields from the current finish, name the preset and choose a group. Preview the included fields, untouched fields and strength before applying. Resolve strength against the entry edit on every drag to avoid cumulative changes. Blend continuous values in their control units. Require explicit selection for categorical choices such as changing the output. Mark changed presets as modified. Offer Reload, Update, Save As, Rename and Delete. Updating or deleting a preset cannot rewrite earlier edits.

**Share.** Import and export a small versioned preset file on Mac and through Files on iPad. Exclude photographs, source identifiers, file paths, exposure anchors, Lab Tech evidence, subjects, locks, crop and grain seed. Validate required fields, unsupported versions, duplicate names and limits before saving. Offer a renamed copy on conflict. Keep stock defaults unchanged. Any personal default must be opt-in, visible, reversible and restricted to future edits.

**Acceptance.** Create a tone-only preset on Mac, apply it at 50% on iPad, check the untouched color and detail values and export. Delete the preset and replay the recipe on Mac. An unsupported preset must leave the working edit intact.

## Rolls

### Edit without losing context

Extend the [Mac contact sheet](native/Gallery.swift) and [iPad browser](native/iPad/Sources/LibraryBrowser.swift). Keep one clearly marked primary frame, an optional pinned reference, the current selection and the count of eligible targets. Moving the primary with arrows, touch or the filmstrip preserves the selection. Editing changes only the primary until a batch action is chosen. Hold Bypass to compare neighboring frames together. Keep the current stock, flag, group and relink actions.

### Choose what to transfer

| Action | Semantics | Example |
|---|---|---|
| Copy and Paste | Copy checked groups or individual values into a reusable local clipboard. Preview on one or more frames. | Copy only the highlight roll-off to another shoot. |
| Sync selected settings | Replace only the chosen values with the primary frame's settings. Keep each target's own analysis. | Use the same contrast and saturation on six portraits. |
| Adjust selection | Add a relative change to each frame's starting values. Show the requested and effective change when a limit is reached. | Adding +0.05 scan warmth to −0.02 gives +0.03. |
| Match reference finish | Replace all compatible scan values with a frozen reference finish. Include its output choice only when requested. | Match a sequence of compatible prints, keeping each original's film exposure and crop. |
| Suggest group balance | Use evidence from user-selected frames to propose a starting color correction. Show exceptions before any commitment. | Balance the indoor sequence separately from the evening exterior. |

Negative Lab Pro's [Match](https://www.negativelabpro.com/guide/batch/) can also copy image analysis. Film Computer will deliberately keep each frame's source-bound decisions. A finish match guarantees equal selected settings. Different scene light or source exposures can still yield different photographs.

**Protection and undo.** Default to preserving stock and version overrides, existing locks, explicit Preserve or Silhouette intent, individual subjects, crops, RAW settings, filters, film and paper exposure, optical settings, seed, flags and roll membership. Let photographers protect a whole frame or a finish group. Skip incompatible targets and identify protected or limited fields. Never silently switch a slide to a negative or relink a custom stock.

Show before and after thumbnails with counts for changed, unchanged, limited and skipped targets. Permit exclusions. Freeze the target list and starting revisions on preview. Recheck before Apply. If a frame changed during review, refresh its proposal. Stage the group as one undoable operation, restore the original state on cancellation or failed commit and retain a per-frame record. Later Undo must preserve newer unrelated work.

### Roll analysis by lighting group

1. Begin with the photographer's selection. Offer **This frame**, **Reference frame** and **Lighting group** as alternative sources of balance. Keep the saved individual result available throughout.
2. Reuse [scene evidence](research/Intelligence.md#scene-analysis) to flag conflicting light, insufficient neutrals, different outputs, clipped samples and sudden scene changes. Suggest separate groups, with manual split, merge and exclusion. Treat the roll's stock choice as organization, never as proof of common lighting.
3. Estimate a conservative common balance from agreeing frames. Show the contributors, excluded frames and reason for each exception. Keep exposure and density local to each frame. Offer the current result beside the group suggestion, with adjustable strength. Show a consistent correction for the group and an optional per-frame refinement where reliable evidence supports it.
4. Use Apply, Hold or Abstain for each proposal. Honor existing intent and locks. Keep Lab Tech's four current controls and bounds unchanged. On explicit acceptance, store the resulting scan values per frame. Editing group membership later cannot alter an accepted frame.
5. Compare against manual sync and independent edits on separate shoots. Measure time, corrections after review, unwanted color variation on repeated subjects and loss of intentional changes in light. Keep suggestions optional if there is no clear benefit. Do not enable automatic roll-wide changes.

**Mixed-roll test.** Select twelve frames including daylight, tungsten, a sunset, a silhouette, a custom stock and a locked edit. Match the indoor frames, nudge the daylight group and leave protected frames untouched. Preview a suggestion and cancel. Undo the daylight change in one step, verify that the indoor match remains, then redo. Export one member after removing it from the roll. It must reproduce independently.

## Export

- **Scope.** Export Current, Named proof, Selection, Picks or Roll. Display frame count, destination, format, output name and recipe choice. Allow a paired unadjusted and finished proof. Each image gets its own matching sidecar when recipes are enabled.
- **Formats.** Keep native-size sRGB JPEG, PNG and TIFF, the existing 16-bit PNG/TIFF paths, Mac fast and reference choices and the iPad Files and share flows. Repeat the last export setup without reusing a source or overwriting its destination.
- **Naming.** Preview names built from roll, frame number, stock, output and optional proof name. Sanitize components. Check both image and sidecar destinations. Offer numbered copies or Skip on collision. Never overwrite originals.
- **Queue.** Freeze committed edits when queued. Show current file, completed count and failures. Write through temporary files, validate each requested pair, then publish it. Bound concurrent native renders on iPad. Cancellation preserves completed pairs, removes incomplete output and leaves remaining jobs retryable.
- **Recovery.** Report missing originals, unavailable stock packs, changed source identity, disk-full errors and loss of folder access per frame. Retry failed or remaining frames using the frozen job. If the original changed, ask for the correct file before retrying that item.

**Acceptance.** Queue two same-named originals, one unavailable reference, a cropped frame and a named proof. Edit one frame after queuing and interrupt an export. Retry. Verify the successful files use the queued edits with unique names, every requested sidecar replays against the correct original, and disabling recipes produces only images.

## Implementation

### Rendering order

1. Keep source decoding, camera exposure, metering, filters, exposure, development, optical effects, seeded grain and the selected output's existing transform intact.
2. Take floating-point RGB after slide viewing, paper viewing or the existing Lab Scan M transform. Preserve values outside the display range until the chosen mapping requires limits. Never derive the finish from an encoded thumbnail.
3. Apply scan gain and global color balance. Normalize the selected input interval. Shape luminance with midtones, contrast, shadows, highlights and roll-off. Apply the output floor and ceiling. Preserve hue where possible and define stable behavior near zero.
4. Compute tonal weights once. Apply color by tone and saturation, then manual detail. Finish with a single display gamut compression and encoding. Evaluate with the same parameters over the whole frame. Supply neighboring pixels for detail before trimming to the crop.
5. If the active finish is absent or at identity, use the legacy renderer directly. Do the same for Lightbox and temporary bypass. Confirm pixel identity, including grain, on every backend.

### Code and data boundaries

| Area | Existing integration points | Planned change |
|---|---|---|
| Shared editing | [FilmModel](native/FilmModel.swift), [Mac engine](native/Engine.swift), [iPad session](native/iPad/Sources/Session.swift) | Add a shared Swift scan control definition and value model. Keep committed state, draft previews, temporary bypass and proof selections distinct. |
| Reference and CPU | [Reference finish](filmcomputer/material.py#L214-L229), [compiled finish](filmcomputer/fast_kernel.cpp#L114-L130), [iPad renderer](native/iPad/Core/Render.cpp), [independent E100](filmcomputer/Independent.hpp#L175-L196) | Implement a separately versioned path for pre-gamut output and the scan transform. Use common numerical fixtures for Python and both native apps. |
| GPU and inspection | [Mac Metal](filmcomputer/preview.metal), [iPad Metal](native/iPad/Core/Preview.metal), [native crop](filmcomputer/detail.py) | Apply the same transform before clamping. Match CPU and Metal rounding at output. Cache intermediate values only under a memory budget. Fall back to the verified CPU path for unsupported operations. |
| Metering and caching | [Mac worker](filmcomputer/worker.py), [iPad metering key](native/iPad/Sources/Darkroom.swift#L26-L58), [print key](native/iPad/Sources/Darkroom.swift#L351-L365), [contact images](native/iPad/Sources/ContactImage.swift) | Add the effective finish and its version to print, strip, detail and contact cache keys. Leave scan values out of scene, meter and decoded-image keys. Discard stale work on every change. |
| Library and history | [Mac library](native/MacLibrary.swift), [iPad library](native/iPad/Sources/Library.swift) | Persist per-output state and local named proofs. Use recoverable group updates for batch edits. Maintain a single selected export state per frame. |
| Recipes and CLI | [Mac recipes](filmcomputer/darkroom.py), [iPad recipes](native/iPad/Sources/Recipe.swift), [CLI replay](filmcomputer/__main__.py#L55-L78) | Add support for finished recipes on all readers before enabling writes. Verify both reference and accelerated implementations. |

### Recipe contract

- **Old and unchanged edits.** Continue reading and writing `filmcomputer.photo.1` for unchanged outputs. Preserve omitted legacy fields, including the original Lab Scan default. Never infer a new finish from a preset or a later app default.
- **Active edits.** Propose `filmcomputer.photo.2` for exports with a nonidentity finish. Keep the existing source, stock, renderer, crop, seed, exposure anchor, evidence and resolved decisions. Add a separate `scan` object with its version, output ID, resolved tone, color, range and detail values and a scan implementation identity. Keep the base stock revision independently verifiable.
- **Separation.** The existing `finish` holds optical settings. The four existing manual and suggested controls retain their meaning. The library can remember dormant finishes and history. A sidecar carries the active rendition and all values it needs. It must work without the originating roll, presets, other frames, sampled patch or analysis service.
- **Validation.** Reject nonfinite numbers, inverted boundaries, impossible output combinations, missing required values, unknown versions and mismatched implementations before replacing the active edit. Keep the original recipe intact. Offer explicit migration to a copy only when a supported conversion exists. An older reader must reject a finished recipe it cannot reproduce.
- **Cross-device test.** Export a cropped E100 adjusted scan on Mac, reopen on iPad, switch to Lightbox and back without re-metering, then export to Mac and replay in the CLI. Repeat in reverse with a custom negative, a different paper and Lab Tech locked. Compare rendered pixels and effective parameters.

### Stock safeguards

Some current fingerprints include source bytes. Editing [material.py](filmcomputer/material.py#L46-L58), [fast.py and its compiled kernel](filmcomputer/fast.py#L69-L73), [Stock Lab and detail code](filmcomputer/stock_lab.py#L30-L35) or the [independent E100 sources](filmcomputer/variants.py#L16-L53) can invalidate earlier recipes even when pixels appear identical.

- Run the [stock register check and rollback procedure](README.md#stock-history-and-rollback) before work and on the candidate. Preserve matching environments, profiles and required current and retired E100 packs privately. Prove that the archived version can reproduce a saved export.
- Isolate new code from fingerprinted implementations. Preserve the original paths and hashes. Never relabel an unknown renderer as an existing revision to make a test pass.
- For an actual material change, preserve prior [registry entries](filmcomputer/stock_versions.json). Append the revision, date, change, evidence, uncertainty, profile hashes and reference and accelerated renderer hashes. Test every stock affected by a shared change.
- For every calibration candidate, including rejected dye trials, append and verify the [private visual log](README.md#private-visual-log). Compare against the pinned baseline and last accepted version. Flag a missing photograph and retain the baseline. Keep originals, proofs, identifying data, private logs, packs and generated builds out of Git.

## Release checks

| Check | Required evidence |
|---|---|
| Compatibility | Replay previous reference and accelerated recipes with assistance on, off, held and abstaining. Include old RAW profiles, retired variants, legacy filters, grain modes, virtual stocks and omitted viewing settings. Untouched renders and frozen decisions must remain identical under pinned conditions. |
| Material coverage | Exercise the full 33-stock baseline, including Under Review stocks, both slide views, all available independent E100 versions, all four negative outputs and unsupported materials. Repeat after catalog changes. Preserve existing defaults and badges. |
| Numeric correctness | Run ramps, out-of-range RGB, highlights, dark textures and saturated patches at zero, limits and mixed controls. Check finite output, monotonic tone, stable neutrals, range transitions, clipping counts and identity. |
| Rendering agreement | Compare five crops, detail, loupe, contact sheet, settled proof and export at matching scales. Compare reference, CPU and Metal on both platforms. Require exact same-backend native crops and replay. Retain existing test tolerances and investigate visible seams or hue shifts separately. |
| Interaction | Cover numeric entry, hover, touch, keyboard, orientation, gesture cancel, undo, switching frames mid-render, protected fields, proof restoration and failed batch updates. Verify the last requested proof wins. |
| Performance | Record warm and cold timing, peak memory and sustained batch export on named hardware. Use the [strategy targets](Film-Computer-Strategy.md#proposed-engineering-targets) of p95 visible response at most 100 ms, settled preview within 1 s with input in memory, settled p95 ΔE00 below 1 per SDR image and 45 MP fast TIFF within 2 s including decode and write. Report baseline and candidate together. |
| Photographer review | Compare Develop alone with Develop plus Scan on the portrait, sunset, foliage, silhouette, mixed light, bright fabric and saturated signage. Compare single-frame adjustment, manual sync and lighting groups on separate shoots. Record completion time, accepted prints, ties, rework, lost intent and exceptions. |
| Failure recovery | Exercise absent stock packs, changed originals, invalid sidecars, partial writes, permission loss and cancellation. No silent loss of edits, protected values, existing files or original data is acceptable. |

### Verification and handoff for each feature

- [x] Add regression cases beside the [slide tests](tests/test_slide_view.py), [paper tests](tests/test_papers.py), [preview comparisons](tests/test_preview_renderer.py), [Mac scale checks](tests/ScaleChecks.swift) and [iPad checks](native/iPad/Tests/PadChecks.swift). Run the relevant [Mac checks](README.md#reproduce-the-checks) and [iPad verification](native/iPad/README.md#verification), including the cross-platform renderer comparison after preparation. (`research.stock_versions check` 38/38 intact; 131 Python tests OK; `native/iPad/verify.py` 0.0 max error across all 33 stocks & Scan M1–M5; Mac `Bridge`, `StockLabChecks`, `ScaleChecks`, `ScanChecks` M1–M9 all passed; full iPad Simulator `PadChecks` 52/52 passed.)
- [x] Review the scoped diff and record results, performance deltas, remaining risks and the rollback point. Any silent replay change, protected edit loss or divergence between the approved proof and export blocks release. (Private rollback snapshot verified byte-for-byte at `.stock-archive/d7cf92b4cb23f032bc395d36f274c953ed0a18a2`; Dye study and Lighting-Groups study published under `research/`; physical validation and adaptive detail preservation remain deferred.)
- [x] Rebuild the Mac app, prepare and build Release for iPad, and install on the paired iPad when available. Check zoom, touch, comparison, export and reopen. Record intentional differences or unavailable and locked device checks in the [parity note](README.md#mac-and-ipad-parity) and delivery summary. (`Film Computer.app` rebuilt & signed; Release `FilmComputerPad.app` built, installed and launched on paired iPad Pro 11-inch M5; interactive physical touch/display checks noted as unverified in `README.md`.)
- [x] Follow the [project delivery instructions](AGENTS.md) for each completed feature, respecting the current worktree preference. Keep private data and generated builds out of commits. (All 10 milestones committed individually on isolated worktree branch `codex/negative-lab-pro-study`; not merged to `main` or pushed remotely per worktree instruction.)

**Definition of completion.** A photographer can finish the portrait, compare its output with an unchanged reference, carry chosen adjustments across a mixed roll, undo a mistake, deliver the picks and reproduce a chosen print on either device. Report the result of each study separately. A capability still under study must remain labeled as such.

## Implementation progress

Tracking work on isolated worktree branch `codex/negative-lab-pro-study` (base planning commit `d7cf92b`).

- [x] **Milestone 0 · Preserve the baseline**
  - **Completed:** Verified all 38 installed entries in `filmcomputer/stock_versions.json` and 12 independent E100 variant packs (`research.stock_versions check`). Saved private rollback snapshot at `.stock-archive/d7cf92b4cb23f032bc395d36f274c953ed0a18a2` and proved exact byte-for-byte SHA-256 rollback replay of `e100_lab_scan_acc.png`. Exported 20 private baseline `filmcomputer.photo.1` recipes and expected proofs under `.work/baseline/corpus/` covering E100/Provia Lab Scan & Lightbox, Independent E100 R17, Portra 400 (all 4 outputs, assisted/manual), CineStill 800T (Lab Timing & One-light + 85B), Aerocolor 125, Velvia 50, Gold 200, VirtualStock, legacy 81C/point-grain, and cropped RAW. Added automated regression guard [tests/test_scan_baseline.py](tests/test_scan_baseline.py).
  - **Evidence:** Mac Metal backend active; `p02.raf` (1160 px E100 Lab Scan) accelerated-vs-reference p95 ΔE00 = `0.0007`, Metal-vs-CPU p95 ΔE00 = `0.0`; cold preview `53.77 ms`, warm preview median `1.77 ms` (p95 `2.35 ms`); native 26 MP fast TIFF export `17.39 s`, peak RSS `1634.9 MiB`. Built Mac app (`native/build.sh`), passed `tests/Bridge.swift`, passed cross-platform Python/iPad C++ `native/iPad/verify.py` across all 33 stocks × 4 outputs (max error `1.07e-6`), and passed iPad Simulator `PadChecks` (`testMetalParity` max 1 LSB across 33 stocks, `testReferenceRAW` Mac recipe replay, `testSlideViewing`).
  - **Remaining issues:** 3 offline E100 chart-extraction tests (`test_e100_r9`, `test_e100_series`) require optional `.work/cameras/` + `pdfplumber` not present in the linked worktree; physical iPad hardware install deferred until milestone UI builds are ready.
- [x] **Milestone 1 · First complete edit**
  - **Completed:** Implemented the separately versioned pre-gamut post-development Scan pipeline across Python reference ([filmcomputer/scan.py](filmcomputer/scan.py), [filmcomputer/scan_render.py](filmcomputer/scan_render.py)), shared C++17 ([filmcomputer/ScanKernel.hpp](filmcomputer/ScanKernel.hpp), [filmcomputer/scan_kernel.cpp](filmcomputer/scan_kernel.cpp), [filmcomputer/ScanIndependent.hpp](filmcomputer/ScanIndependent.hpp), [native/iPad/Core/Scan.cpp](native/iPad/Core/Scan.cpp)), Mac Metal ([filmcomputer/preview.metal](filmcomputer/preview.metal)), iPad Metal ([native/iPad/Core/Preview.metal](native/iPad/Core/Preview.metal)), shared Swift model ([native/ScanModel.swift](native/ScanModel.swift)), Mac Scan workspace ([native/ScanStudio.swift](native/ScanStudio.swift)), iPad Scan workspace ([native/iPad/Sources/ScanDeck.swift](native/iPad/Sources/ScanDeck.swift)), and `filmcomputer.photo.2` recipes + CLI flags/replay across both platforms. Zero fingerprinted stock files modified; legacy v1 recipes and Lightbox/identity paths route directly to unmodified renderers.
  - **Evidence:** Python suite 44/44 OK (`test_scan.py`, `test_scan_baseline.py`, `test_preview_renderer.py`, `test_slide_view.py`, `test_papers.py`, `test_darkroom.py`); Mac app built & signed, `tests/Bridge.swift` & `tests/ScanChecks.swift` passed end-to-end (visual capture `.work/scan-m1-mac.png` inspected); Python ↔ iPad C++ `native/iPad/verify.py` passed with `0.0` max error across E100, Provia 100F, and Portra 400 Scan M1 + all 33 baseline stocks; iPad Simulator `PadChecks` passed 11/11 (`testScanMilestone1ParityAndRecipe`, `testMetalParity` max 1 LSB, `testSlideViewing`, + 8 regressions).
  - **Remaining issues:** Physical iPad Release deploy deferred until end-of-roadmap or consolidated milestone install (paired device remains available).
- [x] **Milestone 2 · Tone and clipping**
  - **Completed:** Exposed full Tone controls (`Scan exposure`, `Midtones`, `Contrast`, `Shadows`, `Highlights`), collapsible Advanced Tone (`Black clip` 0–20%, `White clip` 80–200%, `Blacks` 0–20%, `Whites` 80–100%, `Shadow roll-off` 0–100, `Highlight roll-off` 0–100), linked `Fade` & `Glow` macros resolving to explicit stored parameters, all 6 `ScanToneProfile` presets (`Linear`, `Soft`, `Lab Standard`, `Lab Hard`, `Cinematic Flat`, `Cinematic Rich`) with non-cumulative 0–100% strength blending from entry edit, live separate Input vs Output per-channel clipping telemetry (`filmcomputer/scan_tools.py`, `native/iPad/Core/Scan.cpp`), and Hold Clipping visual overlays on both Mac ([native/ScanStudio.swift](native/ScanStudio.swift)) and iPad ([native/iPad/Sources/ScanDeck.swift](native/iPad/Sources/ScanDeck.swift), [native/iPad/Sources/Photograph.swift](native/iPad/Sources/Photograph.swift)). Added `pow(0, alpha)` NaN guard on both Mac and iPad Metal contrast shoulders.
  - **Evidence:** Python suite 16/16 OK (`tests/test_scan_tone.py`, `test_scan.py`, `test_scan_baseline.py` — verified monotonicity over all extreme combinations, exact Midtones endpoints, exact 0.18 Contrast pivot, White clip merging vs Output Whites separation, >1.0 highlight headroom recovery, independent shadow/highlight adjustment, all 6 profiles, Fade/Glow, clipping stats & overlay, Metal/CPU/Reference parity); Mac build + `tests/ScanChecks.swift` passed and `.work/scan-m2-mac.png` visually inspected (top-bar crowding caught & fixed); Python ↔ iPad C++ `native/iPad/verify.py` passed with `0.0` max error across combined M2 Tone and `cinematic_rich@75%` + clipping stats/overlay parity; iPad Simulator `PadChecks` passed 3/3 (`testScanMilestone2ToneAndClipping`, `testScanMilestone1ParityAndRecipe`, `testMetalParity` ≤ 1 LSB).
  - **Remaining issues:** None blocking Milestone 3.
- [x] **Milestone 3 · Slide color**
  - **Completed:** Implemented global Scan Warmth (`±0.60`, Cool↔Warm) & Tint (`±0.45`, Green↔Magenta), Saturation (`0–200%`), pre-scan Neutral Sampling (Current/Half/Full with dark/clipped/tiny rejection & limit clamping), on-request Suggested Balance (Original/Neutral/Warmer/Cooler proofs with mixed-light/sunset/neon withholding), Three-Way Color by Tone (Shadows/Midtones/Highlights with continuous sum-to-one weights, draggable `shadow_end`/`highlight_start`/`feather`, live tonal Mask preview, and linked `R–C / G–M / B–Y` readouts), 4 Scanner Color Treatments (`Original`, `Clean Neutrals`, `Warm Portrait`, `Vivid Color`) with independent 0–100% strength blending, and full pre-gamut Scan support across all 5 reversal stocks (`E100`, `Provia 100F`, `Velvia 100`, `Kodachrome 64`, `Velvia 50`), virtual Stock Lab slides, point/area/stock grain versions, and all 6 Independent E100 v2 `.fcv` variants on Mac and iPad.
  - **Evidence:** Python suite 22/22 OK (`tests/test_scan_color.py`, `test_scan_tone.py`, `test_scan.py`, `test_scan_baseline.py`, including all 6 Independent E100 variants with 1:1 native crop parity); Mac app built & signed, `tests/ScanChecks.swift` passed and `.work/scan-m3-mac.png` visually inspected cleanly; Python ↔ iPad C++ `native/iPad/verify.py` passed with `0.0` max error across all 5 reversal stocks + `negative` plus exact `sample_neutral`, `suggest_balance`, and `tonal_mask` parity; iPad Simulator `PadChecks` passed 3/3 (`testScanMilestone3SlideColor`, `testScanMilestone2ToneAndClipping`, `testScanMilestone1ParityAndRecipe`).
  - **Remaining issues:** None blocking Milestone 4.
- [x] **Milestone 4 · Negative outputs and dye study**
  - **Completed:** Implemented synchronized 4-output negative comparison grid (**Endura**, **Crystal Archive**, **Kodak 2383**, **Lab Scan M**) with frozen original, anchor, stock version, developed film, grain seed, crop, Lab Tech totals and locks across all 4 tiles, `Same settings` vs `Saved finishes` toggle, `Full frame` vs `Linked detail` zoom, stock-native/active/finished/Paper-EV indicators, per-output finish recovery on switching away and back, single-step Apply holding proofed totals, and a separate undoable **Re-evaluate Lab Tech** action on both Mac ([native/ScanStudio.swift](native/ScanStudio.swift), [native/Engine.swift](native/Engine.swift)) and iPad ([native/iPad/Sources/ScanDeck.swift](native/iPad/Sources/ScanDeck.swift), [native/iPad/Sources/Darkroom.swift](native/iPad/Sources/Darkroom.swift), [native/iPad/Sources/Session.swift](native/iPad/Sources/Session.swift)). Added Experimental Stock Lab **Dye study** linked controls (`Dye saturation`, `Purity`, `Overlap`) inside shared [native/StockLab.swift](native/StockLab.swift) displaying resolved layer deltas with exact zero/parent restoration, and published the quantitative study in [research/Dye-Controls-Study.md](research/Dye-Controls-Study.md).
  - **Evidence:** Python suite 10/10 OK (`tests/test_scan_negatives_and_dye.py`, `test_papers.py` — including virtual negatives, CineStill 800T Lab Timing & One-light + 85B, Lab Scan M single-pass, crop & locks); Mac build + `tests/StockLabChecks.swift` + `tests/ScanChecks.swift` passed; Python ↔ iPad C++ `native/iPad/verify.py` passed (`0.0` error on Portra 400 × 4 outputs, `<= 3.22e-6` on CineStill 800T timed/one-light × 4 outputs); iPad Simulator `PadChecks` passed 6/6 (`testScanMilestone4NegativeOutputsAndDye`, `testScanMilestone1..3`, `testStockLabReplay`, `testCrystalArchivePaper`). Dye study decision: uncompensated dye-band edits caused `3.8–19.9 ΔE00` gray-axis drift across the 4 outputs vs `0.40–2.12 ΔE00` for Scan saturation, so Dye controls remain strictly **Experimental** on virtual copies only with all 38 stock register hashes untouched.
  - **Remaining issues:** Any future promoted gray-balanced dye control requires a separately versioned dye transform and pinned private visual log run.
- [x] **Milestone 5 · Detail and scopes**
  - **Completed:** Exposed native-scale manual scanner detail controls (`Edge sharpening` amount/native-pixel radius/threshold, `Grain smoothing`, `Chroma smoothing`, plus editable `Off`, `Gentle`, `Crisp` presets) with zero-default bypass and full-frame optical+detail neighbor padding on both Mac ([filmcomputer/scan_render.py](filmcomputer/scan_render.py), [filmcomputer/ScanKernel.hpp](filmcomputer/ScanKernel.hpp), [filmcomputer/__main__.py](filmcomputer/__main__.py)) and iPad ([native/iPad/Core/Scan.cpp](native/iPad/Core/Scan.cpp), [native/iPad/Core/Preview.mm](native/iPad/Core/Preview.mm), [native/iPad/Sources/Darkroom.swift](native/iPad/Sources/Darkroom.swift)), preserving simulated grain generation, format and seed verbatim. Implemented labeled observation-only darkroom scopes ([filmcomputer/scan_tools.py](filmcomputer/scan_tools.py), [native/iPad/Core/Scan.cpp](native/iPad/Core/Scan.cpp), shared [native/ScanScopes.swift](native/ScanScopes.swift)) — RGB/Luma/Input histogram & clipping telemetry, scan adjustment tone curve, luma waveform, RGB parade, and vectorscope with shadow/midtone/highlight color-by-brightness casts — plus movable native-detail loupe (`Preview` vs `1:1 Native` resolution badges, persistent position) and neutral `Dark | Mid-gray | Light` surround switcher inside both Mac ([native/ScanStudio.swift](native/ScanStudio.swift)) and iPad ([native/iPad/Sources/ScanDeck.swift](native/iPad/Sources/ScanDeck.swift)) `Detail` and `Inspect` tabs.
  - **Evidence:** `research.stock_versions check` passed (38/38 hashes untouched); Python suite 29/29 OK (`tests/test_scan_detail_and_scopes.py` + M0–M4 regressions — verified edge-halo/grain/chroma behavior, zero-bypass bit identity, full-frame vs native-crop 0-seam edge agreement across all four crop boundaries, L→R waveform ramp and neutral step-chart centered vectorscope); Mac app built & signed, `tests/ScanChecks.swift` passed and `.work/scan-m5-mac.png` visually inspected (caught and fixed narrow-panel scope tab label wrapping in `ScanScopes.swift`); Python ↔ iPad C++ `native/iPad/verify.py` passed with `0.0` max error across all 6 stocks for Manual Detail and `0.0` padded tile-vs-full-frame error plus exact `pad_scan_scopes` parity; iPad Simulator `PadChecks` passed 5/5 (`testScanMilestone1ParityAndRecipe` through `testScanMilestone5DetailAndScopes`, verifying 0-LSB crop-edge parity across standard stocks and `.fcv` variants and export invariance across surround/loupe/scope toggles).
  - **Remaining issues:** Adaptive/camera-dependent detail preservation remains intentionally deferred under Nice to have.
- [x] **Milestone 6 · History and presets**
  - **Completed:** Implemented shared persistent per-frame drag-coalesced edit history, local Named Proofs with frozen `Edit` + Lab Tech decision and missing-original/stock/variant availability diagnostics ([native/ScanHistory.swift](native/ScanHistory.swift)), Pin & Compare (`Side by side`, `Stacked`, `Wipe` with linked zoom/pan and independent view toggle for other frames/compositions) that never overwrites pinned references or active exports, and strictly validated portable `filmcomputer.preset.1` Finish Presets ([filmcomputer/scan_presets.py](filmcomputer/scan_presets.py), [native/ScanPresets.swift](native/ScanPresets.swift)) with included vs untouched field previews, non-cumulative 0–100% strength blending from entry edit, explicit opt-in categorical output choice, Modified tracking (`Reload`/`Update`/`Save As`/`Rename`/`Delete`), `.fcpreset.json` import/export rejecting source-bound keys & unsupported versions, duplicate-name conflict copy, and opt-in reversible personal default restricted to future fresh scans across Mac ([native/Engine.swift](native/Engine.swift), [native/ProofHistoryViews.swift](native/ProofHistoryViews.swift), [native/ScanStudio.swift](native/ScanStudio.swift), [native/Workspace.swift](native/Workspace.swift)) and iPad ([native/iPad/Sources/ProofsAndPresets.swift](native/iPad/Sources/ProofsAndPresets.swift), [native/iPad/Sources/Session.swift](native/iPad/Sources/Session.swift), [native/iPad/Sources/Library.swift](native/iPad/Sources/Library.swift), [native/iPad/Sources/Studio.swift](native/iPad/Sources/Studio.swift), [native/iPad/Sources/ScanDeck.swift](native/iPad/Sources/ScanDeck.swift)).
  - **Evidence:** `research.stock_versions check` passed (38/38 hashes untouched); Python suite 32/32 OK (`tests/test_scan_presets_and_history.py` + M0–M5 regressions — verified tone-only non-cumulative 50% strength leaving color/detail untouched, strict rejection of future schemas, source-bound keys, OOB/inverted bounds, conflict rename, and bit-identical CLI v2 replay after preset deletion); Mac app built & signed, `tests/ScanChecks.swift` M1–M6 passed end-to-end (including simulated restart recovery, undo after restore returning intervening edit, and visual inspection of `.work/scan-m6-mac.png`); iPad `prepare.sh` + Simulator `PadChecks` passed 3/3 (`testScanMilestone6HistoryProofsAndPresets`, `testScanMilestone5DetailAndScopes`, `testScanMilestone1ParityAndRecipe`, 0 failures, 0 warnings; caught and fixed Swift/ObjC `NSNumber(value: 0) is Bool` bridge bug in `ScanPresets.swift`).
  - **Remaining issues:** None blocking Milestone 7.
- [x] **Milestone 7 · Contact sheet and sync**
  - **Completed:** Implemented shared batch transfer, protection mask, revision recheck, and single-step group undo/redo engine ([native/ScanBatch.swift](native/ScanBatch.swift), Python parity mirror [filmcomputer/scan_batch.py](filmcomputer/scan_batch.py)) across Mac ([native/MacBatch.swift](native/MacBatch.swift), [native/Gallery.swift](native/Gallery.swift), [native/MacLibrary.swift](native/MacLibrary.swift), [native/Engine.swift](native/Engine.swift)) and iPad ([native/iPad/Sources/BatchSync.swift](native/iPad/Sources/BatchSync.swift), [native/iPad/Sources/LibraryBrowser.swift](native/iPad/Sources/LibraryBrowser.swift), [native/iPad/Sources/Library.swift](native/iPad/Sources/Library.swift), [native/iPad/Sources/ContactImage.swift](native/iPad/Sources/ContactImage.swift), [native/iPad/Sources/Session.swift](native/iPad/Sources/Session.swift)). Extended both contact sheets with a marked Primary frame (arrow/touch navigation preserving selection), optional pinned frozen reference, eligible target count, press-and-hold **Bypass** across neighboring cards, Copy/Paste checked groups or individual fields, Sync selected settings, relative Adjust selection with requested-vs-effective clamped diagnostics, Match reference finish (explicit opt-in for categorical output; cross-family slide↔negative blocked), default protections (custom/override stocks, locks, Preserve/Silhouette intent, source-bound exposure/Lab Tech/crop/seed/flags/roll membership) plus per-frame & per-group protection toggles, frozen-revision pre-apply recheck, per-frame exclusion, atomic rollback, and single-step group Undo/Redo preserving newer unrelated edits.
  - **Evidence:** `research.stock_versions check` passed (38/38 hashes untouched); Python suite 34/34 OK (`tests/test_scan_batch.py` + M0–M6 regressions); Mac app built & signed, `tests/ScanChecks.swift` M1–M7 passed the full 12-frame mixed-roll acceptance scenario (daylight, tungsten/indoor, protected sunset/silhouette/preserve/custom stock/locked edit, Match + Nudge + clamp + Group Undo/Redo + independent export after roll removal) and `.work/scan-m7-mac.png` visually inspected cleanly; iPad `prepare.sh` + Simulator `PadChecks` passed 4/4 (`testScanMilestone7ContactSheetAndSync`, `testScanMilestone6HistoryProofsAndPresets`, `testContactCache`, `testLibraryRoundTrip`, 0 failures, 0 warnings).
  - **Remaining issues:** None blocking Milestone 8.
- [x] **Milestone 8 · Lighting groups**
  - **Completed:** Implemented opt-in Roll Analysis by Lighting Group reusing existing scene evidence (`filmcomputer/scene.py`, iPad `Core/Scene.hpp`) and pre-scan cast analysis (`scan_tools.suggest_balance`, `pad_scan_suggest_balance`) across Python ([filmcomputer/lighting_groups.py](filmcomputer/lighting_groups.py), [filmcomputer/worker.py](filmcomputer/worker.py)), shared Swift ([native/ScanLightingGroups.swift](native/ScanLightingGroups.swift)), Mac ([native/MacLightingGroups.swift](native/MacLightingGroups.swift), [native/Gallery.swift](native/Gallery.swift)), and iPad ([native/iPad/Core/Scene.hpp](native/iPad/Core/Scene.hpp), [native/iPad/Core/Scan.cpp](native/iPad/Core/Scan.cpp), [native/iPad/Core/Bridge.h](native/iPad/Core/Bridge.h), [native/iPad/Sources/Darkroom.swift](native/iPad/Sources/Darkroom.swift), [native/iPad/Sources/LightingGroups.swift](native/iPad/Sources/LightingGroups.swift), [native/iPad/Sources/LibraryBrowser.swift](native/iPad/Sources/LibraryBrowser.swift)). Supports **This frame**, **Reference frame**, and **Lighting group** sources; clusters strictly by lighting evidence and compatible output (never roll stock); detects sudden scene changes, mixed light, insufficient neutrals, different outputs, clipped samples, locks, and protected intents; offers manual Split, Merge, Exclude, adjustable Strength (`0–100%`), optional bounded per-frame refinement, and transparent `Apply` / `Hold` / `Abstain` badges; commits resolved per-frame `warmth` & `tint` via single-step undoable batch apply keeping exposure, density, and Lab Tech local. Published empirical study in [research/Lighting-Groups-Study.md](research/Lighting-Groups-Study.md).
  - **Evidence:** `research.stock_versions check` passed (38/38 hashes untouched); Python suite 37/37 OK (`tests/test_scan_lighting_groups.py` + M0–M7 regressions); empirical study on 12 heterogeneous public RAWs produced `10 Abstain + 2 Hold` (0 aggressive overrides) and cut repeated-subject warmth jitter from `0.0336` to `0.0000` (shared) / `0.0118` (`-65%` with bounded refinement) while abstaining on sunset & mixed window/lamp frames; Mac app built & signed, `tests/ScanChecks.swift` M1–M8 passed and `.work/scan-m8-mac.png` visually inspected cleanly; iPad `prepare.sh` + Simulator `PadChecks` passed 2/2 (`testScanMilestone8LightingGroups`, `testScanMilestone7ContactSheetAndSync`, 0 failures, 0 warnings).
  - **Remaining issues:** Automatic roll-wide changes remain intentionally disabled; lighting groups stay strictly opt-in.
- [x] **Milestone 9 · Batch export**
  - **Completed:** Implemented multi-frame atomic Batch Export, safe naming, recipe delivery, and failure recovery across Python ([filmcomputer/batch_export.py](filmcomputer/batch_export.py), [filmcomputer/worker.py](filmcomputer/worker.py)), shared Swift ([native/ScanBatchExport.swift](native/ScanBatchExport.swift)), Mac ([native/MacBatchExport.swift](native/MacBatchExport.swift), [native/Gallery.swift](native/Gallery.swift), [native/Workspace.swift](native/Workspace.swift), [native/Engine.swift](native/Engine.swift)), and iPad ([native/iPad/Sources/BatchExport.swift](native/iPad/Sources/BatchExport.swift), [native/iPad/Sources/Output.swift](native/iPad/Sources/Output.swift), [native/iPad/Sources/Studio.swift](native/iPad/Sources/Studio.swift), [native/iPad/Sources/LibraryBrowser.swift](native/iPad/Sources/LibraryBrowser.swift), [native/iPad/Sources/Session.swift](native/iPad/Sources/Session.swift)). Covers all 5 scopes (`Current`, `Named proof`, `Selection`, `Picks`, `Roll`), native-size sRGB JPEG / 16-bit PNG / 16-bit TIFF (Mac Fast/Reference, iPad Files folder + Share sheet), paired `-unadjusted` (v1) + `-finished` (v2) proofs, disabling `.film.json` sidecars for images-only export, Repeat last export setup (without reusing source or overwriting destination), sanitized component naming (`{roll}`, `{frame}`, `{stock}`, `{output}`, `{proof}`, `{source}`), joint image+sidecar+intra-batch collision handling (`Numbered copy` / `Skip`) with original-file overwrite protection, frozen queue snapshots & expected SHA-256 identity at queue time, bounded concurrency on iPad, atomic `.fc-tmp-*` render → validation → publish, clean cancellation preserving completed pairs and removing incomplete temp files, per-frame failure classification (`Missing original`, `Unavailable stock pack`, `Original file changed`, `Disk full`, `Folder permission lost`, `Export failed`), and per-item relink + Retry Unfinished.
  - **Evidence:** `research.stock_versions check` passed (38/38 hashes untouched); Python suite 40/40 OK (`tests/test_scan_batch_export.py` + M0–M8 regressions — including CLI SHA-256 replay of every exported sidecar against its exact original); Mac app built & signed, `tests/ScanChecks.swift` M1–M9 passed the exact 5-item acceptance test (two same-named originals, missing reference, cropped frame, Named Proof, post-queue edit freeze, mid-batch cancel + zero leftover temps, retry unfinished only, recipes-off images-only) and polished `.work/scan-m9-mac.png` visually inspected cleanly; iPad `prepare.sh` + Simulator `PadChecks` passed 2/2 (`testScanMilestone9BatchExportAndRecovery`, `testScanMilestone8LightingGroups`, 0 failures, 0 warnings).
  - **Remaining issues:** None blocking final end-to-end parity & Release verification.
