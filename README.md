# Film Computer

**Source checkout** · See [Installation boundary](#installation-boundary) for the external Python environment and film profiles. Build the macOS app with `bash native/build.sh`. Links to the app, rendered photographs, study results and PDF refer to locally generated files.

**Start with the [master product and research strategy](Film-Computer-Strategy.md)** for the three pillars, decisions, benchmarks and parallel roadmap. The [PDF reading copy](output/pdf/Film-Computer-Strategy.pdf) reflects the same edition. This guide covers the working build.

**[Spectral exposure](experiments/light-path/README.md#spectral-exposure)** builds three images from 81 wavelengths, pixel by pixel. Move the cutoff or sample the same spot in all three records.

**[Inside a silver halide crystal](experiments/light-path/README.md#inside-a-silver-halide-crystal)** follows a photon into a single film grain. Tune the wavelength, switch between Portra 400 layers and watch silver atoms gather at a trapping site.

**[Through the emulsion](experiments/light-path/README.md#through-the-emulsion)** follows a moving beam through three separated layers of curved 35 mm film. Watch a different image form on each layer, then brush the finished print onto paper yourself.

**[Spectral film](experiments/light-path/README.md#spectral-film)** follows a pixel through 81 wavelengths, Portra 400 and an Endura print. Switch between two spectra that give the same input RGB and watch the print change.

**[One Frame](experiments/light-path/one.html)** traces one exposure from scene to print in 25 seconds. Tap to pause or drag across the frame to scrub.

**[From light to print](experiments/light-path/index.html)** follows one photograph through Film Computer in a one-minute interactive tour. Open the file locally and drag to rotate the layers, change film exposure or compare the finished print. See [the tour notes](experiments/light-path/README.md) for the renderer data behind each view.

**[35 mm](experiments/light-path/strip.html)** follows the same frame with just the filmstrip and controls. In Spectrum, choose Sky, Paint or Sea to compare the light reconstructed from each part of the scene.

**[Field 01 · Mac design concept](native/Concept/README.md)** explores a portable darkroom with one dial, interchangeable film cartridges and a live design guide. It builds as a separate app alongside the editor.

Open [Film Computer.app](./Film%20Computer.app) on Mac or build [Film Computer for iPad](native/iPad/README.md). Both start in Photographs. On Mac, choose **Sample** to open the [lamplit portrait by DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178). Press ⌘O or drop photographs on the window to work with your own files.

## Mac and iPad parity

**Archival vector-PDF slide stocks (6 additional Under Review reversal films).** Mac, Field, iPad, Android, and CLI now include six archival discontinued slide stocks extracted directly from native manufacturer vector PDFs and cross-validated against fresh-era Wolf Faust IT8.7/1 spectral archives (detailed in [research/Archival-slides.md](research/Archival-slides.md)): **Fujichrome Astia 100F** (`astia100f`, `AF3-149E`), **Fujichrome Provia 400X** (`provia400x`, `AF3-0213E`), **Fujichrome T64** (`t64`, `AF3-178E`, 3200 K tungsten slide — no enlarger or Lab Timing; renders cool cyan-blue under unfiltered daylight, warms toward neutral with Wratten `85B`, and renders neutral under 3200 K RAW daylight-gate `One-light`), **Kodak Ektachrome E100VS** (`e100vs`, `E-163`, 3-channel RGB MTF), **Kodak Kodachrome 25** (`kodachrome25`, `E-88`, 122% MTF adjacency peak), and **Kodak Kodachrome 200** (`kodachrome200`, `E-88`, RMS 16). All six live in [slide_stocks.py](filmcomputer/slide_stocks.py) and [slide_stocks_data.py](filmcomputer/slide_stocks_data.py) behind [catalog.py](filmcomputer/catalog.py), keeping all 13 released stocks and all 20 prior Under Review stocks bit-identical (`research.stock_versions check` 50/50 active+lightbox revisions), and are appended after existing entries in the iPad/Android catalog so saved edit indices never shift. Every stock supports **Lightbox** and **Lab Scan** views, all seven spectral lens filters, Stock Lab, Lab Tech, Scan workspace (`filmcomputer.photo.2`), and `.film.json` replay.

Verification passed across `research.stock_versions check` (50/50 revisions, zero drift on all 33 prior stocks), Python unit tests (`test_archive_slides`, `test_review_stocks`, `test_slides`, `test_slide_view`, `test_scan_baseline`, `test_stock_picker`, plus 397/397 non-E100-offline tests across `tests/`), cross-platform Python/C++ parity (`native/iPad/verify.py` across all 39 stocks including Lightbox/Lab Scan, Stock Lab, lens filters, Lab Tech, and Scan M1–M5 — `0.0` max error on all 6 new slides), Mac (`bash native/build.sh` + `Bridge.swift`), Field (`bash native/build-field.sh`), Android (`android/prepare.sh` + `testDebugUnitTest`), iPad Pro Simulator `PadChecks` (53/53, including 39-stock render, 26 Under Review stocks with CPU/Metal parity, and 11-slide Scan M3 parity), and signed Release iPad build (`xcodebuild -configuration Release`). Installing the Release build on the paired `Duo’s iPad 11` timed out over Wi-Fi (`NWError error 60`), so physical iPad installation, touch, and display checks remain unverified.

**Scrollable Vernier scale and darkroom UI parity.** Mac, iPad (Develop and Stock Lab), and Android now replace the edge-clamped five-stop ruler and competing clickable range rail with a single continuous scrollable **Vernier tape** (`VernierTape` in [Brand.swift](native/Brand.swift) and `DarkroomRuler` in [Components.kt](android/app/src/main/java/studio/filmcomputer/android/ui/Components.kt)): 10 decimal subdivisions per fine stop under an optically centered symmetric coral index needle, unclamped drag across the full range (`±3 EV`, `±2 EV`, `±0.60`, `±0.45`, and Stock Lab parameter bounds), Mac two-finger trackpad and scroll-wheel scrolling (with Shift 4× precision and grouped undo), tap-to-tick with major-stop snap, non-overlapping flanking step chevrons, haptic detents, and a slim **read-only** `VernierRangeBar` position indicator beneath it. Shared darkroom tokens (`FilmIdentity.signal`, `surround`, `panel`, `silver`, `rule`) retire Mac’s orphaned amber accents and enforce WCAG AAA black-on-coral contrast on filled primary buttons. `CalibratedScale` replaces bare system sliders across Film Finish, Stock Lab wavelength, Filter Data Sheet Kelvin (`All 7` filter toggle + narrow-sheet responsive layout), and Mac Lab Tech metering. Both platforms now share responsive stacked Stock Lab layouts below 920 pt, 8-handle Crop editors with fixed Swap aspect matching, collapsible `Under Review (20)` stock sections, `My Stocks` deletion, unified `square.3.layers.3d` Stock Lab iconography, `Film format` naming, `50%` Compare wipe defaults, and consistent `Manual / Lab / Total` readouts; Mac adds Immersive mode (`⇧⌘F`), 3-photo Roll cover cards, density stepper, precision parameter popover, live Finish detail preview, and `Spot-meter here`, while iPad adds a direct Lab Tech toggle dot, portrait roll-header separation, `Crop` active tint, and Singles pick flags. Android Develop, Stock/Finish, Filter Data Sheet, Stock Lab, and Crop sheets were updated to match. No stock calibration, renderer, or `.film.json` recipe format changed.

Verification passed across Mac (`build.sh`, `ScaleChecks`, `StockLabChecks`, `ScanChecks` M1–M9, `Bridge`, `research.stock_versions check` 38/38), Field (`build-field.sh`, `FieldChecks`), cross-platform Python/C++ parity (`native/iPad/verify.py --raw` across all 33 stocks + Scan), iPad Pro 11-inch iOS 26.5 Simulator (`PadChecks` 53/53, `PadGestures` 11/11), and Android (`testDebugUnitTest`, `compileDebugKotlin`, `android/build.sh`). The signed Release iPad build installed on the paired 11-inch iPad Pro (`Duo’s iPad 11`), which was locked for launch; the merged Android Debug APK installed in place on the connected Android device (`192.168.75.202:5555`). Physical touch, trackpad scroll feel, and on-device display checks remain unverified.

**Scan workspace, proofs, presets, contact-sheet sync, lighting groups & batch export (`filmcomputer.photo.2`).** Both Mac and iPad provide an independent post-development **Scan** workspace (`ScanStudio` on Mac, `ScanDeck` on iPad) sharing the compiled C++17 Scan kernel ([ScanKernel.hpp](filmcomputer/ScanKernel.hpp)) and shared Swift models ([ScanModel](native/ScanModel.swift), [ScanScopes](native/ScanScopes.swift), [ScanPresets](native/ScanPresets.swift), [ScanHistory](native/ScanHistory.swift), [ScanBatch](native/ScanBatch.swift), [ScanLightingGroups](native/ScanLightingGroups.swift), [ScanBatchExport](native/ScanBatchExport.swift)). Lightbox stays untouched as a viewing reference, neutral defaults route directly to unmodified legacy `filmcomputer.photo.1` renderers with all 38 stock register hashes intact, and active Scan finishes write strictly validated `filmcomputer.photo.2` recipes with CLI replay parity. Both platforms share full Tone (including clipping warnings, roll-off, Fade/Glow and 6 non-cumulative tone profiles), Slide & Negative Color (global balance, neutral sampling, suggested balance, 3-way tonal color with mask preview, 4 color treatments), synchronized 4-output negative comparison (with separate undoable Lab Tech re-evaluation and Experimental Stock Lab dye controls documented in [research/Dye-Controls-Study.md](research/Dye-Controls-Study.md)), native-scale Manual Detail with full optical+detail crop-edge padding, darkroom Scopes (histogram, tone curve, waveform, RGB parade, vectorscope, color-by-brightness), movable native loupe and neutral surround, persistent drag-coalesced history & local Named Proofs with Pin & Compare (`Side by side` / `Stacked` / `Wipe`), portable `filmcomputer.preset.1` Finish Presets (`.fcpreset.json`), contact-sheet primary editing with Hold Bypass, Copy/Paste, Sync, Relative Adjust, Match Reference Finish, protection masks and single-step group Undo/Redo, opt-in Roll Analysis by Lighting Group ([research/Lighting-Groups-Study.md](research/Lighting-Groups-Study.md)), and atomic multi-frame Batch Export with safe naming, paired unadjusted/finished proofs, cancellation cleanup and per-frame relink/retry recovery. Platform-native differences remain intentional: Mac uses the local Python worker with Fast/Reference export and desktop file panels; iPad runs on-device C++/Metal with bounded export concurrency, Files folder access and system Share sheet. `research.stock_versions check` (38/38), Python unit tests (131 tests, 130 passed / 1 skipped), cross-platform Python/iPad C++ `native/iPad/verify.py` (33 stocks × 4 outputs + Scan M1–M5, 0.0 max error on standard/detail/tile checks), Mac Swift checks (`Bridge`, `StockLabChecks`, `ScaleChecks`, `ScanChecks` M1–M9), full iPad Simulator `PadChecks` (52/52), and signed Release installation and launch on a paired 11-inch iPad Pro (M5) all passed; interactive physical touch/display verification on hardware remains unverified.

**E100 lens filters.** All six independent versions now measure filtered light against the same unfiltered D55 reference. This preserves the color of all seven warming and cooling filters in Lightbox and Lab Scan. The bare lens and released versions are unchanged. Existing edits marked **Legacy filters** keep their original appearance on reopen and export. Change the filter to use the corrected version, or remove and reapply it to keep the same glass. Undo restores the previous edit.

Mac and iPad Simulator checks covered filter strength and direction, replay and undo. The signed Release with the filter fix installed and launched on the paired iPad. Physical display comparisons remain unverified.

**Film stock → Version** switches the current photograph between available versions on Mac and iPad. Choose the version marked **default** to return to the released stock. New Ektachrome 100 edits still start at **v3 · Lightbox**. The picker also covers Portra 400, Original 01, Provia 100F, Velvia 100, Velvia 50 and Kodachrome 64. Earlier recipes keep their grain and viewing settings. Independent E100, point grain and stock grain experiments stay with the frame when a roll changes stock.

Both apps offer [six independent E100 versions](#independent-e100-in-the-editor) when the local calibration is installed. The Mac editor and iPad simulator passed switching, inspection, export and replay checks. The simulator also exercised returning from R17 and R16 to v3. The signed Release installed and launched on the paired iPad. Pixel comparisons on physical hardware remain unverified.

**Film Computer identity.** Mac and iPad share the [five-ray mark and controls](native/Brand.swift). White underlines show the active view. A light and dark outline identifies the current proof or frame. Coral highlights the value being edited, batch selections and frames that use a different stock from their roll. The angled ruler handle ends in a vertical line at the exact value. Stock colors, filter glass and wavelength curves keep their photographic meaning.

The Mac icon has a desktop inset. iPadOS masks the full-bleed icon. Field uses a single dark ink on its light case. The main photograph matched pixel for pixel in before-and-after Develop captures on Mac and iPad Simulator. Files and Photos passed on a clean iPadOS 26.5 simulator. The picker check stalled on iPadOS 27 Simulator. The Release build installed on the paired iPad, which was locked for launch. Physical touch and display checks remain unverified.

**Zoom and pan** keep the proof visible during gestures. The iPad develops padded tiles from one unpacked Bayer sensor when the layout and white balance permit. Other RAWs use the full decoder. Wide grain filters use all their weights on iPad Metal and the existing CPU fallback on Mac. If memory is tight on iPad, a Preview label stays visible until you reframe or edit. Stock settings, recipes and export are unchanged. Mac checks and iPad simulator tests covered pixel agreement, zoom and split detail. The paired iPad completed repeated native zoom and pan renders on a 102 MP RAW and launched the Release build. Refining nearly the entire frame can still take several seconds. Physical touch gestures were not tested.

**Camera Exposure** is the RAW default on Mac and iPad. A new RAW starts at **0 EV** with **Auto exposure** and **Lab Tech** off. The number shows your manual adjustment. The selected film can still change brightness and contrast.

Click the **Exposure** number on Mac or tap the active **Exposure** control on iPad. **RAW details** identifies the tone curve or gain in use and shows the camera’s recorded exposure compensation when available. The app never applies capture compensation again. **Linear RAW** skips the camera profile. **Auto exposure** temporarily replaces either starting point with scene metering.

**Reset exposure** restores Camera Exposure, 0 EV and Auto off for the current frame in one undoable step. It keeps the film, crop, finish, Lab Tech settings and other controls. Saved edits stay in place until you choose to reset them.

On first open, both libraries refresh RAW edits that lack an exposure mode and discard their cached decisions. They retain manual offsets, crops, film choices, finish and saved Auto switches. For edits from before the Auto switch, the implicit meter and default negative Lab Tech turn off. A chosen Lab Tech intent, subject, locks or slide assistance remain in effect. Loading an older recipe still uses its original linear or metered input.

**X2D 100C Camera Exposure** uses the same [tone curve](filmcomputer/camera_profile.py) on Mac and iPad. It replaces the old fixed +2 EV for new 3FRs and saved Camera Exposure settings at 0 EV without Auto, a lock or a saved decision. Manual exposure adjustments, locked exposures and old recipes keep their previous rendering. Choose **Reset exposure** to use the current profile at 0 EV. Other camera profiles and all film stocks are unchanged.

Mac and iPad Simulator checks covered profile switching, reset, undo, library migration, legacy replay, native zoom and TIFF samples. The simulator replayed old and new Mac recipes on three X2D files. Native RGB values agreed with Mac to within 0.000001 at 19,995 sampled pixels. The signed iPad Release built successfully. The paired iPad disconnected after the zoom update, so installation and testing of the profile update on hardware remain pending.

**[Independent CineStill 800T](research/Independent-800T.md)** is a separate Python study with eight preserved revisions. R8 tests how light moves through the coating before reflecting. Both apps and the production CLI continue to use v5 for previews, export and replay. The research archives are separate from app recipes. The Mac rebuild and renderer bridge, 33-stock Python and iPad C++ comparisons, and all 29 iPad simulator tests passed, including the reference RAW. The Release app installed and launched on the paired iPad. Pixel comparisons on physical hardware remain unverified.

**[Slide 1 · E100](spec/)** publishes the Film Computer reference and an independent offline reader. The Mac and iPad apps keep their existing stocks, recipes and file formats. The iPad C++ renderer ran the cross-platform checks on Mac, including both E100 views. The Release app installed and launched on the paired iPad. Hardware pixel comparisons and on-device browser checks remain unverified. The new `.fcslide` exchange belongs to the standalone examples.

**[Independent E100 R11–R17](research/Independent-E100-R17.md)** are the offline references for the later experiments. R16 tests layer interactions and R17 extends highlight development. The Mac and iPad editors retain v3 Lightbox, all existing controls and earlier recipe identities. The pinned log covers both viewing modes for every revision. Both signed builds, Mac GPU tests and iPad host comparisons across 33 stocks passed. The local app builds used the newer Camera Exposure code at `760ad84` and the research history to preserve existing controls. The Release iPad build installed and launched on the paired device. Interaction and physical-device export were not tested. A later input-only comparison against `8fb82fb` verifies the new X2D camera curve separately. Auto stays unchanged in the two study frames.

**[Independent E100 R10](research/Independent-E100-R10.md)** compares two offline experiments. R10A keeps R8 development and changes how camera light reaches it. R10B uses the Film Computer slide process with an independent Kodak profile. Both are research-only. The Mac and iPad editors retain v3 Lightbox, earlier recipe identities and all existing controls. The private visual log covers both views. The Mac build, Mac GPU suite, Release iPad build and host renderer comparisons passed, including the released E100 paths. The paired iPad received a Release build based on main at `c4628b0` with the two research registry entries, preserving the newer RAW exposure and zoom changes. The device was locked at launch, so physical interaction remains unverified.

**[Independent E100 R9](research/Independent-E100-R9.md)** separates initial silver formation from later growth. It comes closer on one Kodak red-to-green measurement. [R8](research/Independent-E100-R8.md) performs better on the green-to-blue comparison, and [R5](research/Independent-E100-R5.md) still leads on target grays. Both candidates preserve [R7’s neutral response](research/Independent-E100-R7.md) and [R6’s dye spectra](research/Independent-E100-R6.md). These revisions and [R2–R4](research/Independent-E100-R2.md) are research-only. The CLI, viewer and Slide 1 verification ran on Mac. Neither app exposes R9. Mac and iPad retain their existing E100 renderer, controls and recipe hashes. Both signed builds passed verification. The iPad C++ renderer passed host comparisons against Mac across 33 stocks, including the released Lightbox and Lab Scan paths. The Release build installed and launched on the paired iPad.

**[E100 · Stock reference 001](spec/)** is a separate offline prototype. Its seven color and tone checks use Film Computer’s double-precision reference. The iPad C++ renderer on Mac matched the accelerated Mac slide checks. On the seven patches its largest linear RGB channel difference from the double-precision reference was 0.001024. Both apps retain their existing stocks and recipes. The Release app installed and launched on the paired iPad. The browser sheet and its draft .fcslide files were tested on Mac only.

**Android camera** now keeps the preview, framing guides and tap-to-focus aligned in both landscape directions. The 65:24 guide follows the physical shot even with display rotation locked. The camera records orientation at shutter time. Mac and iPad editing and recipe behavior are unchanged. Android geometry and shader checks used simulated rotations. Live camera checks and physical iPad installation remain unverified.

**Slide view** is available in **Film finish** and **Stock Lab** on Mac and iPad. New reversal edits start in **Lightbox** with Lab Tech off. Existing slide edits and recipes without a view keep **Lab Scan** and their saved assistance. Both views share the same film, manual adjustments and metering decision through inspection and export. The Mac reference, Metal, iPad CPU and simulator checks cover all four stocks. The Release build installed on the paired iPad. The device was locked, so launch and physical gestures remain unverified. The Android interface retains its existing viewing behavior.

Both editors share [Spectral filters](native/SpectralFilters.swift) across all film stocks (off by default). On both Mac and iPad, open the film name on the deck to access **Film stock** and **Film finish** together (side by side in landscape on iPad matching Mac, tabbed `Film stock` / `Film finish` in portrait or stacked widths). Both use the same compensated Wratten transmission tables normalized to each stock's reference white (D55 for daylight stocks, 3200 K for CineStill 800T), including for Stock Lab. Legacy Reversal `81C` recipes retain their original renderer identity. The data sheet icon in the filter header opens the shared interactive [Filter data sheet](native/FilterDataSheet.swift) (spectral transmittance/density curve with wavelength scrubbing and stock sensitivity overlay, rotatable 3D optical path with live color-temperature beam, and 400–700 nm tabular reference with provenance) on Mac, Field and iPad without altering the mounted filter unless **Mount** is clicked. Tap, drag, exchange and removal were exercised in iPad Simulator. Physical iPad gestures remain unverified.

**Lab balance (`Balanced` | `One-light`)** sits inside **Film finish** on both Mac and iPad (and via `--one-light` on the CLI). For daylight stocks, **Balanced** (default) preserves camera as-shot white balance, leaving all existing edits and frozen stock hashes unchanged. For **CineStill 800T** on RAWs, **Balanced** decodes on the fixed daylight gate (`use_camera_wb = False`, `use_auto_wb = False`) and applies per-frame **Lab Timing (40%)** after development using the RAW's `daylight_wb / camera_wb` Rec.2020 ratio (`scene_wb`, removing 40% of the scene shift and leaving 60% of the tungsten shift, fluorescent tint and crossover intact); on non-RAW JPEGs/HEICs/PNGs/TIFFs without `daylight_wb` metadata it falls back to a 4050 K enlarger balance (the perceptual mired midpoint between 3200 K and D55). **One-light** (RAW only; disabled on non-RAWs with a *"Requires RAW"* note) uses fixed daylight white balance decode across all stocks and switches CineStill 800T's enlarger to strict 3200 K (`0%` timing). Active `One-light` and mounted lens filters appear in the stock subtitle on the deck and are saved in `.film.json` recipes (`one_light` omitted when false; `scene_wb` recorded only on lab-timed RAW recipes).

**Output (`Endura` | `Crystal Archive` | `Kodak 2383` | `Lab Scan M`)** sits beneath **Lab balance** inside **Film finish** for all six color negatives on Mac, Field, iPad and Android, and via `--paper` on the CLI (`endura`, `crystal_archive`, `kodak_2383`, or `lab_scan_m`). Every negative stock defaults to its stock-native output (omitted from saved recipes when active, and reset automatically when switching stocks): **Portra 400**, **CineStill 800T** and **Ektar 100** default to **Endura** (`kodak_portra_endura`); **Pro 400H** defaults to **Crystal Archive** (`fujifilm_crystal_archive_typeii`); **Vision3 250D** defaults to **Kodak 2383** (`kodak_2383`, theatrical motion-picture print); and **Aerocolor 125** defaults to **Lab Scan M** (ISO 5-3 Status M spectral densitometry with exact 3×3 Jacobian dye unmixing, midtone slope normalization, DIR undo, datasheet-solved ColorChecker matrix and Stephen Hill's ACES RRT+ODT curve pinned to exact `0.18` middle gray). Non-default outputs show a short badge on the deck (`Endura`, `CA II`, `2383`, `Scan M`). All four outputs share Stock Lab, Lab Tech, spectral filters, One-light, Lab Timing and `.film.json` recipe replay (`paper` field). On iPad and Android each negative embeds all four output calibrations inside its single `.fcp` file (`.fcp` schema `0x4643500A`, sharing the global spectral reconstruction mesh once in `shared.fcp`).

**Under Review stocks (20 additional datasheet-proven emulsions)** sit under a dedicated **Under Review** section across Mac, Field, iPad, Android and CLI (and display an `Under review` tag in the deck subtitle), keeping them clearly separate from the 13 released stocks while using the same physics and darkroom controls. The 20 stocks comprise 19 color negatives — **Gold 200** (`gold200`), **Portra 160** (`portra160`), **Portra 800** (`portra800`), **Ultramax 400** (`ultramax400`), **Superia X-Tra 400** (`superia400`), **Fujifilm C200** (`fujic200`), **Vision3 50D** (`vision3_50d`), **Vision3 200T** (`vision3_200t`), **Vision3 500T** (`vision3_500t`), **Natura 1600** (`natura1600`), **Superia Reala** (`reala100`), **Pro 160S** (`pro160s`), **Pro 160C** (`pro160c`), **Eterna 500T** (`eterna500`), **Eterna Vivid 500** (`eterna_vivid500`), **Agfa Vista 100** (`agfa_vista100`), **Vericolor III** (`vericolor3`), **EXR 100T 5248** (`exr_100t`) and **Eastman 5247 II** (`eastman_5247`) — plus **Velvia 50** (`velvia50`, Reversal with both **Lightbox** and **Lab Scan** views using its published Status A D-min clear base at 71.65% D50 transmission). Each negative defaults to its stock-native output (`Endura` for Kodak C-41 and Agfa Vista 100; `Crystal Archive` for Fujifilm C-41; `Kodak 2383` for Vision3, Eterna, EXR 100T and Eastman 5247 II) and supports all four outputs, Stock Lab, Lab Tech and all seven spectral filters; the six 3200 K tungsten cinema stocks (`vision3_200t`, `vision3_500t`, `eterna500`, `eterna_vivid500`, `exr_100t`, `eastman_5247`) share per-frame 40% Lab Timing (4050 K non-RAW fallback) and RAW One-light 3200 K enlarger balance. All 20 live in [review.py](filmcomputer/review.py) behind [catalog.py](filmcomputer/catalog.py), leaving all 13 released stock hashes, paper/balance/slide-view fingerprints and earlier recipes bit-identical, and are appended after existing entries in the iPad/Android catalog so saved edit indices never shift. The mobile bundle uses compact deduplicated `.fcp` schema `0x4643500A` with one shared `shared.fcp` (`0x46435331`) for the global spectral reconstruction mesh and lens filter curves, embedding each negative’s four output calibrations (~12 KB) inside its single `<stock>.fcp` while rebuilding 1D film/paper curves and 3D transmission/display LUTs on load in C++—shrinking all 33 stocks × 4 outputs from 108 files (~182 MB) to 34 `.fcp` files (**15 MB raw**, **6.7 MB compressed** in the Android APK after dropping `noCompress` on `.fcp`, with automatic pruning of legacy per-paper sidecars on Android upgrade; **26 MB** total Release `FilmComputerPad.app` and **72 MB** Android Debug APK). Cross-platform Python/C++ parity across all 33 stocks × 4 outputs including Velvia 50 Lightbox (`native/iPad/verify.py`), Python unit tests (150/150), `research.stock_versions check`, Mac/Field Swift checks (`Bridge`, `ScaleChecks`, `StockLabChecks`, `Field`), Android unit tests and in-place Debug APK install on Galaxy S24 Ultra, iPad Simulator `PadChecks` (29/29, Metal parity max 1 LSB across all 33 stocks), and Release iPad installation and launch on an 11-inch iPad Pro passed; physical touch gestures on iPad and interactive on-device Android runtime remain unverified.

**Additional color stocks (`pro400h-v1`, `ektar100-v1`, `vision3-250d-v1`, `aerocolor125-v1`, `fp100c-v1`)** expand the picker across Mac, Field, iPad, Android and CLI without altering any of the eight frozen existing stock hashes or saved indices (appended after existing entries in the iPad/Android catalog). **Fujifilm Pro 400H** (`--negative-stock pro400h`), **Kodak Ektar 100** (`--negative-stock ektar100`), **Kodak Vision3 250D** (`--negative-stock vision3_250d`) and **Kodak Aerocolor IV 125** (`--negative-stock aerocolor125`, clear-base maskless C-41) sit under **Negative**. **Fujifilm FP-100C** (`--material instant`, optional `--instant-stock fp100c`) sits in its own **Instant** group as a direct D50 peel-apart positive print (omitting Paper controls, matching Reversal/Original). All five use published spectral sensitivities, dye spectra and sensitometric curves with MTF-fitted optical spread and pixel-area grain in [emulsions.py](filmcomputer/emulsions.py), full Stock Lab and Lab Tech parity, and exact `.film.json` replay. Cross-platform Python/C++ parity (0.0 max error), CPU/Metal parity (max 1 LSB), Mac/Field Swift checks, Android unit tests and Debug APK, iPad Simulator `PadChecks` (27/27), and Release iPad installation and launch on an 11-inch iPad Pro passed. Physical hardware gestures on iPad and on-device Android runtime remain unverified.

**CineStill 800T** (`cinestill800t-v5`; prior `cinestill800t-v1` through `cinestill800t-v4` retained in `filmcomputer/stock_versions.json`) is available alongside Portra 400 under Negative on Mac, iPad and the CLI (`--negative-stock cinestill800t`). Both platforms run the same Cs41 sensitometry, Vision3 500T spectral sensitivities/dyes/base, 3200 K tungsten emulsion with per-frame Lab Timing (40% on RAWs, 4050 K non-RAW fallback) on Portra Endura, Kodak 5219 MTF spread/adjacency, 81-band spectral layered-transport halation (Beer–Lambert stack with oblique capture and an 8-term multi-bounce separable Fresnel/TIR ring plus diffuse pressure-plate bounce PSF, where the global default `1.0` finish baseline maps directly to `1.0×` physical return `32.3%` red / `3.4%` green, in [halation.py](filmcomputer/halation.py)), pixel-area grain, Stock Lab (including spectral-halation LUT rebuilds on sensitivity edits), Lab Tech and `.film.json` recipe replay (`negative_stock`, `scene_wb`). New edits on Mac, iPad and CLI default all three finish controls (`grain`, `halation`, `diffusion`) to their `1.0` mathematical baseline while existing saved edits preserve their prior values (and legacy CineStill edits migrate `halation / 0.7` once on load so they render identically). On iPad it is appended after existing stock entries so saved edit indices remain unchanged while appearing beside Portra 400 in the picker. Cross-platform C++/Mac parity, Metal parity and real-RAW recipe replay were verified on Mac and iPad Simulator; physical iPad hardware remains unverified.

**Crop** is beside Fit on Mac and beside Export on iPad. Drag a corner to resize or drag inside to move. Choose Free, Original ratio or a preset, and use the arrows to swap width and height. For supported RAWs choose **As shot · RAW** to restore the embedded camera frame. The editor prefers LibRaw’s user crop over the default inset and accounts for orientation. The Mac metadata reader targets the lab’s LibRaw 0.22.2 wheel. If no distinct framing is available, use a preset. Reset restores the full decoded image. Apply saves one undo step per photograph.

Crops are optional normalized rectangles in the recipe, applied after development. New RAW imports start with the embedded camera frame when available. Other imports start full-frame. Reopening or importing an existing photograph preserves its edit, including a full-frame reset. Metering and grain stay anchored to the original. Previews, inspection and exports show the selected area. The original RAW is never rewritten. RAW import and reset checks cover Mac and iPad Simulator. Build 7 was installed and launched on an 11-inch iPad Pro. Crop gestures on physical hardware remain unverified.

One photograph opens directly in Develop. Several new photographs form a roll. The roll holds a default film. Frames keep independent edits, metering, picks and in-session undo history. Select frames to set film, relink diverged frames back to the roll stock, group them into a new roll or return them to Singles. Changing the roll stock preserves individual overrides unless you choose **Apply \<stock\> to all frames** (from the roll stock picker, the iPad overrides sheet, or the Mac contact-sheet menu). When a frame diverges in Develop, you can either **Use roll stock** to relink it or **Make \<stock\> roll default** to promote that stock to the roll while relinking the current frame and keeping other independent overrides. **New roll** lets you name the roll, choose its starting stock (inherited by new imports; existing singles keep their current look), import directly, or pick singles from a thumbnail grid. **Rename roll** opens a focused darkroom popover or compact sheet with a roll strip preview and whitespace trimming on both platforms (via the roll title or a roll cover's context menu). On Mac, click the grid (⌘L) to return, the frame count to open the filmstrip, or the flag (⌘F) to pick. Option and the arrow keys move between frames.

Both editors offer Stock Lab, Lab Tech, an always-fine visual strip with edge reveal and a full-range overview rail, split detail (hidden by default on both platforms; toggle manually beside 1:1), a comparison wipe, four-way comparison, exposure test strips and full-size JPEG, PNG and TIFF export. Each uses Metal previews with CPU fallback. Both apps use the same icon artwork and share Swift code for Stock Lab and roll records in [FilmModel](native/FilmModel.swift), [StockLab](native/StockLab.swift) and [StockFigures](native/StockFigures.swift). On iPad, double-tap and Fit/1:1 zoom transitions interpolate factor and offset together so the visible frame and cropped canvas stay locked to the photograph's aspect ratio. The always-fine strip, full-range rail, zoom transition and roll UX changes were checked on Mac and iPad Simulator; physical iPad hardware gestures and memory limits remain unverified.

Mac references originals in place and saves its index under Application Support/Film Computer. Keep those files available. Removing a frame from the library leaves the original on disk. iPad imports a local copy from Files or Photos. Libraries, named stocks and picks are local to each device. To transfer a look, open the same original and load its exported recipe. A recipe carries the custom stock and saved decision. Decoder and face detection differences can affect fresh metering.

New TIFF edits use the same Image I/O and ColorSync decoder on Mac and iPad for files up to 200 MP (and camera RAWs up to 200 MP active / 240 MP sensor; display SDR images up to 200 MP, with 1440-pixel compact preview decoding on iPad above 40 MP). It converts tagged pixels directly to floating-point linear Rec.2020, composites transparency over white and accounts for orientation. TIFFs remain display-limited. The decoder cannot restore clipped highlights or undo an unknown Phocus tone curve. A synthetic 16-bit Display P3 gray ramp retained 65,536 distinct levels on Mac, compared with 256 through the previous desktop ICC conversion. This measures import precision only. Final prints still use sRGB.

Earlier saved edits and recipes without the `wide_tiff` setting use each platform’s previous decoder. New iPad previews average pixels during import to limit memory, while Mac resizes the native buffer with Lanczos. Native exports use the same full-resolution decode. The iPad simulator checks tagged color and adjacent 16-bit values. A 102 MP synthetic TIFF was checked on Mac. Physical iPad memory limits remain unverified.

Mac adds automatic bracketing, background full-size refinement and reference proof commands. Both Mac and iPad export JPEG using the compiled C++ renderer (with Stock Lab variations on Mac keeping the reference path); Mac also offers Fast PNG, Fast TIFF, and Reference PNG/TIFF exports. iPad uses a memory-bounded working image, requests native detail on zoom and offers the system share sheet. Both export panels let you omit the recipe. Include it to replay an edit on another device. Check both apps when changing either one. Run the Swift checks below, the [iPad checks](native/iPad/README.md) and the cross-platform renderer comparison after rebuilding the material bundle.

The [spectral exposure study](experiments/light-path/README.md#spectral-exposure) runs offline alongside both editors. Playback, wavelength selection and spot readings passed in the desktop browser and iPad simulator WebKit. Both native apps rebuilt, the Release app installed and launched on the paired iPad, and renderer comparisons passed across 33 stocks. Browser gestures on the physical iPad remain unverified. No stock or recipe changed.

The [light path tours](experiments/light-path/) run separately from both native editors and leave stocks and recipes unchanged. Desktop and 11-inch iPad Pro simulator browsers passed all five Spectral film stages and all four Through the emulsion scenes, including camera rotation, sample changes and wavelength selection. Both showed the beam leaving an image on each of three separated sheets. Playback with a single wavelength, keyboard painting and clearing the print passed on both. Both also passed playback, rotation, wavelength selection and switching between grain and lattice views for all three layers in Inside a silver halide crystal. Both native builds and renderer parity checks across 33 stocks passed. The Release app installed and launched on the paired iPad. Browser gestures on physical hardware remain unverified.

[Four-way comparisons](results/Prints.jpg) · [Material study](results/Materials.jpg) · [Manual test strips](results/Test-strips.jpg) · [Photographer credits](results/credits.json)

The [26 MP reference print](results/sample/Portrait.png) and [its recipe](results/sample/Portrait.png.film.json) were developed from the sample portrait. To inspect this exact decision, choose **Sample** and **Load recipe**. The portrait by DanielLikesDT and this film-rendered adaptation are shared under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). The 16-bit PNG is about 145 MiB.

## Try one photograph

1. Click the stock name at lower left. Use **Frame** and **Detail** to compare films grouped by family. **Negative** holds Portra 400, CineStill 800T, Pro 400H, Ektar 100, Vision3 250D and Aerocolor 125, each defaulting to its stock-native output (`Endura`, `Crystal Archive`, `Kodak 2383`, or `Lab Scan M`). **Reversal** offers Lightbox and Lab Scan for slides. **Instant** holds Fujifilm FP-100C peel-apart positive prints. **Original 01** is an authored positive material. **Neutral** gives you an independent display baseline.
2. In **Develop**, click or drag on the photograph to move the white brackets. The visual scale shows five working previews of that area. Moving the brackets leaves Lab Tech’s subject and the exported framing unchanged.
3. Choose **Exposure**, **Paper**, **Warmth** or **Tint**. The five linked crops always show fine steps around the current window (`0.50 EV` for exposure and paper, `0.10` for warmth, `0.05` for tint). The coral marker follows the edit and the window stays steady while moving within interior stops. Selecting an outer edge crop applies it and shifts the window by one step to reveal more range until the limit. Hover over a crop to preview it on the whole photograph. Move away to return, or click to apply. Positive paper EV darkens a print. Paper is available on negatives.
4. Drag or scroll the continuous Vernier tape (two-finger trackpad swipe or scroll wheel on Mac; hold Shift for 4× precision) to move smoothly across the full range (`±3 EV`, `±2 EV`, `±0.60` or `±0.45`) under the fixed coral index mark, tap ticks directly, or use the flanking chevrons to step by one fine increment. The slim range bar beneath the tape shows your current position and five-crop window across the full range; releasing outside the visible window recenters the five fine crops. Left and right arrows move exposure by 0.10 EV or color by 0.01. Shift with either arrow moves 0.01. Click the active control to enter an offset, zero it or pin the total across film changes. Undo (⌘Z) and redo (⇧⌘Z) follow edits to the open photograph.
5. **Lab Tech** separates your offset, its contribution and the total for the selected control. Click the dot to toggle assistance. Click the heading or readings for the decision, intent and locks. To guide metering, choose **Mark subject** and click an important area. **Silhouette** and **Preserve as metered** protect the starting balance.
6. **Compare** shows neutral and film with assistance off (A and B) and on (C and D). All four use the same starting exposure and keep applicable manual controls. **Film** and **Lab Tech** each offer a draggable divider. **Test strips** gives three full-frame exposure choices at ⅓, ½ or 1 EV intervals. Mac also offers Auto. Click one to adopt it. White and black percentages estimate how much of the display is near each limit. They cannot tell you how much detail the sensor captured.
7. After a pause, **Develop** and **Without assist** (⌘B) refresh from a full-size accelerated render. **Final proof** (⇧⌘P) fits a reference render to the window. Zoom, inspection and hovering leave the active recipe intact. To export an unassisted version, turn off Lab Tech.
8. **Export** writes the current edit at native size and, by default, a matching `.film.json` sidecar. Choose **JPEG**, **Fast PNG** or **Fast TIFF** for the compiled path (matching iPad export; Stock Lab JPEGs use the reference path), or **Reference PNG** / **Reference TIFF** for the full research model. Use a new filename each time. Open the same original and select **Load recipe** to restore the settings.

## Stock Lab

Open a photograph, click the film name at lower left and choose **Open in Stock Lab…**. Pick a film first if Neutral is selected. Stock Lab works on a virtual copy using the current photo, the bracketed area, the accepted Lab Tech settings, the filter and the finish.

- **Layers** shows three color records in a schematic. Click a record and select a curve. Drag the coral dot vertically or the graph horizontally, or use the five previews and ruler. Hover to preview a choice. Click to keep it in the draft. Double-click the graph to restore the selected parameter. Undo and redo stay inside the draft.
- **Wavelength** inspects the profile at one of 81 samples from 380 to 780 nm. The color name is approximate. **Gray exposure** sets a separate neutral test relative to middle gray. Both leave the photo alone. **Sensitivity peak** changes the stock.
- **Data sheet** shows the modeled response. Drag across a chart to inspect a wavelength or exposure. Signed dye contributions combine with the base to determine total transmission. **Interlayer interaction** adjusts all three records before development. The one-stop example illustrates the model. The coefficient is a design choice and physical accuracy remains unverified.
- **Photo** lets you move the brackets. Hold Space for a temporary view. In **Compare**, drag the divider between the starting stock and the draft.
- **Cancel** leaves the edit intact. **Apply** returns to Develop with one undoable change. **Save as new stock…** also keeps a named copy in the local stock library. It stores the parent, version identifiers and adjustments without the photograph. The parent supplies the metering model when using a copy on another photo.

Stock Lab and applied edits use the accelerated preview renderer with the draft’s own response tables. Final proof, detailed inspection and export use the reference renderer. Export as TIFF, PNG or JPEG. The recipe embeds the variation, so it can reopen without the local My Stocks entry. Replay requires the matching parent profiles, renderer and Stock Lab implementation. Built-in stocks keep their existing rendering and export paths.

## Inspect a photograph

Use the split control next to Fit to inspect a detail while keeping the whole frame visible. Drag either view to move the linked point. Double-click a point in **Develop** or choose **1:1** (⌘1) to inspect the bracketed area at one photograph pixel per display pixel, including on Retina displays. In **Final proof** and **Without assist**, click once to inspect a point. Use ⌘− and ⌘=, pinch, or select a percentage up to 3200% from the magnification menu. Drag the photograph with the hand cursor or scroll with two fingers to pan. At 800% and above, hover to outline a pixel and see its coordinates. The top left pixel is at X 0, Y 0.

Double-click or choose **Fit** (⌘0) to return to the view you started in. Inspection uses a reference crop of the original with the displayed adjustments. A preview fills newly exposed areas while the crop loads. Each crop is bounded to 4096 pixels per side, so the available steps below 100% depend on the window size. Zoom, pan and inspecting **Without assist** leave the active recipe and export unchanged.

## Film format and slide film

Click the stock name to change the format, grain, halation and diffusion. **Film format** sets the long edge of the simulated film frame, in millimeters. At the same picture size, a 90 mm frame gives grain and halos 40% of their linear scale on a 36 mm frame. Grain also becomes less visible as individual grains get smaller than a display pixel. Halation spreads the same fraction of light over a narrower area at a fixed slider setting. Diffusion softens a narrower area too. The setting leaves framing and export dimensions unchanged.

The film picker offers Kodak Ektachrome 100, Fujifilm Provia 100F, Fujifilm Velvia 100 and Kodak Kodachrome 64. The four research profiles have separate color and density data. The default rendering shares grain, halation and diffusion settings across the slides.

**Lightbox** takes the uncovered D50 lamp as white. Even clear film absorbs some light, so the base contributes its density and tint. **Lab Scan** uses clear film as white, preserving the original rendering. Switching between them leaves exposure and development alone. Turn on **Lab Tech** to request an additional adjustment. The editor remembers that switch separately for reversal and other materials.

For a paper enlargement, use the preferred view as the starting file and proof it for the intended printer, paper and lighting. Both views simulate transmitted light. Neither predicts the reflected light from a print. See the [viewing model and checks](research/Materials.md#viewing-a-developed-slide).

**New Mac, iPad and CLI edits use [pixel-area grain](research/Stock-texture.md#revision-2-default) automatically.** All six films keep their earlier grain strengths. The sampling correction accounts for the film area covered by each pixel. A native crop repeats the same grain as the full render. A smaller preview matches the amount of texture, though individual specks can move.

**Stock grain · Experimental** appears beside Grain on both platforms when a slide is selected. It applies a separate strength estimate for that slide. Leave the switch off for the standard rendering. Use Grain 0.70 and inspect a smooth area at 1:1 to compare. The CLI equivalent is `--stock-grain`. Earlier recipes retain their original sampling and calibration, including the combined experiment.

### Spectral filters

Choose any film stock (non-Neutral). Drag a filter onto the round lens or tap its code. Tap **Remove** or the lens to put the glass back. Drop outside the lens to cancel. Each swap is one undo step. The glass shows its estimated tint against white. The main photograph reveals the new render as the ring seats. Reduce Motion skips the transition.

| Filter | Effect | Included exposure |
|---|---|---|
| 81A | Light warming | +⅓ stop |
| 81C | Warming | +⅓ stop |
| 85B | Strong amber conversion | +⅔ stop |
| 82A | Light cooling | +⅓ stop |
| 82B | Cooling | +⅔ stop |
| 80A | Strong blue conversion | +2 stops |

Lab Tech meters the unfiltered film. Swapping glass preserves the recommendation and manual exposure. The [estimated curves](research/Materials.md#lens-filters) act on the reconstructed light before it reaches film, normalized to each stock's reference white (so `85B` converts daylight toward 3200 K on CineStill 800T, while `80A` cools tungsten toward daylight on daylight stocks). In **Balanced** mode, RAW starts with camera white balance; in **One-light** mode (RAW only), RAW starts with fixed daylight white balance (`use_camera_wb = False`) so scene light reaches the emulsion un-neutralized. For a view with no assisted color adjustment choose **Preserve as metered** or turn off Lab Tech. The filter and stock are saved with the recipe and are dormant only on Neutral.

[90 mm Ektachrome example with and without the filter](output/Ektachrome-81C.png) · [Greek fishing boats by TerryD](https://discuss.pixls.us/t/greek-fishing-boats/60317) · [Original and adaptations under CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)

## What runs locally

The [input stage](filmcomputer/photo.py) uses camera white balance and highlight blending by default. **Camera Exposure** uses a DNG's signed `BaselineExposure` or a [fixed profile](filmcomputer/camera_exposure.py) for the specific file format, make and model. Unknown files start at 0 EV, like **Linear RAW**. The camera's exposure compensation is already in the capture and is never added again.

For X2D 100C 3FR files the v2 curve uses linear Rec.2020 luminance to scale all three channels together before resizing or applying the film. The gain approaches 1× near black, increases through the midtones and levels off in the highlights. Floating-point values above white remain available to the film and the Neutral highlight roll-off. The curve stays fixed across photographs.

We fitted the curve against embedded previews from three X2D photographs, treating the previews as sRGB. We matched framing and fitted half-stop luminance bins through the Neutral display transform. In three checks, each fitting two photographs and testing the third, mean absolute brightness error fell from 10.8–11.9 to 1.4–1.6 on a 0–255 scale. Each check sampled 60,000 patches, averaging 9×9 sensor-image pixels and 3×3 preview pixels. This is a small brightness study. Only one photograph contained substantial highlights. Color accuracy and other lighting conditions remain unverified. Applying a film changes the result.

The other provisional offsets remain +2 EV for Canon EOS 40D (CR2), +2.5 EV for Panasonic DC-G9 and +2.25 EV for DC-LX100M2 (RW2).

**Auto exposure** meters a center-weighted scene average toward 16% linear luminance, bounded between −2 and +6 EV. Lab Tech works independently. Recipes record `settings.raw_exposure`, `settings.auto_exposure`, `settings.raw_profile_version` and a scalar `anchor_ev`. The X2D curve uses a zero anchor. Recipes without a profile version retain the original v1 interpretation. LibRaw's 16-bit output can limit headroom. JPEG, HEIC, PNG and TIFF use a conservative SDR interpretation. ICC conversions and system HEIC decoding can reduce precision. HDR gain maps, HDR output and fully calibrated per-camera spectral sensitivities are outside this build. The desktop writes 16-bit sRGB.

The [reference model](research/Materials.md) uses float32 image buffers, higher precision spectral integration, dye absorption, optical spread, halation, spatial development and deterministic granularity before print or direct viewing. Its 81 bands represent possible spectra given RGB. The actual incident spectrum is unknown. The [compiled path](filmcomputer/fast.py) interpolates spectral responses while retaining separate film, spatial and paper operations.

During a drag in Develop the editor uses an 800-pixel working image and keeps the newest pending value. Release restores the 1,160-pixel preview. Full-size refinement and the visual scale share the decoded original and run as independent background jobs. A new edit can arrive while those jobs run. Cancellation takes effect between processing stages.

The editor tries [Metal](filmcomputer/preview.metal) on supported Apple GPUs. The Python worker prepares the film tables. A native Objective-C++ host runs exposure, optical spread, development, seeded grain and viewing on the GPU. The first use of a stock and filter checks a small test image against the compiled CPU renderer. An unavailable device, failed command or failed comparison falls back to CPU. Neutral stays on CPU. The folder menu reports the backend and worker time for the displayed image. Export, recipe replay, Final proof and detail retain their existing paths.

For a CPU comparison, set `FC_METAL=0` in the worker environment. For an on-device check, run `"$PY" -m unittest discover -s tests -p test_preview_renderer.py -v` after sourcing `env.sh`. A skipped device check means GPU execution is unverified. The headless test separately compiles the shader arithmetic as C++. Full-size CPU previews can reuse one read-only exposure buffer per open photo, limited to the smaller of 768 MiB and 1/48 of system RAM.

The [assistant](research/Intelligence.md) caches scene measurements, tries a grid of exposures, then refines the best candidate under bounds. It compares actual renders of sampled colors and tests whether alternative spectral assumptions change the decision. It can adjust exposure, paper, warmth and tint. Face evidence uses Apple Vision when available, with a local cascade and structural checks as fallback. The research runs fixed the fallback for reproducibility. The Vision path did not run successfully in the headless environment. The two detectors can make different decisions. A saved recipe freezes the applied recommendation.

### Installation boundary

This is a development build for this Mac. Keep the app alongside `env.sh`, `native/` and `filmcomputer/`. It reads the installed Python environment and external material data from `../pocketlab/.pocketlab-local/Proof-Map/stock-data`. The sample and public research photos are also external. In a linked checkout, export `FC_LAB` with the absolute path to the existing `.pocketlab-local` directory before running `bash native/build.sh`. The local app remembers that path. If the lab is in Documents, macOS may ask for access on first launch. No server or upload is required. See [environment variables](env.sh) and [profile and data credits](research/Materials.md). The profiles are supplied under CC BY-SA 4.0. A redistributable build would need dependency packaging and a distribution review.

### Independent E100 in the editor

Choose **Ektachrome 100 → Version → Experiments** to try **R10A, R11, R14, R15, R16 or R17**. These use the same Film Computer input as the released version. Start with Lab Tech off to compare film response at fixed exposure. Lab Tech suggestions use the released meter. You can change the slide view, grain, diffusion, gate, filters and exposure. The independent models use measured optical spread and have no separate halation stage. Switch to a released version to use Stock Lab.

R12 and R13 change the direct camera path and share R11’s RGB response. The other offline studies, including R10B, have different processing paths. The menu lists the models the apps can reproduce. The [shared renderer](filmcomputer/Independent.hpp) interpolates layer coupling, fitted optical kernels and log XYZ transmission. It uses a dye-space approximation for grain compensation. This is an implementation check against research, with physical accuracy still uncertain.

For a fresh checkout, prepare the local inputs once from the repository root using Python 3.13.12. The apps can build without these optional packs. A saved experimental edit requires the matching pack and renderer. It will report a missing version if either is unavailable.

```bash
uv venv --python 3.13.12 .work/e100-env
uv pip install --python .work/e100-env/bin/python -r research/e100/requirements.txt
source env.sh
.work/e100-env/bin/python -m research.e100.prepare --fetch --r5
.work/e100-env/bin/python -m research.e100.pack_variants
bash native/build.sh
bash native/iPad/prepare.sh
```

If you already have the original E100 packs and local inputs, rerun the `pack_variants` command above after sourcing `env.sh` and rebuild both apps. It generates the corrected filter tables and the original tables for replay.

Keep the measurements and generated packs under the ignored `.work` directory. The [register](filmcomputer/stock_versions.json) pins the application variants separately from the offline runs. The [research checks](research/e100/host.py) preserve the original hashes and separately verify the source fingerprints after the RAW reader and recipe integration changed. The pinned visual log retains both slide views for each experiment and compares them with the first and last accepted views and their offline reference.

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

Use `--slide-view lightbox` with `research.visual_log record` to evaluate the four slides against bare D50. The recorder keeps Lab Scan when the flag is omitted for historical comparisons.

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

The standard recorder checks the original and decoded pixels, fixes the input exposure, disables automatic adjustments and the 81C filter, and reuses the same crop geometry, spatial settings and seed. Each numbered folder holds its own change note, timestamp, Git base, stock revisions, exact recipes, profile and renderer hashes, PNGs and checksums. The viewer can show a rejected version after its code is gone. To reproduce or restore it, retain the matching code, profiles and environment as described under [rollback](#stock-history-and-rollback). For uncommitted experiments the Git base alone cannot reproduce the local changes.

On a **new installation only**, initialize a private log once before recording the baseline. Use the decoded image's top-left origin. Repeat `--crop` for each region, with a name, x, y, width and height in native pixels.

```bash
source env.sh
"$PY" -m research.visual_log pin /path/to/photo.3fr --crop Edge 100 200 640 480
```

The pinned file is a verified local copy. The entire directory is ignored by Git. Back it up privately alongside the renderer snapshots. The `verify` command checks the original and proof files and regenerates the page from the saved manifests.

### Command line

Run these from the project folder, substituting your own photo. Use `./film --help` for all controls. For RAWs, `--raw-exposure camera` is the default. Choose `--raw-exposure linear` to start at zero gain. The optional `--auto-exposure` replaces either baseline with metering and `--assist` enables Lab Tech independently. Replay checks the source and material hashes and uses the original implementation and size by default.

```sh
./film photo.raf print.tif --accelerated
./film photo.raf metered.tif --auto-exposure --accelerated
./film photo.raf night.tif --material negative --negative-stock cinestill800t
./film photo.raf day800t.tif --material negative --negative-stock cinestill800t --one-light --filter 85B
./film photo.raf fuji800t.tif --material negative --negative-stock cinestill800t --paper crystal_archive
./film photo.raf scan800t.tif --material negative --negative-stock cinestill800t --paper lab_scan_m
./film photo.raf cinema.tif --material negative --negative-stock vision3_250d
./film photo.raf pro400h.tif --material negative --negative-stock pro400h
./film photo.raf ektar.tif --material negative --negative-stock ektar100
./film photo.raf aero.tif --material negative --negative-stock aerocolor125
./film photo.raf instant.tif --material instant
./film photo.raf gold.tif --material negative --negative-stock gold200
./film photo.raf tungsten500.tif --material negative --negative-stock vision3_500t
./film photo.raf velvia50.tif --material reversal --slide-stock velvia50 --filter 81C
./film photo.raf copy.tif --replay print.tif.film.json
./film photo.raf slide.png --material reversal --slide-view lightbox --film-ev -0.25
./film photo.raf scan.png --material reversal --slide-view lab_scan --film-ev -0.25
./film photo.raf assisted.png --material reversal --slide-stock ektachrome100 --assist --filter 81C --gate 90
./film photo.raf portrait.png --assist --intent portrait --subject 0.36 0.12 0.22 0.24 --lock warmth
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

To measure adjustment latency on this Mac, repeat the Swift scale check below with `tests/PreviewChecks.swift` in place of `tests/ScaleChecks.swift` and pass a RAW file. The offscreen test measures delivery to the editor, including an edit during refinement and 36 updates at 60 Hz. It excludes display scanout.

The app has been built, signed locally and checked through the Swift transport, proof surfaces and actual worker. An offscreen macOS window test also checked 1:1 panning and 3200% pixel replication. The preview measurements above cover rendered pixels before the operating system draws the window.

### Reproduce the checks

Use Bash on this Mac. The full study commands regenerate local reports and proof sheets. The two Node scripts use the locally installed Sharp package. The complete reference runs can take several minutes.

```bash
bash native/build.sh
source env.sh
export FC_DETECTOR=cascade
"$PY" -m unittest discover -s tests -v
swiftc -parse-as-library -swift-version 5 -D SCALE_TEST -module-cache-path "$PWD/.work/swift" \
    native/Brand.swift native/FilmModel.swift native/MacLibrary.swift native/CropEditor.swift native/Gallery.swift \
    native/Engine.swift native/Studio.swift native/Controls.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift \
    native/Workspace.swift native/StockFigures.swift native/StockLab.swift tests/ScaleChecks.swift -o .work/scale-test
.work/scale-test "$FC_LAB/FilmComputerPublicRAWs/p02.raf" "$FC_LAB/FilmComputerPublicRAWs/p09.cr3"
swiftc -parse-as-library -swift-version 5 -D SCALE_TEST -module-cache-path "$PWD/.work/swift" \
    native/Brand.swift native/FilmModel.swift native/MacLibrary.swift native/CropEditor.swift native/Gallery.swift \
    native/Engine.swift native/Studio.swift native/Controls.swift native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift \
    native/Workspace.swift native/StockFigures.swift native/StockLab.swift tests/StockLabChecks.swift -o .work/stock-lab-check
.work/stock-lab-check "$PWD/results/study/p02/A.jpg"
swiftc -parse-as-library -swift-version 5 -module-cache-path "$PWD/.work/swift" native/FilmModel.swift native/MacLibrary.swift native/Engine.swift tests/Bridge.swift -o .work/bridge-test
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
