# Film Computer for iPad

A native iPadOS 17+ darkroom. The iPad decodes, meters, develops and exports photographs locally. The Mac supplies the calibration data at build time. After installation the editor works offline with originals available on the device.

## Build

Use Xcode, XcodeGen and the [Mac lab environment](../../README.md#installation-boundary). In a separate worktree, point `FC_LAB` at the existing `.pocketlab-local` directory. From the repository root run

```bash
bash native/iPad/prepare.sh
open native/iPad/FilmComputerPad.xcodeproj
```

Select the FilmComputerPad scheme, choose the destination and run. For a physical iPad, select a development team in Signing & Capabilities. To preserve that choice when regenerating the project, set `FC_DEVELOPMENT_TEAM` during preparation. The choice goes into the ignored `.work/ipad/Signing.yml`. The bundle identifier is `studio.filmcomputer.ipad`.

The first preparation downloads the [LibRaw 0.22.2 source](https://www.libraw.org/data/LibRaw-0.22.2.tar.gz) and checks its SHA-256. Later preparations reuse the archive. Xcode compiles the source directly. Copyright, CDDL and a link to the source are available under Photographs → Software credits. The stock profiles and Python environment stay external to the repository.

A clean build opens the import screen. For local demonstrations, pass optional example paths to `prepare.sh`. This **copies those originals into the app bundle**. Use only originals you intend to include. Rebuilding with no arguments clears bundled examples. Example originals, the local reference, calibration tables, Xcode project and build products stay under ignored paths.

## Working with touch

- **Photographs** opens the local roll. Import from Files or Photos. For camera RAW, Files lets you choose the exact original. Photos can deliver a rendered representation. The roll identifies RAW and SDR. The app keeps copies and edits in its sandbox. Long-press a frame to reset it or remove its local copy.
- **Develop** keeps the photograph and five linked crops together. Drag the brackets to inspect a detail. Sweep across the crops, then lift to commit or slide away to cancel. Tap a selected setting for numeric entry. Undo and redo are per photo for the current session.
- **Inspection** supports pinch, double-tap and pan. Fit restores the whole composition. 1:1, zoomed and immersive views request a full-resolution render after the preview.
- **Film stock** opens a contact sheet of the current original. Paper appears on negatives. **Film finish** controls the film long edge, grain, halation, diffusion and the 81C filter for slide film.
- **Lab Tech** shows manual offsets, suggestions and totals. Select an intent or meter at the brackets to mark a subject. Locking a total carries that value into the next metering pass. Unlocked offsets are added after metering. Clear the selection to return to automatic face or scene metering.
- **Compare** provides a draggable wipe against neutral or Lab Tech off. **Test strips** offers three exposure variants. Tap one to apply it.
- **Export** develops the full original as an 8-bit JPEG or a 16-bit PNG or TIFF in sRGB. Save or share the print, optionally with a `.film.json` recipe. To replay a recipe, select its original and open the JSON file from Files. Replay verifies the original hash, input version, meter, stock revision and resolved settings. New metering inputs release the saved recommendation.

## Rendering and limits

[prepare.py](prepare.py) serializes the same response curves, spectral data, interpolation grids and optical parameters used on Mac. [Render.cpp](Core/Render.cpp) compiles the shared [accelerated kernel](../../filmcomputer/fast_kernel.cpp). [Scene.hpp](Core/Scene.hpp) and [Lab.cpp](Core/Lab.cpp) implement the Mac region measurements and guarded test-strip solver using the double-precision pointwise material model. Vision supplies face rectangles. The three spectral assumptions, paper fallback, display-limited guard and filter-independent metering follow the Mac implementation.

Camera RAW imports support up to 128 MP of active image area and 160 MP including sensor margins. The SDR limit is 64 MP. For RAWs above 40 MP, the app meters at full resolution and filters decoded rows directly into a 1440-pixel working image. Inspection and export decode the original at native dimensions. Available memory can limit full-size processing. Camera support depends on LibRaw and the codecs enabled here. The SDR path uses Image I/O and ColorSync. Decoder, resampling and Vision differences can change fresh decisions slightly across devices. Saved recipes preserve the chosen controls. The Mac worker accepts up to 0.0000001 EV of RAW meter rounding for a matching iPad recipe.

## Verification

Run from the repository root after preparation.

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
