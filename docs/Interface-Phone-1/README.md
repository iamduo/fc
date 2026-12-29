# Film Computer (1) · Phone (1)-era interface study

Imagine it's summer 2022. Nothing has just shipped Phone (1) and is hired to design Film Computer. This HTML mockup is the team's first prototype. It follows the earlier Nothing-inspired studies, [Film Computer (01)](https://github.com/iamduo/fc/tree/prototype/nothing-design) with its dot-matrix display and [Film Computer (02)](https://github.com/iamduo/fc/tree/prototype/nothing-02) with its exposure dial. This one takes its ideas from the phone's two signature features, the clear back and the Glyph Interface.

Open [index.html](index.html) from a local server at the repository root. For example, run `python3 -m http.server` and visit `http://localhost:8000/docs/Interface-Phone-1/`. The sample image is the [generated coastal scene](../../experiments/light-path/README.md#sample-artwork).

![Develop on Mac with the clear deck, render strip and Lab Tech ring](Mac.jpg)

## Three ideas

- **Transparent.** The control deck works like a clear back panel. Through it you can see a trace drawing of the pipeline it controls. A pulse runs along the flex cable whenever a value changes. **See-through** splits the photograph into Scene, Negative, Output and Finish. Select a layer to open its stage.
- **Glyph.** Each Phone (1) light zone takes on one job in the darkroom. Lights change only when something happens and stay off the photograph, except for the Wipe slash. **Glyph view** reduces the screen to the back of the phone so you can follow an export from across the room.
- **Dot.** Values you need to watch are drawn on a 5 × 7 dot grid. Labels use monospace. Red appears in one place only: a recorded manual offset.

| Glyph | From Phone (1) | Meaning |
|---|---|---|
| Lab Tech ring | Camera ring | Lab Tech is on. The ring draws once around each time it meters. |
| Stage ring | Centre ring | Four arcs for Develop, Output, Finish and Export. The current stage is lit and earlier stages glow faintly. |
| Render strip and dot | Charging strip | The strip fills as the preview becomes a full-size render. The dot means the final proof matches the export. During a batch export, it counts frames. |
| Wipe slash | Slash | The compare divider. The saved version is on the left and your draft on the right. |
| Frame dots | — | One dot per frame on the roll. Lit dots are developed frames. |
| Red dot | Recording dot | A recorded manual offset. It is never used as a warning. |

![Wipe compares the saved version with the draft along the slash](Mac-wipe.jpg)

![See-through splits the frame into scene, negative, print and finish](Mac-see-through.jpg)

![Glyph view during a 24-frame export](Mac-glyph-view.jpg)

![White chassis in Finish with Lab Tech off. The surround stays dark](Mac-white.jpg)

The white chassis changes only the top bar and the deck. The area around the photograph stays dark so it doesn't throw off your judgment of color and brightness. White light doesn't show up on a light panel, so lit glyphs on the white deck are drawn in black. The glyphs on the stage stay white.

## Mac and iPad

Both darkrooms on the page share a single state, so a change on one screen appears on the other right away. On iPad, targets grow to 40 pt and previews to 82 pt. You can sweep across the previews and lift your finger to keep a value. The Library and Stock Lab cards are identical on both platforms.

![The same Develop screen on iPad](iPad.jpg)

![Library rolls shown as clear cartridges with frame counters](Library.jpg)

![Stock Lab opening on an exploded view of the film layers](Stock-Lab.jpg)

## Limits

- This is a browser mockup. It changes nothing in the native apps, renderer, stock profiles, recipe format or existing edits.
- The brightness on screen is a CSS approximation. It is not the film model. Stock Lab's sensitivity curves are illustrative too.
- Nothing has been tested on a Mac or iPad yet. Moving to native would mean one shared SwiftUI glyph view, a material deck drawn over a cached trace layer, and See-through built from existing preview passes.

You can link straight to a state for review: `#output,ev=-0.5,xray`, `#develop,ev=0.8,wipe`, `#export` or `#white,finish,ev=0.6,laboff`.
