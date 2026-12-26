# From light to print

Open [index.html](index.html) in a current browser. Keep this directory together. The tour loads its own textures, runs offline and never reads the photo library.

Drag the film to turn it. Choose a chapter or scrub the timeline. Space toggles playback and the arrow keys step between chapters when a slider is not focused. Sound is optional. With reduced motion enabled, press Play to start.

## Spectral exposure

[Open the study](../../output/Film-Computer-Study.html). Watch the orange door of the car. It stays dark in the blue record, then stands out in the red record. Drag the scale to 540 nm to see what each layer has received so far. Use the arrow keys for 5 nm steps. Play continues the sweep. Reduced motion opens on the complete exposure, paused.

Each percentage compares the total exposure across one layer with its own total under the full spectrum. Select a point on the source photograph to compare that location across the three records. The spot meter reads stops relative to a model exposure of 0.18. Drag or use the arrow keys to move the spot. Select the same point again or press Escape to return to the whole frame.

The study reconstructs a spectrum at every image pixel using Film Computer’s prior 0 under D55 daylight. From 380 nm through the chosen cutoff it sums the power at each 5 nm sample times the record’s sensitivity, normalized to unfiltered D55 white. During playback, intermediate values include part of the next sample. The calculation sums at the vertices of the spectral reconstruction mesh before interpolating at each pixel. The [tests](verify.cjs) compare this optimization with direct sums for all 81 samples, fractional steps and three records.

The sweep reveals terms of a calculation. The reconstructed spectra are estimates. The visible positive images, slight toning and expanded layer spacing illustrate the otherwise invisible latent image. All three records share one display curve. Opacity follows the square root of each pixel’s fraction of its full exposure. A single perforated support carries the Film Computer 400 edge print. The fixed camera, lighting and empty layers come from [a Blender Cycles scene](study_model.py). The viewer uses the projected corners from that scene to place the live records. The underlying Portra 400 profile, credits and license are the same as in [Spectral film](#spectral-film).

Build and verify from the repository root with Bash, Node.js and the [Film Computer environment](../../README.md#installation-boundary).

```bash
source env.sh
"$PY" experiments/light-path/optics.py
"$PY" experiments/light-path/study.py
open output/Film-Computer-Study.html
```

To regenerate the studio plate and projection together, use Blender 5.3 and the WebP encoder. The viewer uses the checked-in pair by default.

```bash
blender -b --factory-startup --python-exit-code 1 -P experiments/light-path/study_model.py -- output/study 4000 80
cwebp -q 94 -m 6 output/study/section.png -o experiments/light-path/section.webp
cp output/study/section.json experiments/light-path/
```

## Inside a silver halide crystal

[Open the 36-second film](../../output/Film-Computer-Halide.html). Tap to pause or resume. Drag to turn the crystal or focus it and use the arrow keys. The magnifier switches between the grain and its lattice. While paused, it jumps straight to the final silver cluster. Escape resets the camera. Reduced motion starts paused.

Try **640 nm** on the blue layer, then switch to the red layer and press Play. The spectrum strip holds your chosen wavelength across all three layers. **Auto** restores the three example wavelengths of 450, 540 and 640 nm.

Build the offline viewer in Bash from the repository root with the [Film Computer environment and profiles](../../README.md#installation-boundary).

```bash
source env.sh
"$PY" experiments/light-path/halide.py
open output/Film-Computer-Halide.html
```

The slider samples Film Computer’s Portra 400 sensitivity curves every 5 nm from 380 to 780 nm. The percentage compares the selected layer’s response to its own peak at equal incident power. The curves overlap. They describe a whole record and cannot predict the fate of an individual photon. Below 1% the film shows a weak response and omits the cluster for clarity. This display choice has no effect on the renderer. The profile credits and license in [Spectral film](#spectral-film) apply here too.

The close-up illustrates one route to a latent image. In the blue layer, [silver bromide can absorb blue light directly](https://www.kodak.com/content/products-brochures/Film/Motion-Picture-Color-Theory-Workbook.pdf#page=47). The green and red shots show a [sensitizing dye transferring an electron](https://www.degruyterbrill.com/document/doi/10.1351/pac200173030455/html) into the grain. In the lattice, the cool spheres represent silver ions and the amber ones bromide ions. A trapped electron and a silver ion form a silver atom. Repeated exposures can build a [latent silver cluster](https://www.tandfonline.com/doi/abs/10.1080/00018738800101399). The four atoms, distances, timing and colors are illustrative. Film Computer models the spectral response at the layer level.

The interactive camera casts rays through a six-sided tabular grain against an original Blender Cycles rendering of crystals in gelatin. To inspect the facets, ions and silver cluster as separate objects, build the optional [3D cutaway](../../output/Film-Computer-Halide.glb) with Blender.

```bash
blender -b --factory-startup -P experiments/light-path/crystal_model.py -- output/Film-Computer-Halide.glb
```

## Through the emulsion

[Open the built film](../../output/Film-Computer-Cinema.html) for a silent 32-second loop. Drag horizontally to turn the film or upward to look down through the perforations. Tap to pause or resume. The arrow keys turn the focused model. Escape restores the shot. Reduced motion starts paused and skips moving light sweeps.

Select **Emulsion** to watch a band of light cross the sky and sweep back over the car. The blue, green and red layers stay apart as their images form. Compare the car doors across the three layers. To see how one wavelength contributes, select it on the spectrum strip and press **Play**. **All** restores the full beam at the same position. Reduced motion opens on the completed exposure.

Select **Print** to see the picture appear on paper. Choose **Paint** and drag or use the arrow keys to reveal it by hand. **Clear** gives you fresh paper. **Play** fills in the rest. Escape shows the finished print.

Pick a wavelength on the spectrum strip or move the focused slider in 5 nm steps. **All** restores the whole spectrum. Tap the thumbnail to sample the sea, car paint or sky. In **Negative**, the readout is the fraction of that wavelength transmitted through all three dyes and the film base.

Build from the repository root in Bash with Node.js and the [Film Computer environment and profiles](../../README.md#installation-boundary).

```bash
source env.sh
"$PY" experiments/light-path/cinema.py
open output/Film-Computer-Cinema.html
```

The build also produces two portable glTF 2.0 models in `output/`. [Cinema-Portra.glb](../../output/Cinema-Portra.glb) contains the blue, green and red records. [Cinema-Portra-Dyes.glb](../../output/Cinema-Portra-Dyes.glb) contains the developed yellow, magenta and cyan records. Each file has four individually selectable curved solids including the base, with 16 rounded perforations per solid. The generator checks winding, edge pairs, topology and UV bounds. The materials are illustrative. Open either file in a glTF viewer or import it into Blender.

The interactive strip and both 3D models carry the **Film Computer 400** edge print. The name is for the tour. The underlying Portra 400 and Endura profiles, original export filenames and existing recipes are unchanged.

The interactive renderer casts camera rays at curved surfaces directly. The models export one frame at a 38 mm pitch. Both use the same curvature, perforation geometry and record textures. The tour repeats the strip across the field of view and adjusts separation for readability. Layer spacing, thickness, beam colors, brightness and transit speed are exaggerated.

- **Light** uses the reconstructed D55 spectrum at each selected source pixel with Film Computer’s prior 0. A sensitivity curve describes what a record captures. The glow shows that record’s contribution and the beam fades schematically. Below 0.1% of the largest contribution in the sample the label reads “Minimal response.”
- **Emulsion** projects 81 bands through the stack. Each surface uses its own full-spectrum exposure map from `records.webp`. The violet and blue rays fade first, followed by green, leaving mostly red at the bottom. The moving light, grain and reveal share coordinates on each sheet, so a turn of the camera preserves the image. The color, absorption along the paths and stroke timing illustrate the otherwise invisible latent image. Selecting a wavelength scales the brightness of each map by the square root of that layer’s relative contribution at the sample point. The full-frame maps stay fixed.
- **Negative** multiplies each band of balanced enlarger light by the individual dye factors and the orange base transmission. The percentage comes from that product of transmission factors before display tone mapping. The strongest absorbing dye gives the shot its label.
- **Print** reveals the [0 EV reference](#reference-images-for-the-three-earlier-tours) negative and Endura print. Brush marks change which parts of the print are visible and leave the underlying photograph untouched. The automatic reveal gives shadows a head start. The timing and stroke direction are illustrative.

The build checks the compact data for all three samples against the 81-band model used by [Spectral film](#spectral-film). Its profile credits and license apply here as well. The [numerical checks](optics.py) can be rerun with `"$PY" experiments/light-path/optics.py`.

## Spectral film

Pick a point in the sea. Select **Same RGB** and switch between **A** and **B**. Both spectra match the same input color for the standard observer under D55. Portra has different sensitivities, so the two exposures can yield different prints. Try the paint or the sky.

Build from the project root with Node.js and the [Film Computer environment and profiles](../../README.md#installation-boundary). Run these commands in Bash.

```bash
source env.sh
"$PY" experiments/light-path/spectral.py
open output/Film-Computer-Spectrum.html
```

The build checks both reconstructions against the [spectral](../../filmcomputer/spectra.py) and [material](../../filmcomputer/material.py) reference calculations for 265 colors. It embeds the model and sample scene in one offline file. Generated profile tables and the build stay outside Git.

The 40-second loop follows the selected pixel. Drag on the photo to sample a different pixel or on the plot to hold a wavelength. Both actions pause playback. Use Play to resume. The arrow keys step through the stages, move a focused probe or adjust a focused wavelength. With the photo focused, Enter cycles through sea, paint and sky. Reduced motion starts paused and skips the automatic wavelength scans.

| Stage | What the plot shows |
| --- | --- |
| Light | Estimated power at 81 wavelengths from 380 to 780 nm. Tap a bar to see the scene at that 5 nm sample. The band preview uses a smaller raster with illustrative tint and tone mapping. |
| Emulsion | Dotted curves show each record’s sensitivity relative to its own peak. Solid curves show power times sensitivity, normalized to unfiltered D55 white and plotted on one common scale. The percentage is the strongest record’s share of the response at the selected wavelength. |
| Negative | The base and developed cyan, magenta and yellow dyes determine transmission. The readout gives the actual percentage transmitted. The negative preview uses D50 with 1.31× display gain. |
| Print | A balanced 3200 K enlarger exposes Endura through the negative. The plot shows light reflected from the developed print under D50. |
| Same RGB | The solid spectrum and the print follow the selected reconstruction. The dashed curve shows the other spectrum on the same scale. The A and B swatches show the two print colors at the sampled point. |

The browser computes the 0 EV result directly from the decoded scene, omitting grain, halation and diffusion. RGB alone cannot identify a unique spectrum. A uses Film Computer’s flat prior 0. B uses prior 2, which favors light near 505 and 635 nm. Both are estimates. Plot heights scale to the peak within each view. The prism, ray colors and layer spacing are schematic.

Portra 400 and Portra Endura profile adaptations from [Spektrafilm 0.3.3](https://github.com/andreavolpato/spektrafilm/tree/v0.3.3) © 2026 Andrea Volpato remain under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The generated file includes attribution and adaptation details. CIE 1931 2° observer and daylight data come through [Colour](https://www.colour-science.org/).

## One Frame

Open [one.html](one.html) for the silent 25-second loop. The scene separates into three exposure records. Watch blue, green and red become yellow, magenta and cyan dye, then come together as the negative. The print and the scene share the same crop so you can compare them on the last wipe.

Tap the picture to pause or resume. Drag horizontally to scrub, or choose one of the five marks to hold a stage. The arrow keys step through the sequence and Space toggles playback. Reduced motion starts paused and skips transitions.

This cut uses the 0 EV images described below. The sheets, spacing and edge markings illustrate how the records correspond to the dyes. Spectrum and enlarger controls are in [35 mm](strip.html).

## Follow the frame

| Chapter | What to try |
| --- | --- |
| Overview | Turn the exploded stack and select the film canister for the process notes. |
| Spectrum | Move the wavelength slider from 380 to 780 nm in 5 nm steps. The fan shows the 81 sampling positions. Its colors are illustrative. |
| Emulsion | Select a record to see how much light reached it. Compare the car in the red and blue records. Select again to restore all three. |
| Negative | Bring the three dye records together. The car produces comparatively little yellow dye and more cyan. |
| Enlarger | Compare three film exposures at a fixed paper exposure. A denser negative lets less light reach the paper. |
| Print | Drag from Original to Print to compare the source with the chosen Portra Endura result. |

Changing a stage control pauses playback for inspection. Play resumes the demonstration. The chosen exposure stays available for the print comparison.

## Reference images for the three earlier tours

The source is a synthetic 1536 × 1024 coastal scene. The [reference renderer](../../filmcomputer/detail.py) at [26139e5](https://github.com/iamduo/fc/commit/26139e54748ee5ca46f31ed7af79b0d227cca010) ran with Portra 400 and Endura, a 36 mm frame, Lab Tech off, no lens filter, zero paper and color offsets, 1× diffusion, halation and pixel-area grain, and seed 137. The three brackets use −1, 0 and +1 EV of film exposure.

- `records.webp` packs the 0 EV blue, green and red exposure maps after optical spread. For legibility the display maps exposure *x* to `(x / (x + 0.29)) ^ 0.65`.
- `dyes.webp` packs the 0 EV yellow, magenta and cyan concentrations after grain and clipping, scaled by 1/1.62 for display. The tour tints the records and reverses brightness for the dyes. Colors, spacing and light paths explain the model schematically.
- The three negative textures visualize transmitted light. [Film Computer’s spectral integration](../../filmcomputer/material.py) includes the film base and dye absorption, viewed here against D50 at 1.31× display gain. The enlarger uses its own balanced tungsten source.
- The three print textures are WebP copies of Film Computer’s rendered sRGB JPEGs. The comparison wipes between the generated input and those prints. The browser never runs the film model or modifies a recipe.

The capture of the numerical intermediates left the three reference renders bit-identical. The web textures use lossy compression and are intended for explanation. See [Materials](../../research/Materials.md) for the equations, profile credits and limitations.

## 35 mm

Open [strip.html](strip.html) for a steady view. The camera holds each shot until you drag to turn it. Autoplay uses a short dissolve between shots. Choosing a stage or scrubbing the timeline skips the dissolve. With reduced motion enabled, the tour starts paused and skips dissolves during playback.

Use the timeline to stop on a detail. In Spectrum, choose Sky, Paint or Sea. In Emulsion, select a color to isolate its record. In Dyes, slide the layers together to form the negative. Select an exposure in Enlarger and drag the comparison slider in Print.

Each spectrum comes from a 9 × 9 pixel patch in the original scene. The centers are (1213, 92) for sky, (863, 706) for paint and (215, 552) for sea. [Film Computer](../../filmcomputer/spectra.py) reconstructed the spectra with prior 0 under D55. Each bar represents the patch mean at one of 81 wavelengths from 380 to 780 nm in 5 nm steps. Each curve is scaled to its own peak, so compare shape and peak wavelength only. The color of each bar and the paths of the rays are illustrative.

The strip uses WebGL 2 when served over HTTP or packaged with embedded textures. When you open the source files directly, Canvas 2D draws the same curved geometry to avoid browser restrictions on local textures.

## Sample artwork

The built-in image generator made [the source scene](coast.webp) with the following prompt.

> Create one extraordinary 3:2 landscape photograph, full bleed edge to edge. A cinematic road trip on a sunlit California coastal bluff. A vivid vermilion-orange, late-1960s two-door coupe parked in profile facing left on a dusty turnout high above a turquoise Pacific bay. The entire car large and crisp across the lower center of frame, about 52 percent of the width, gleaming chrome, luminous highlights, rich dark shadows. In the distance on the right: steep receding golden headlands, winding highway, brilliant warm haze. Sparkling sea and white surf on the left. Sparse dry golden grasses in the foreground. One graphic, elegant windblown Monterey cypress reaching in from the upper left framing the picture without covering the car. Clear cyan-blue sky with pale apricot light at the horizon. Late afternoon, low sidelight catching the roof. Timeless fine art color travel photography, analog clarity, gorgeous complementary colors, tangible detail. No people, no text or readable lettering, no logos, no graphic elements or film border, no heavy filter, no light leaks.
