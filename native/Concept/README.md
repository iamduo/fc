# Field 01

A Mac design study for Film Computer. Imagine setting exposure on a small instrument while watching a print come up. Your hand stays on the dial, your eye stays on the image, and each click has a visible consequence.

![Live design sheet with the encoder, scale, seven cartridges, material colors and type specimens](Field-01.jpg)

## Try it

Field uses the [same local environment and renderer](../../README.md#installation-boundary) as the editor. From the project root, run these commands in Bash.

```bash
# On a fresh checkout, run `bash native/setup-lab.sh` first. In a linked worktree, set FC_LAB to the main checkout's .work/lab directory.
bash native/build-field.sh
open "Film Computer Field.app"
```

Keep the app in the checkout. Its local build remembers the lab directory. The regular app still builds with `bash native/build.sh`. Field has a separate bundle identifier and never replaces that app.

Choose the folder or drop a photograph into the window. If a local `.work/Breakwater.png` exists, Field opens it as an optional study. From **… → Instrument guide** (⌘/), try the dial independently of the open photograph. Switch to **Design system** for the live component sheet.

## Develop one frame

1. Open the cartridge. Choose a stock and format. Reversal also offers six spectral filters. The stock name and number identify the material even without color.
2. Select **Exposure** and drag the dial up or right. Scroll over it or drag the scale for direct placement. Shift-drag gives five times finer movement. The arrow keys nudge the value. Shift with an arrow moves 0.01. Double-click the dial to restore just that setting.
3. Open **Lab Tech** for intent, subject selection and the decision. When it adjusts the image, the table separates your offset, its contribution and the total. Use the lock beside the reading to pin the total. The switch takes assistance out of the edit.
4. Try the left rail. **Without assist** inspects the manual version while retaining the active recipe. **Four views** separates film and assistance. **Test strips** brackets film exposure. Turn on the 2× loupe and move over a strip to compare the same detail. W and B estimate the fractions near display white and black. Click a strip to adopt it.
5. Choose **Final proof** to check the result. Click the image for 1:1, drag to pan, then double-click to fit. Hide the controls with ⇧⌘F and return with Esc. **Export** writes the active edit and its recipe.

## Design rules

| Part | Rule |
| --- | --- |
| Viewfinder | The image keeps its aspect ratio. The 64 pt side rails separate view selection on the left from magnification on the right. The surround stays neutral. Surface grain belongs only to the case. |
| Case | Use a 16 pt rim and a 16 pt continuous corner on the main recess. Keep the header at 62 pt and the console at 158 pt. At widths below 1170 pt shorten the gaps and keep the dial full size. The minimum window is 1000 × 672 pt. |
| Type | SF Pro carries actions and stock names. SF Mono aligns changing values. Reserve spaced capitals for short engraved labels. The 31 pt readout is the largest type in the working window. |
| Signal | Orange locates the active tool, index and output key. Pair it with position, text or a changed silhouette. The brighter lamp color sits on glass. Cartridge hues identify individual films. |
| Motion | The dial and pointer share a single normalized value. Each setting has physical stops, with a tactile cue at the default on supported hardware. Ignore inertial scrolling. Reduce Motion suppresses the cue. |
| State | Selecting a setting leaves the edit alone. Paper appears only with negatives. Neutral hides finish controls. A status lamp and text identify the proof state. Export waits for a successful render. |

## Components

- [Surface](Surface.swift) defines the palette, typography, machined surfaces and cartridge artwork. Field prints the shared [Film Computer mark](../Brand.swift) in dark ink on the alloy case.
- [Encoder](Encoder.swift) owns the ranges, unit labels, 270° travel, keyboard step sizes and adjustable accessibility value.
- [Console](Console.swift) binds the stock bay, scale, locks, finish and Lab Tech to the shared edit.
- [Field camera](FieldCamera.swift) joins the viewfinder, proof modes, inspection, file actions and independent window. [Strips](Strips.swift) links the three magnifiers.
- [Guide](Guide.swift) uses the working components with an independent practice value.

## Verify

With the same lab available, run these commands from the root. The [Mac check](../../tests/Field.swift) creates a synthetic portrait-format gradient, exercises the controls and saves window captures under the ignored `.work` directory. Pass an optional local image path to the executable to check a different aspect ratio.

```bash
mkdir -p .work/swift
swiftc -swift-version 5 -parse-as-library -D FIELD -D FIELD_TEST \
  -module-cache-path "$PWD/.work/swift" native/Brand.swift native/FilmModel.swift native/MacLibrary.swift native/Engine.swift native/Studio.swift native/SpectralFilters.swift \
  native/FilterDataSheet.swift native/Concept/*.swift tests/Field.swift -o .work/field-test
.work/field-test
```
