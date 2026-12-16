# Film Computer for iPad

A native iPadOS 17+ darkroom. The iPad decodes, meters, develops and exports photographs locally. The Mac supplies the calibration data at build time. After installation the editor works offline with originals available on the device.

## Build

Use Xcode with its Metal toolchain, XcodeGen and the [Mac lab environment](../../README.md#installation-boundary). In a separate worktree, point `FC_LAB` at the existing `.pocketlab-local` directory. From the repository root run

```bash
bash native/iPad/prepare.sh
open native/iPad/FilmComputerPad.xcodeproj
```

Select the FilmComputerPad scheme, choose the destination and run. For a physical iPad, select a development team in Signing & Capabilities. To preserve that choice when regenerating the project, set `FC_DEVELOPMENT_TEAM` during preparation. The choice goes into the ignored `.work/ipad/Signing.yml`. The bundle identifier is `studio.filmcomputer.ipad`.

Preparation draws the iPad app icon from [Icon.swift](Icon.swift) at 1024 × 1024 in sRGB. The generated asset catalog stays under the ignored build directory.

The first preparation downloads the [LibRaw 0.22.2 source](https://www.libraw.org/data/LibRaw-0.22.2.tar.gz) and checks its SHA-256. Later preparations reuse the archive. Xcode compiles the source directly. Copyright, CDDL and a link to the source are available under Photographs → Software credits. The stock profiles and Python environment stay external to the repository.

A clean build opens the import screen. For local demonstrations, pass optional example paths to `prepare.sh`. This **copies those originals into the app bundle**. Use only originals you intend to include. Rebuilding with no arguments clears bundled examples. Example originals, the local reference, calibration tables, Xcode project and build products stay under ignored paths.

## Working with touch

- **Photographs** opens the local roll. Import from Files or Photos. For camera RAW, Files lets you choose the exact original. Photos can deliver a rendered representation. The roll identifies RAW and SDR. The app keeps copies and edits in its sandbox. Tap the ellipsis beside a frame to reset its edits or remove its local copy.
- **Develop** keeps the photograph and five linked crops together. Drag the brackets to inspect a detail. Sweep across the crops, then lift to commit or slide away to cancel. The orange marker follows the manual value. **Full** shows the entire range of exposure (±3 EV), paper (±2 EV), warmth (±0.60) or tint (±0.45). **Fine** shows smaller steps near the current setting. Each control remembers its range for the open photograph during the session. Drag the ruler between samples, use the arrows to step, or tap the active control for numeric entry and a live preview. Undo and redo are per photo for the current session.
- **Inspection** supports up to 16× magnification in each pane. The split button beside 1:1 opens or closes Detail. Drag its image to move the linked crops, pinch or double-tap to zoom, or tap a magnification below it. Fit restores the main composition. 1:1, zoomed and immersive views request a full-resolution render after the preview settles.
- **Film stock** opens a contact sheet of the current original. Switch between Frame and Detail to compare the composition or the same area under the brackets across stocks. Paper appears on negatives. **Film finish** controls the film long edge, grain, halation, diffusion and the 81C filter for slide film. The crop follows the brackets. Drag a scale to preview its effect, lift to save one undo step, or tap a changed value to restore its default.
- **Lab Tech** shows manual offsets, suggestions and totals. Select an intent or meter at the brackets to mark a subject. Locking a total carries that value into the next metering pass. Unlocked offsets are added after metering. Clear the selection to return to automatic face or scene metering.
- **Compare** provides a draggable wipe against neutral or Lab Tech off. **Test strips** offers three exposure variants. Tap one to apply it.
- **Export** develops the full original as an 8-bit JPEG or a 16-bit PNG or TIFF in sRGB. Save or share the print, optionally with a `.film.json` recipe. To replay a recipe, select its original and open the JSON file from Files. Replay verifies the original hash, input version, meter, stock revision and resolved settings. New metering inputs release the saved recommendation.

## Rendering and limits

[prepare.py](prepare.py) serializes the same response curves, spectral data, interpolation grids and optical parameters used on Mac. [Render.cpp](Core/Render.cpp) compiles the shared [accelerated kernel](../../filmcomputer/fast_kernel.cpp). [Scene.hpp](Core/Scene.hpp) and [Lab.cpp](Core/Lab.cpp) implement the Mac region measurements and guarded test-strip solver using the double-precision pointwise material model. Vision supplies face rectangles. The three spectral assumptions, paper fallback, display-limited guard and filter-independent metering follow the Mac implementation.

[Metal](Core/Preview.metal) develops interactive previews at up to 1440 pixels on the long edge. The iPad caches the optical exposure and a deterministic Philox grain field. Changes to exposure, paper and printer color reuse these buffers. The display, Detail and strip reuse each finished 16-bit sRGB surface. The app falls back to the CPU if Metal is unavailable. Lab Tech, full-resolution inspection, recipe generation and export use the reference CPU path. Native prints run on a separate serial queue so a large RAW cannot block the preview queue.

Camera RAW imports support up to 128 MP of active image area and 160 MP including sensor margins. The SDR limit is 64 MP. For RAWs above 40 MP, the app meters at full resolution and filters decoded rows directly into a 1440-pixel working image. Inspection and export decode the original at native dimensions. Available memory can limit full-size processing. Camera support depends on LibRaw and the codecs enabled here. The SDR path uses Image I/O and ColorSync. Decoder, resampling and Vision differences can change fresh decisions slightly across devices. Saved recipes preserve the chosen controls. The Mac worker accepts up to 0.0000001 EV of RAW meter rounding for a matching iPad recipe.

## Verification

Use the PadRendering scheme on a connected iPad to compare Metal with the CPU at matching preview dimensions. The parity test forces both paths, samples 16-bit channel differences across all seven stocks and exercises the 81C filter and optical controls. The benchmark times five strip proofs, six cached taps and ten different ruler positions. It measures rendering work after warmup, excluding display and touch latency. The FilmComputerPad scheme also runs the UI tests on the simulator.

For Mac comparisons, run from the repository root after preparation.

```bash
source env.sh
FC_DETECTOR=cascade "$PY" native/iPad/verify.py
```

The bridge test compares generated inputs with the Mac renderer for all seven stock choices and compares Lab Tech decisions across multiple intents, masks and locks. To add a local RAW check, run

```bash
FC_DETECTOR=cascade "$PY" native/iPad/verify.py --raw "$FC_LAB/FilmComputerPublicRAWs/p02.raf"
xcodegen generate --spec native/iPad/project.yml
```

The optional [portrait by DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178) is licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The RAW, Mac recipe and sample values live under `.work/ipad/Reference`, included **only in the test bundle**. Use Product → Test on the iPad simulator. The RAW test checks preview and native dimensions, metering, Mac recipe replay and pixel samples from a 16-bit TIFF. To exercise the large RAW path, supply a local original above 64 MP to the same command. Gesture and rotation tests use the optional example roll. Xcode keeps screenshot and recipe attachments locally.
