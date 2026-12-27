# E100 · Slide 1

**Film Computer** · Color reversal film · ISO 100 · Daylight · E-6

What survives when you close the darkroom? Three dye amounts at every pixel, the film base and enough information to shine light through the slide again.

### Try one pixel

Start with 18% gray in scene-linear Rec.2020. Leave the filter off, set all color and exposure adjustments to zero and turn off diffusion, halation and grain. Both views below read the same slide.

| Stage | Expected result, rounded |
| --- | --- |
| Layer exposure | 0.18 · 0.18 · 0.18 |
| Cyan, magenta, yellow | 0.573169 · 0.592679 · 0.587401 |
| Light transmitted at 550 nm | 11.54% |
| Lightbox · linear sRGB | 0.146436 · 0.140492 · 0.143498 |
| Lab Scan · linear sRGB | 0.180000 · 0.180000 · 0.180000 |

On the lightbox, the bare lamp sets white. In the scan, light passing through clear film sets white. The film base explains the difference.

### Build a compatible engine

1. Read [E100.json](E100.json) and follow [Model](Model.md) to reproduce the gray pixel. The file contains every required number, including the spectral observer, and one bound development process.
2. Add [Spatial](Spatial.md) for diffusion, halation, adjacency and repeatable grain. Use the full image dimensions even when processing a tile.
3. Implement [Slide](Slide.md). Close the original and read back the transparency with its own optical data.
4. Run [Checks](Checks.md) against [vectors.json](vectors.json). Compare intermediate results as well as both views. Report the model, stock revision, process revision and worst error for each group.

These four chapters and two JSON files define **fc/slide-1**, stock **E100** revision 1, process **E-6** revision 1. [Film Computer at db795ae](https://github.com/iamduo/fc/tree/db795aeca3985d3a86d19d4b0a2de44cbfea98fa/filmcomputer) generated the reference answers. The written rules apply between test points. An incompatible rule change needs a new model identifier. A correction must be published explicitly, with its affected results identified.

### Scope

Slide 1 starts at metered linear RGB or relative spectral exposure and ends with a developed transparency and two specified D50 views. Camera decoding, metering, Lab Tech, monitor calibration, negatives and printing are separate. E-6 here is a fixed response. Agreement with Film Computer establishes computational compatibility. Comparison with physical film remains open.

The E100 material is adapted by Film Computer from [Spektrafilm 0.3.3](https://github.com/andreavolpato/spektrafilm) by Andrea Volpato, © 2026, under [CC BY-SA 4.0](SPEKTRAFILM_LICENSE.txt). See [changes and provenance](CHANGELOG.txt) and the [Colour notice](COLOUR_LICENSE.txt).
