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

The first preparation downloads the [LibRaw 0.22.2 source](https://www.libraw.org/data/LibRaw-0.22.2.tar.gz) and checks its SHA-256. Later preparations reuse the archive. Xcode compiles the source directly. Copyright, CDDL and a link to the source are available under Import → Software credits. The stock profiles and Python environment stay external to the repository.

A clean build opens the Library with Photos and Files import. For local demonstrations, pass optional example paths to `prepare.sh`. This **copies those originals into the app bundle**. Use only originals you intend to include. Rebuilding with no arguments clears bundled examples. Example originals, the local reference, calibration tables, Xcode project and build products stay under ignored paths.

## Working with touch

- **Library** shows rolls and singles. Existing imports keep their originals and edits and appear as singles on upgrade. Import one photograph to start developing immediately, or select several in Photos or Files to open a contact sheet. For RAW use Files to choose the exact original. Photos can supply a rendered version. Identical files reuse their existing local copy. Import skips failed files, reports errors and keeps successful ones. Stop finishes the current file and keeps the photographs imported so far. Each photograph belongs to at most one roll.
- **New roll** lets you name the roll, choose its starting stock, import directly from Photos or Files, or pick existing singles from a thumbnail grid. Add to a roll from a single photograph, or use Add on the contact sheet. Tap the roll name (or long-press a roll cover) to rename it in a focused darkroom popover or compact sheet. Select frames and choose Make singles to separate them with their current stock, picks and edits intact. The last frame leaving a roll removes the empty roll. Long-press a photograph for dimensions, RAW or SDR, roll stock actions, reset, recipe loading and local deletion. Delete from Library removes the local original and its edits after confirmation.
- **All frames** and **Picks** work across rolls. Inside a roll, filter picks, pinch to change grid density, select frames for a shared action, or resume the last viewed frame. The flag marks a pick. Tap the frame counter or Frames to swap the adjustment strip for a filmstrip. Tap a thumbnail to return to the controls. At Fit, swipe outside the brackets to change frames. Drag the brackets to inspect, or zoom to pan. Arrow keys navigate, Space toggles frames and P toggles the flag.
- **Roll stock** sets the default for linked frames. New imports inherit it. Existing singles with a different film keep that film. In Develop choose This frame for an independent stock; when a frame diverges, choose **Use roll stock** to relink it or **Make \<stock\> roll default** to promote its stock to the roll while relinking the current frame and keeping other individual overrides. In **Roll default** or the overrides sheet, choose **Apply \<stock\> to all** to relink diverged frames. Set film on a selection also offers **Use roll stock** when any selected frame diverges. A roll change leaves exposure offsets, finish and Lab Tech settings in place. Each original is metered separately.
- **Develop** keeps the photograph and five linked crops together. Drag the brackets to inspect a detail. Sweep across the crops, then lift to commit or slide away to cancel. The orange marker follows the manual value. The five crops stay on fine steps (`0.50 EV` for exposure and paper, `0.10` for warmth, `0.05` for tint) and hold steady on interior moves; committing an outer edge crop shifts the window by one step to reveal more range. Each control remembers its window for the open photograph during the session. Drag the fine ruler between samples, use the chevrons to step, drag the full-range rail beneath the ruler to jump anywhere across exposure (±3 EV), paper (±2 EV), warmth (±0.60) or tint (±0.45) and recenter the fine crops, or tap the active control for numeric entry and a live preview. Undo and redo are per photo for the current session.
- **Crop** beside Export opens the full negative. New RAW imports use the embedded camera frame when available. Choose Reset and Apply to keep the full frame, or choose As shot · RAW to recover camera framing. Reimporting an existing original preserves its edits.
- **Inspection** supports up to 32× magnification in each pane. Split detail is hidden by default (matching Mac); the split button beside 1:1 opens or closes it manually. Drag its image to move the linked crops, pinch or double-tap to zoom, or tap a magnification below it. Double-tap, Fit and 1:1 smoothly interpolate magnification and offset together without squashing the aspect ratio. 1:1, zoomed and immersive views request a full-resolution render after the preview settles.
- **Film stock** opens a contact sheet of the current original alongside **Film finish** (side by side in landscape, tabbed in portrait). Switch between Frame and Detail to compare the composition or the same area under the brackets across stocks. Paper appears on negatives. **Film finish** controls the film long edge, grain, halation, diffusion, **Lab balance** (`Balanced` | `One-light`; on CineStill 800T, `Balanced` applies per-frame 40% Lab Timing on RAWs via daylight-gate decode with a 4050 K fallback on non-RAWs, while `One-light` is RAW-only for fixed daylight WB decode and strict 3200 K enlarger balance), **Output** on color negatives (`Endura` | `Crystal Archive` | `Lab Scan M`, selecting Kodak Portra Endura, Fujifilm Crystal Archive Type II, or an ISO 5-3 Status M scan), and seven spectral filters across all film stocks. Drag a glass onto the lens or tap its code. Tap the lens to remove it. Lab Tech meters before filtration and exposure compensation is included. The crop follows the brackets. Drag a scale to preview its effect, lift to save one undo step, or tap a changed value to restore its default.
- **Stock Lab** opens from Film stock. Select a record and adjust sensitivity, density, dye response or interaction. Compare the five rendered variations with Lab Tech held. Apply once, or save a named stock for reuse. The exported recipe includes the variation. See [Mac and iPad parity](../../README.md#mac-and-ipad-parity).
- Fresh edits use area-averaged grain. Older edits and recipes keep their saved sampling. Ektachrome E100 (`ektachrome100-v3`) and Kodachrome 64 (`kodachrome64-v3`) use stock-specific MTF, halation, physical D50 base viewing, and calibrated 48 µm RMS granularity (`8` and `10` at `Grain = 1.0`) by default. **Stock grain · Experimental** remains opt-in for Provia 100F and Velvia 100. The standard strength applies to virtual stocks.
- **Lab Tech** shows manual offsets, suggestions and totals. Select an intent or meter at the brackets to mark a subject. Locking a total carries that value into the next metering pass. Unlocked offsets are added after metering. Clear the selection to return to automatic face or scene metering.
- **Compare** provides a draggable wipe against neutral or Lab Tech off and a four-up view of both comparisons. **Test strips** offers three exposure variants. Tap one to apply it.
- **Export** develops the full original as an 8-bit JPEG or a 16-bit PNG or TIFF in sRGB. Save or share the print, optionally with a `.film.json` recipe. To replay a recipe, long-press the original in the Library or contact sheet, choose Load recipe and open the JSON file in Files. Replay verifies the original hash, input version, meter, stock revision and resolved settings. New metering inputs release the saved recommendation.

## Rendering and limits

The local library records membership, frame order, picks and recent positions in an atomic index alongside the original folders. Grouping never moves or duplicates the underlying files. A separate queue prepares replaceable 720-pixel contact images with the same film and per-frame metering as Develop. These previews live in the system cache. Import can use the already-decoded negative to generate them. Opening the filmstrip leaves the active editor’s working image in place.

[prepare.py](prepare.py) serializes the same response curves, spectral data, interpolation grids and optical parameters used on Mac. [Render.cpp](Core/Render.cpp) compiles the shared [accelerated kernel](../../filmcomputer/fast_kernel.cpp). [Scene.hpp](Core/Scene.hpp) and [Lab.cpp](Core/Lab.cpp) implement the Mac region measurements and guarded test-strip solver using the double-precision pointwise material model. Vision supplies face rectangles. The three spectral assumptions, paper fallback, display-limited guard and filter-independent metering follow the Mac implementation.

[Metal](Core/Preview.metal) develops interactive previews at up to 1440 pixels on the long edge. The iPad caches the optical exposure and a deterministic Philox grain field. Changes to exposure, paper and printer color reuse these buffers. The display, Detail and strip reuse each finished 16-bit sRGB surface. The app falls back to the CPU if Metal is unavailable. Lab Tech, full-resolution inspection, recipe generation and export use the reference CPU path. Native prints run on a separate serial queue so a large RAW cannot block the preview queue.

Camera RAW imports support up to 200 MP of active image area and 240 MP including sensor margins. TIFF and other display SDR images (JPEG, HEIC, PNG and legacy TIFF edits) support up to 200 MP. The [shared TIFF importer](Core/Tiff.mm) converts to floating-point linear Rec.2020 in strips and averages pixels for previews. For RAWs and display images above 40 MP, the app prepares a 1440-pixel working image on import instead of retaining the full-size decoded buffer. Inspection and export decode the original at native dimensions. Available memory can limit full-size processing. Camera support depends on LibRaw and the codecs enabled here. The SDR path uses Image I/O and ColorSync. Decoder, resampling and Vision differences can change fresh decisions slightly across devices. Saved recipes preserve the chosen controls. The Mac worker accepts up to 0.0000001 EV of RAW meter rounding for a matching iPad recipe.

## Verification

Use the PadRendering scheme on a connected iPad to compare Metal with the CPU at matching preview dimensions. The parity test forces both paths, samples 16-bit channel differences across all eight stocks and exercises all seven spectral filters, optical controls, legacy grain, area grain, slide strengths and Stock Lab variations. The benchmark times five strip proofs, six cached taps and ten different ruler positions. It measures rendering work after warmup, excluding display and touch latency. The FilmComputerPad scheme also runs the UI tests on the simulator.

For Mac comparisons, run from the repository root after preparation.

```bash
source env.sh
FC_DETECTOR=cascade "$PY" native/iPad/verify.py
```

The bridge test compares generated inputs with the Mac renderer for all eight stock choices and compares Lab Tech decisions across multiple intents, masks and locks. To add a local RAW check, run

```bash
FC_DETECTOR=cascade "$PY" native/iPad/verify.py --raw "$FC_LAB/FilmComputerPublicRAWs/p02.raf"
xcodegen generate --spec native/iPad/project.yml
```

The optional [portrait by DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178) is licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The RAW, Mac recipe and sample values live under `.work/ipad/Reference`, included **only in the test bundle**. Use Product → Test on the iPad simulator. The RAW test checks preview and native dimensions, metering, Mac recipe replay and pixel samples from a 16-bit TIFF. To exercise the large RAW path, supply a local original above 64 MP to the same command. Gesture and rotation tests use the optional example roll. Xcode keeps screenshot and recipe attachments locally.
