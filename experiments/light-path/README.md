# From light to print

Open [index.html](index.html) in a current browser. Keep this directory together. The tour loads its own textures, runs offline and never reads the photo library.

Drag the film to turn it. Choose a chapter or scrub the timeline. Space toggles playback and the arrow keys step between chapters when a slider is not focused. Sound is optional. With reduced motion enabled, press Play to start.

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

## What came from Film Computer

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
