# Film Computer design review

15 December 2026 · Architecture and product assessment

**Scope.** The Film Computer develops existing photographs. A photographer opens a photo, selects a stock, reviews the automatic balance, adjusts the result and exports a finished image. Every decision stays editable alongside the original.

**Recommendation.** Prototype one stock from import through export. Keep the separation between scene analysis and rendering. Define the stock's positive image, then test whether the automatic balance helps across a collection of real photographs. This is an architecture review. No sample renders or performance measurements were available.

## What already exists

| Area | Published precedent | What would distinguish this product |
|---|---|---|
| Film rendering | [Spektrafilm](https://github.com/andreavolpato/spektrafilm) and [vkdt](https://jo.dreggn.org/vkdt/src/pipe/modules/filmsim/readme.html) model multiple stages of film formation for photographs. | Demonstrate distinctive, convincing color across a range of exposures while keeping interactive editing responsive. |
| Assisted editing | [Exposure](https://www.microsoft.com/en-us/research/wp-content/uploads/2018/01/Exposure.pdf) predicts interpretable photographic edits. | Show that photographers accept more results without manual corrections and retain control over deliberate lighting. |

The market categories overlap. A spectral reference can generate a fast approximation. A learned controller can drive a conventional renderer. [OpenColorIO](https://opencolorio.readthedocs.io/en/stable/guides/using_ocio/using_ocio.html) shows how a log shaper feeds a 3D LUT from scene-linear data. Clipping and banding depend on the chosen domain, sampling, interpolation and precision. Keep a well-built LUT as a competitive baseline and a possible implementation detail.

## 1. Decide what the stock represents

For the first color negative, pick one reference finish. For example, specify a negative, development process, paper, print balance and viewing condition. For a scan, specify the scanner and inversion settings. For an original digital stock, define the intended response using approved reference images and exposure brackets. A film name alone leaves the final color unspecified.

**The missing step is the positive image.** A negative's characteristic curve maps log exposure to density. At a wavelength, transmittance is `T(λ) = 10^−D(λ)`. Increasing negative exposure generally increases density, so less light reaches the paper. Paper response or scanner inversion produces the positive. A display transform cannot infer this step from three dye values. See [Kodak's sensitometry guide](https://www.kodak.com/content/products-brochures/Film/kodak-essential-reference-guide-for-filmmakers.pdf#page=51) and [film scanner measurements](https://link.springer.com/article/10.1007/s11760-025-04569-8).

Two coherent implementations are available.

| Approach | Output of the film stage | What follows |
|---|---|---|
| Original digital stock, recommended for the first prototype | Positive scene-referred RGB in a documented space. Fit the look and the selected display transform together against the approved finish. | A single scene-to-display transform, with the required input conversion. |
| Physical negative and finish | Developed dye densities → transmittance → virtual print or calibrated scan and inversion → positive colorimetry with defined viewing conditions. | Adapt the rendered appearance to the target display. Check for a second contrast curve or shoulder. |

These paths can share an offline reference. Fit the interactive approximation against it and test on held-out scenes. Reversal film and silver black-and-white need distinct response models if physical fidelity is claimed.

**Give the photographer two distinct exposure controls.** The source file already records the scene. Virtual film exposure changes where it falls on the stock’s response curves. Print or scan brightness changes the finish. Try adding one stop of film exposure, then match the original midgray with print brightness. Look at the differences in highlights, shadows and color. This shows what a second control can offer.

## 2. Define what the Lab Tech can change

Analyze the source once and save the recommendation with the photo. Keep three pieces of state separate.

| State | Belongs to | Example |
|---|---|---|
| Technical balance | Source photo | Exposure estimate, illuminant, confidence, clipping statistics |
| Film recipe | Reusable look | Stock, development, print finish, halation and grain |
| Manual edits | Photographer’s decisions for this photo | Exposure offset, warmth, locked white balance, crop |

Changing stock should preserve the saved balance and manual edits. Applying that same stock to another photo should use the new photo’s own balance. If a stock needs a different nominal exposure, define that calibration in its profile. This keeps the comparison meaningful and avoids running the model again.

- **Input color.** Derive a proxy from calibrated camera values and metadata. Estimate the illuminant and make the camera profile and white balance agree. Apply the correction once. If the input transform already balances the image, label later adjustments as creative trims. [ACES input transforms](https://docs.acescentral.com/system-components/input-transforms/) include white balancing. Test exposure scaling on unclipped inputs, especially for polynomial corrections.
- **Authority.** Return an exposure offset in stops, an illuminant estimate or residual white-balance gains with a defined convention, and confidence. Gain is `2^EV`. Use shadow, subject and highlight measurements to choose that gain. Independent placement of all three requires a nonlinear curve. If added, expose it as a separate control with a limited range.
- **Evidence.** Supplement the 256 × 256 proxy with per-channel saturation counts, robust percentiles, noise estimates, and available source metadata. Preserve absolute exposure information through proxy normalization. A small bright sign can vanish during downsampling.
- **Intent.** Preserve believable warmth and allow the user to keep the original balance. A single white balance is a compromise in [mixed illumination](https://openaccess.thecvf.com/content/WACV2022/papers/Afifi_Auto_White-Balance_Correction_for_Mixed-Illuminant_Scenes_WACV_2022_paper.pdf). [Camera metamerism](https://openaccess.thecvf.com/content_cvpr_2016_workshops/w16/papers/Prasad_Strategies_for_Resolving_CVPR_2016_paper.pdf) is a separate limit. Gamut compression can contain ugly output colors but cannot recover distinctions lost at capture.
- **Overrides.** Apply −1 EV and a deliberate warm offset. Switch stocks, reopen the document and export. Check that neither automatic analysis nor a late background result cancels the edits.

Start with camera metadata and robust statistics. Train only after collecting examples where this baseline fails. Collect photographer corrections and intentional no-change examples. Hold out entire shoots so adjacent frames cannot leak into evaluation.

## 3. Make the preview predict the export

**Start with the RAW/DNG path in the proposal.** Decode according to file metadata. A mosaic RAW needs demosaicing, while [Apple ProRAW](https://developer.apple.com/videos/play/wwdc2021/10160/) can already contain demosaiced, fused data. Verify which corrections the decoder has applied before adding a second white balance or tone curve.

**If rendered photos are supported**, honor the embedded profile and transfer function. A typical JPEG or HEIC may already contain highlight compression, sharpening and local contrast. Converting its encoded RGB to linear light cannot restore clipped highlights or establish the original scene exposure. Give these files their own input treatment and test them separately.

Use one rendering pipeline for interactive work and export. Cache a reduced-resolution working image for stock switching and slider changes. Re-render from the original at full resolution for export, using the saved parameters. At 100% zoom, render a full-resolution region so the user can judge grain and edge effects. When tiling, include neighboring pixels for blur and use image coordinates for grain so tile boundaries stay invisible.

| Step | Implementation guidance |
|---|---|
| Prepare inputs | Preserve native sensor precision through black subtraction and normalization. Handle clipped channels and sensor noise explicitly. Demosaicing reads neighbors. Validate the working space, white point and exposure reference for each input path. |
| Compute spatial effects | Use a reduced-resolution light buffer for optics. Separate lens scatter from layer-dependent halation. Validate bright edges, constant fields and radius at multiple output sizes. A thresholded red blur is a visual approximation. |
| Render | Fuse adjacent pixel operations where profiling supports it. Account for blur and any spatial development effects before fusion. Define valid film-layer exposures for negative RGB components and zero before taking logarithms. Keep a float32 reference. Compare half-float storage and mixed arithmetic against it on gradients and saturated edges. |
| Add texture | Tie grain to virtual film coordinates and resolution. Check noise power, channel correlation and grain size across crops and resizes. A generic midtone bell curve is an artistic starting point. |
| Deliver | Specify primaries, white point, transfer function, image metadata and, for HDR, reference white and peak luminance. [ACES 2](https://docs.acescentral.com/system-components/output-transforms/technical-details/rendering-overview/) uses a simplified Hellwig 2022 model and accepts ACES2065-1. Its complete output transform includes [display encoding](https://docs.acescentral.com/system-components/output-transforms/technical-details/display-encoding/). Encode only once. |

**Budget for photo size.** One 48-megapixel RGBA16F working image occupies about 384 MB before temporary buffers. Profile peak memory and export time on large files. Run high-quality spatial effects during export and measure the visible error of any faster preview approximation. Separate time to first preview from time spent waiting for automatic balance.

**Reproducibility.** Save the source reference, decoder and profile versions, resolved controls, stock and finish versions, renderer version, grain and dither seeds, crop, scale and output target. Keep shared style settings separate from shot-specific corrections. Guarantee repeatability for a fixed configuration and specify a tested numerical tolerance across backends.

**Licensing.** The [OpenDRT reference implementation](https://github.com/jedypod/open-display-transform/blob/main/display-transforms/opendrt/OpenDRT.dctl) lists GPLv3. Review the exact implementation, profiles and data rights separately before selecting dependencies for distribution.

## 4. Prototype tests and decisions

These are proposed experiments. Use one fixed output target and matched crops. Keep grain off during color measurements and repeat visual comparisons with grain on.

| Question | Experiment | Decision |
|---|---|---|
| Does the renderer earn its complexity? | Photograph a gray ramp, color chart, varied skin tones, foliage, neon and speculars over a −3 to +3 stop bracket. Compare the reference finish, a well-sampled log-shaper LUT and the hybrid under identical edits. Include held-out scenes. | Inspect neutral tracking, clipping, hue changes and blind preference. Keep extra math where it improves visible results or creative control. |
| Does the preview predict the export? | Downsample the full-resolution export to the preview size using the same output profile. Compare subject brightness, highlight transitions and color. At 100% zoom inspect grain, halos and tile boundaries. | Resolve visible shifts before adding stocks. Test the same photo after reopening its recipe. |
| Does the assistant help? | Compare as-shot balance, a metadata and histogram baseline, and the model with the same stock. Include silhouettes, candlelight, mixed LEDs, snow and night scenes. | Track unchanged picks, magnitude of manual corrections and severe misses. Check whether the assistant preserves deliberate lighting. |
| Does the workflow feel immediate? | Open large originals, change stock repeatedly, drag exposure, zoom to 100% and export. Test both cold and cached loads. | Report time to first usable preview, 95th percentile edit latency, peak memory and full-resolution export time separately. |

**First milestone.** Open an existing photo, apply one stock, compare automatic balance with the original, adjust film exposure and print brightness independently, then save, reopen and export the same result. Evaluate that workflow on a varied set of photos before expanding the stock library.
