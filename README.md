# Film Computer

**Source checkout** · See [Installation boundary](#installation-boundary) for the external Python environment and film profiles. Build the macOS app with `bash native/build.sh`. Links to the app, rendered photographs, study results and PDF refer to locally generated files.

**Start with the [master product and research strategy](Film-Computer-Strategy.md)** for the three pillars, decisions, benchmarks and parallel roadmap. The [PDF reading copy](output/pdf/Film-Computer-Strategy.pdf) reflects the same edition. This guide covers the working build.

**[Field 01 · Mac design concept](native/Concept/README.md)** explores a portable darkroom with one dial, interchangeable film cartridges and a live design guide. It builds as a separate app alongside the editor.

**[Film Computer for iPad](native/iPad/README.md)** develops RAW and SDR originals on the device with the shared film renderer and Lab Tech. Sweep across five linked crops, compare prints and export full-resolution photographs with Mac-compatible recipes.

A local macOS darkroom for existing photographs. Open [Film Computer.app](./Film%20Computer.app) in this folder. It starts with a [lamplit portrait by DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178). Press ⌘O or drag a photograph onto the window to develop your own. The folder menu beside Film Computer holds sample, recipe, proof and reset actions.

[Four-way comparisons](results/Prints.jpg) · [Material study](results/Materials.jpg) · [Manual test strips](results/Test-strips.jpg) · [Photographer credits](results/credits.json)

The [26 MP reference print](results/sample/Portrait.png) and [its recipe](results/sample/Portrait.png.film.json) were developed from the opening portrait. To inspect this exact decision, choose **Sample** and **Load recipe**. The portrait by DanielLikesDT and this film-rendered adaptation are shared under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The 16-bit PNG is about 145 MiB.

## Try one photograph

1. Click the stock name at lower left. **Color negative** models Portra 400 on Portra Endura paper. **Reversal** opens the slide stock menu with Ektachrome 100 selected and a D50 lightbox. **Original** is an authored positive material. **Neutral** gives you an independent display baseline.
2. In **Develop**, click or drag on the photograph to move the white brackets. The visual scale shows five working previews of that area. Moving the brackets leaves Lab Tech’s subject and the exported framing unchanged.
3. Choose **Exposure**, **Paper**, **Warmth** or **Tint**. The scale shows changes relative to your current offset. Near a limit, **Current** shifts along the scale to keep five distinct choices. Hover over a crop to preview it on the whole photograph. Move away to return, or click to apply. Positive paper EV darkens a print. Paper is available on negatives.
4. Drag the ruler for a continuous adjustment. Left and right arrows move exposure by 0.10 EV or color by 0.01. Shift with either arrow moves 0.01. Click a number to enter an offset, zero it or pin the total across film changes. Undo (⌘Z) and redo (⇧⌘Z) follow edits to the open photograph.
5. **Lab Tech** separates your offset, its contribution and the total for the selected control. Click the dot to toggle assistance. Click the heading or readings for the decision, intent and locks. To guide metering, choose **Mark subject** and click an important area. **Silhouette** and **Preserve as metered** protect the starting balance.
6. **Compare** shows neutral and film with assistance off (A and B) and on (C and D). All four use the same starting exposure and keep applicable manual controls. **Test strips** gives three full-frame exposure choices. Click one to adopt it. White and black percentages estimate how much of the display is near each limit. They cannot tell you how much detail the sensor captured.
7. After a pause, **Develop** and **Without assist** (⌘B) refresh from a full-size accelerated render. **Final proof** (⇧⌘P) fits a reference render to the window. Zoom, inspection and hovering leave the active recipe intact. To export an unassisted version, turn off Lab Tech.
8. **Export** writes the current edit at native size and a matching `.film.json` sidecar. Choose Fast TIFF for the compiled path or Reference PNG/TIFF for the full research model. Use a new filename each time. Open the same original and select **Load recipe** to restore the settings.

## Inspect a photograph

Double-click a point in **Develop** or choose **1:1** (⌘1) to inspect the bracketed area at one photograph pixel per display pixel, including on Retina displays. In **Final proof** and **Without assist**, click once to inspect a point. Use ⌘− and ⌘=, pinch, or select a percentage up to 3200% from the magnification menu. Drag the photograph with the hand cursor or scroll with two fingers to pan. At 800% and above, hover to outline a pixel and see its coordinates. The top left pixel is at X 0, Y 0.

Double-click or choose **Fit** (⌘0) to return to the view you started in. Inspection uses a reference crop of the original with the displayed adjustments. A preview fills newly exposed areas while the crop loads. Each crop is bounded to 4096 pixels per side, so the available steps below 100% depend on the window size. Zoom, pan and inspecting **Without assist** leave the active recipe and export unchanged.

## Film format and slide film

Click the stock name to change the format, grain, halation and diffusion. **Film format** sets the long edge of the simulated film frame, in millimeters. At the same picture size, a 90 mm frame gives grain and halos 40% of their linear scale on a 36 mm frame. Grain also becomes less visible as individual grains get smaller than a display pixel. Halation spreads the same fraction of light over a narrower area at a fixed slider setting. Diffusion softens a narrower area too. The setting leaves framing and export dimensions unchanged.

**Reversal → Stock** offers Kodak Ektachrome 100, Fujifilm Provia 100F, Fujifilm Velvia 100 and Kodak Kodachrome 64. The four research profiles have separate color and density data. The default rendering shares grain, halation and diffusion settings across the slides.

**New Mac and CLI edits use [pixel-area grain](research/Stock-texture.md#revision-2-default) automatically.** All six films keep their earlier grain strengths. The sampling correction accounts for the film area covered by each pixel. A native crop repeats the same grain as the full render. A smaller preview matches the amount of texture, though individual specks can move.

**Stock grain · Experimental** appears beside Grain on Mac when a slide is selected. It applies a separate strength estimate for that slide. Leave the switch off for the standard rendering. Use Grain 0.70 and inspect a smooth area at 1:1 to compare. The CLI equivalent is `--stock-grain`. Earlier recipes retain their original sampling and calibration, including the combined experiment. The separate iPad renderer still uses revision 1.

Try **81C warming filter** on a slide. A spectral lens filter attenuates more blue than red before the stock responds. The app includes a fixed +⅓ stop of exposure compensation and holds Lab Tech's recommendation constant when comparing on and off. RAW starts with camera white balance. D55 supplies a reference for estimating spectra, and a D50 lightbox illuminates the finished slide. Neither imposes a Kelvin setting on the photograph. For a view with no assisted color adjustment choose **Preserve as metered** or turn off Lab Tech. The filter and stock are saved with the recipe and are dormant outside Reversal.

[90 mm Ektachrome example with and without the filter](output/Ektachrome-81C.png) · [Greek fishing boats by TerryD](https://discuss.pixls.us/t/greek-fishing-boats/60317) · [Original and adaptations under CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)

## What runs locally

The [input stage](filmcomputer/photo.py) reads LibRaw-supported RAWs with camera white balance, highlight blending and a common exposure anchor. LibRaw's 16-bit output can limit headroom. JPEG, HEIC, PNG and TIFF use a conservative SDR interpretation. ICC conversions and system HEIC decoding can reduce precision. HDR gain maps, HDR output and fully calibrated per-camera spectral sensitivities are outside this build. The desktop writes 16-bit sRGB.

The [reference model](research/Materials.md) uses float32 image buffers, higher precision spectral integration, dye absorption, optical spread, halation, spatial development and deterministic granularity before print or direct viewing. Its 81 bands represent possible spectra given RGB. The actual incident spectrum is unknown. The [compiled path](filmcomputer/fast.py) interpolates spectral responses while retaining separate film, spatial and paper operations.

The [assistant](research/Intelligence.md) caches scene measurements, tries a grid of exposures, then refines the best candidate under bounds. It compares actual renders of sampled colors and tests whether alternative spectral assumptions change the decision. It can adjust exposure, paper, warmth and tint. Face evidence uses Apple Vision when available, with a local cascade and structural checks as fallback. The research runs fixed the fallback for reproducibility. The Vision path did not run successfully in the headless environment. The two detectors can make different decisions. A saved recipe freezes the applied recommendation.

### Installation boundary

This is a development build for this Mac. Keep the app alongside `env.sh`, `native/` and `filmcomputer/`. It reads the installed Python environment and external material data from `../pocketlab/.pocketlab-local/Proof-Map/stock-data`. The sample and public research photos are also external. In a linked checkout, export `FC_LAB` with the absolute path to the existing `.pocketlab-local` directory before running `bash native/build.sh`. The local app remembers that path. If the lab is in Documents, macOS may ask for access on first launch. No server or upload is required. See [environment variables](env.sh) and [profile and data credits](research/Materials.md). The profiles are supplied under CC BY-SA 4.0. A redistributable build would need dependency packaging and a distribution review.

### Stock history and rollback

Every new recipe names a stock revision such as `ektachrome100-v1` beside the exact renderer hash. See the [stock register](filmcomputer/stock_versions.json) for the change, evidence, external profile hashes, reference renderer and compiled implementation. A revision identifies a rendering. It does not certify a physical match. The reader checks the existing hashes for older recipes without names. A local experiment with an unknown reference hash is labeled `unregistered`.

From the project root, run the following in Bash to check an installed release and save its committed renderer and six external profile files privately. The snapshot command refuses to overwrite an existing copy. The printed directory ends with the Git commit ID. Keep this directory backed up with the corresponding Python environment. GitHub holds the code and checksums. It cannot restore missing external data on its own.

```bash
source env.sh
"$PY" -m research.stock_versions check
"$PY" -m research.stock_versions snapshot
```

To replay an older print, use the matching snapshot in a subshell. Substitute the saved commit ID and absolute file paths. Use a fresh destination and the same file type as the original export. Compare its SHA-256 with the original recipe's `export.sha256`. The live app, source photograph and saved recipe stay untouched.

```bash
source env.sh
(
  cd ".stock-archive/<commit>" || exit 1
  FC_DATA="$PWD/stock-data" PYTHONPATH="$PWD" "$PY" -m filmcomputer \
    /path/to/photo.raf /path/to/recovered.tif --replay /path/to/print.tif.film.json
)
```

### Private visual log

**Compare sampling** opens a 56 mm crop of revision 2 alongside the previous accepted rendering. **Compare stock grain** compares an experimental run with the accepted version that preceded it. To isolate the four slide strength adjustments, load revision 2 and the stock grain experiment at the same gate and Grain setting. The full frame has effects off. A standard log capture now uses revision 2. Add `--stock-grain` to capture the calibration experiment.

**Earlier slider trial.** The [Priority 2 study](research/Stock-texture.md) records a second set of crop recipes for the four slides. Choose **Compare grain** in the run history for the standard and trial settings. Both settings use the same registered renderer. Change the crop or film gate to check another part of the frame. The full frame keeps effects disabled.

**Experiment history.** Add `--experiment` to label an unreleased capture. Add `--isolate` to record native crops of grain, diffusion and halation one at a time alongside every standard proof. In **Run history**, choose **Inspect effects** to compare a plain crop with grain alone. Both sides have a separate effect selector at 56 and 90 mm. The test uses the same seed and the existing control values.

For an existing [slide comparison](research/Slide-character.md), run `"$PY" -m research.visual_log attach-sweep RUN_ID STUDY_DIRECTORY` with the six-digit replay number and the directory containing `measurements.json`. This attaches the pinned pairs to the run and tags it **Experiment**. **View exposure proofs** shows both slides at five exposure offsets with the Lab Tech off and on. The attachment checks the input and stock versions and stores the 20 proofs separately so the original log entry stays intact.

Open `calibration-private/index.html` in a browser. It works offline. Drag the divider or switch between **A only** and **B only**. Choose any two runs and stocks. **Match B stock** sets A to the same stock as B. With one run, the viewer starts on Neutral and E100. With multiple runs the viewer opens the latest comparison. Revision 2 and grain experiments start on a native crop. Run numbers identify comparisons. Stock revisions identify renderer versions, including unregistered experiments.

**Run history** lists change notes and stocks whose PNG checksums differ from the preceding run. Use **Load A** and **Load B** to recall a pair. **Difference ×4** magnifies differences between the displayed images so you can locate subtle changes. Its appearance depends on browser scaling and display conversion. Use the underlying files for quantitative measurements.

Each run records every material through the reference renderer. The overview uses a reduced input up to 1,920 pixels across the long edge with spatial effects off. The fixed crops come from the native decode with effects off and with the 56 mm and 90 mm gates. Neutral always bypasses spatial effects. Compare like settings at the same magnification. **Open PNG** opens the underlying 16-bit sRGB proof. These are visual checks on a familiar photograph. [Archive comparisons](research/Materials.md#using-film-archives) suggest further tests. The [physical validation protocol](research/Physical-validation.md) is deferred under [Nice to have](Film-Computer-Strategy.md#nice-to-have).

For each calibration change, run the following in Bash with a specific label and note describing the change and its purpose. Record the unchanged baseline first. The command always uses the pinned photograph, even when other samples are also under review.

```bash
source env.sh
"$PY" -m research.visual_log record --label "Candidate A" --note "Describe what changed, why and what to inspect."
"$PY" -m research.visual_log verify
```

The recorder checks the original and decoded pixels, fixes the input exposure, disables automatic adjustments and the 81C filter, and reuses the same crop geometry, spatial settings and seed. Each numbered folder holds its own change note, timestamp, Git base, stock revisions, exact recipes, profile and renderer hashes, PNGs and checksums. The viewer can show a rejected version after its code is gone. To reproduce or restore it, retain the matching code, profiles and environment as described under [rollback](#stock-history-and-rollback). For uncommitted experiments the Git base alone cannot reproduce the local changes.

On a **new installation only**, initialize a private log once before recording the baseline. Use the decoded image's top-left origin. Repeat `--crop` for each region, with a name, x, y, width and height in native pixels.

```bash
source env.sh
"$PY" -m research.visual_log pin /path/to/photo.3fr --crop Edge 100 200 640 480
```

The pinned file is a verified local copy. The entire directory is ignored by Git. Back it up privately alongside the renderer snapshots. The `verify` command checks the original and proof files and regenerates the page from the saved manifests.

### Command line

Run these from the project folder, substituting your own photo. Use `./film --help` for all controls. Replay checks the source and material hashes and uses the original implementation and size by default.

```sh
./film photo.raf print.tif --accelerated
./film photo.raf copy.tif --replay print.tif.film.json
./film photo.raf slide.png --material reversal --manual --film-ev -0.25
./film photo.raf slide.png --material reversal --slide-stock ektachrome100 --filter-81c --gate 90
./film photo.raf portrait.png --intent portrait --subject 0.36 0.12 0.22 0.24 --lock warmth
./film photo.raf study --compare --edge 1440
```

## Evidence and limits

| Check | Observed on this Mac |
|---|---|
| [60 development RAWs](results/Results.md) | 540 decisions across four materials and five changes to the negative solver. The full negative system applied 27 edits, held 12 and abstained on 21. Median solve time was 14.2 ms, excluding scene analysis. |
| [Stability](results/stability.json) | On 12 pilot scenes with ±0.10 EV perturbations, one of 24 trials changed intervention status. The largest film adjustment change was 0.047 EV. |
| [Render approximation](research/fast-checks.json) | Across 48 same-size comparisons the worst per-image 95th-percentile ΔE₀₀ was 0.076. This measures agreement with our model. |
| [Native proof and replay](results/parity.json) | On one 26 MP portrait, all 2,359,296 channel values of a native crop matched the reference PNG. Replay matched byte for byte. The quick preview's p95 ΔE₀₀ was 4.25 against a downsampled export. The settled preview measured 0.019. |
| [Desktop worker](results/desktop.json) | Median 23.5 ms for 11 warm slider requests at 1,160 pixels, excluding drawing. A fresh 45.75 MP RAW to fast TIFF took 3.98 s, above the 2 s target. CLI replay reproduced every TIFF pixel. |
| [Native rendering only](research/fast-native.json) | 0.95 s accelerated and 36.54 s reference on one 45.75 MP photo, excluding decode and file writing. |

The [individual decisions](results/decisions.csv) include each reason. [Detailed diagnostics](results/diagnostics.json) preserve scene evidence, settings, measurements and version hashes. The [proof folder](results/study) contains six views for each of 51 credited photos. Nine additional sources contribute measurements only. All 60 are development cases. The desktop uses a 1,440-pixel analysis input and the study used 960 pixels. Subject detection can vary with size.

**State-of-the-art performance remains an open question.** Comparing against digitized film curves provides a sensitometry check. Physical validation still requires matched negatives, prints and directly viewed slides with known lighting and processing. Synthetic narrow-band light tests showed substantial spectral error. The edit counts measure behavior. Independent photographers have yet to judge acceptance, lost intent, correction time or preference against strong alternatives on unseen shoots. The [Phase 0A blind study](phase0a/README.md) remains separate and unchanged. See the [validation protocol](Film-Computer-Phase-0.md).

The app has been built, signed locally and checked through the Swift transport, proof surfaces and actual worker. An offscreen macOS window test also checked 1:1 panning and 3200% pixel replication. The preview measurements above cover rendered pixels before the operating system draws the window.

### Reproduce the checks

Use Bash on this Mac. The full study commands regenerate local reports and proof sheets. The two Node scripts use the locally installed Sharp package. The complete reference runs can take several minutes.

```bash
bash native/build.sh
source env.sh
export FC_DETECTOR=cascade
"$PY" -m unittest discover -s tests -v
swiftc -parse-as-library -swift-version 5 -D SCALE_TEST -module-cache-path "$PWD/.work/swift" \
    native/Engine.swift native/Studio.swift native/Controls.swift native/VisualScale.swift \
    native/Workspace.swift tests/ScaleChecks.swift -o .work/scale-test
.work/scale-test "$FC_LAB/FilmComputerPublicRAWs/p02.raf"
swiftc -parse-as-library -swift-version 5 -module-cache-path "$PWD/.work/swift" native/Engine.swift tests/Bridge.swift -o .work/bridge-test
.work/bridge-test "$PWD/results/study/p02/A.jpg" "$FC_LAB/FilmComputerPublicRAWs/p09.cr3" "$FC_LAB/OriginalColor-III/raw/n10.arw"
"$PY" -m research.check_material
"$PY" -m research.check_fast
"$PY" -m research.check_fast --native
"$PY" -m research.library
"$PY" -m research.evaluate
"$PY" -m research.stability
"$PY" -m research.parity
"$PY" -m research.check_desktop
node research/proofs.cjs
node research/strips.cjs
"$PY" -m research.verify
```

### Updating the strategy

Edit [the Markdown master](Film-Computer-Strategy.md) and its edition date first. Rebuild the reading copy with `python3 research/build_strategy_pdf.py` on macOS using Python with ReportLab installed. The builder uses the study photographs and system fonts. Keep the PDF under `output/pdf` so relative links point back to this project. Use the Markdown links if your PDF viewer restricts local file access.
