# Film Computer for Android

A standalone, isolated native Android 10+ (API 29+) darkroom and spectral RAW camera, targeting Galaxy S24 Ultra and modern Android phones. See the **[User Guide & Platform Reference](../docs/User-Guide.md)** for the complete feature set and 8-stage physical simulation pipeline.

## Repository Isolation

All Android project files live inside `android/`. Build outputs, Gradle caches, `local.properties`, and copied `.fcp` calibration tables under `android/app/src/main/assets/Materials/` are ignored by `android/.gitignore`.

The native C++ engine (`android/app/src/main/cpp/CMakeLists.txt`) compiles directly against the repository's single source of truth without duplicating rendering code:
- `native/iPad/Core/{Input,Render,Lab,Scan}.cpp` (and `Material.hpp`, `Scene.hpp`, `Draft.hpp`, `Bridge.h`)
- `filmcomputer/fast_kernel.cpp`
- `.work/ipad/LibRaw-0.22.2` (shared archive, SHA-256 verified)
- `.work/ipad/Materials/*.fcp` and `catalog.json` (packed by `native/iPad/prepare.py`, hardlinked into `android/app/src/main/assets/Materials/` at build time)

## Build

Requires Android Studio / SDK (`compileSdk 36`, `build-tools`, `cmake 4.1.2`, `ndk 29.0.14206865`) and JDK 17/21.

From the repository root:

```bash
bash android/build.sh          # matches installed variant on connected device (or debug)
bash android/build.sh debug    # or: release
```

`build.sh` runs `android/prepare.sh` (reusing `.work/ipad/LibRaw-0.22.2` and `.work/ipad/Materials`), compiles the APK (`arm64-v8a` and `x86_64`), and installs it automatically via `adb install -r` when a device is connected. To prevent accidental `debug` ↔ `release` switches that break in-place upgrades and wipe app-private data, `build.sh` automatically matches the installed variant when called with no argument and blocks mismatched explicit variants unless `FC_ANDROID_INSTALL=0` or `FC_ANDROID_ALLOW_VARIANT_SWITCH=1` is set.

Unit tests:

```bash
cd android && ./gradlew testDebugUnitTest
```

Run `./gradlew connectedDebugAndroidTest` from `android/` on a test emulator after preparing the materials. The Scan tests generate their own charts and exercise the editor, renderer, export and recipe replay.

<a id="scan-on-android"></a>

## Editing on Android

1. In **Develop**, choose a negative or slide. Set **Film Exposure** for the film response. For slides, open **Advanced Film Calibration** beside Film Exposure. Adjust **Warmth** or **Tint** with the five previews or the ruler. Tap **‹ Film Exposure** to return. A dot marks a correction or lock. Both slide views keep the calibration.
2. Tap **Output**. For negatives, tap the output name to choose Endura, Crystal Archive, Kodak 2383 or Lab Scan M. Raising Print Exposure, Printer Exposure or Scan Balance darkens the selected output. Adjust Warmth and Tint here. Choose **Compare 4** in the output menu to compare the same settings or each output’s saved finish. Tap a tile and return to **Adjusted**. For slides, choose **Lightbox** or **Lab Scan**. Applying a finish selects Lab Scan.
3. Open **Finish** for **Tone**, **Color** or **Detail**. Try **Tone → Digital Exposure** for a brighter file. Look for **Guide** in the header or **⋯**. Rotate the phone for controls beside the photograph, or use **Hide controls** for a larger preview. Drag the bracket onto the area you want to judge. Sweep across the five crops, then lift to keep a value or slide away to cancel. Tap a number to type an exact value. In Color, **Sample neutral** lets you try a half or full correction on a gray area.
4. Use **Pin 2nd** to compare two areas, **1:1** to check fine detail and **Fit** to return. In **Inspect**, check the histogram and loupe. Use **⋯** for clipping and bypass. Inspection overlays stay out of exports.
5. Use **Wipe** to compare with the original output. Save a **Proof** for this photo or a **Preset** for reuse. Find both in the header or **⋯**. Pin a proof to compare it beside the draft, stacked or with a wipe.
6. **Apply** saves all edits in the draft in one undo step. **Cancel** asks before discarding a changed draft. Export from the main editor with a recipe to replay the active output on another platform.

## RAW exposure

**Camera Exposure** is the RAW default on Android, matching Mac and iPad. For `.dng` files (including Camera2 `DngCreator` captures), Film Computer combines the DNG’s signed `BaselineExposure` tag (`CONTROL_POST_RAW_SENSITIVITY_BOOST`) with any calibrated DNG camera profile (including `+1.75 EV` for Galaxy S24 Ultra `SM-S928*`, whose HAL fixes `postRawSensitivityBoostRange` at `[100, 100]` and writes `BaselineExposure = 0`) via the shared `pad_camera_metadata` C++ core; for profiled RAW formats (`3FR`, `RW2`, `CR2`), it applies the catalog’s fixed camera gain or tone curve before film development. The live viewfinder also uses `TONEMAP_MODE_CONTRAST_CURVE` with a 64-point IEC sRGB curve on devices without `TONEMAP_MODE_PRESET_CURVE` so vendor adaptive HDR lifting does not overexpose the live preview. In Develop, tap the active **Exposure** value to inspect **RAW details**, switch between **Camera Exposure** and **Linear RAW** (`0 EV`), turn on **Auto exposure**, or **Reset exposure**. In Camera, find the same **Camera Exposure / Linear RAW / Auto exposure** controls under **Film settings** for future RAW captures. The camera EV dial already affects the DNG, so the app leaves the manual Exposure adjustment at zero by default. **Lab Tech** is a separate switch and starts off for new RAW imports. Existing edits keep their manual adjustments and explicit Auto switches, and `.film.json` recipes record `raw_exposure` and `raw_profile_version` for cross-platform replay.

<a id="raw-exposure-requirements"></a>

### Requirements & Hardware Invariants (Do Not Regress)

The following invariants prevent the ~2-stop dark RAW and overexposed viewfinder mismatch on Galaxy S24 Ultra and other Android Camera2 devices. Keep them enforced by code and unit tests whenever touching RAW decoding, `camera_exposure.py`, or Camera2 preview/capture:

1. **Camera Exposure is the RAW default everywhere:** Never hardcode `0.0 EV` Linear RAW on Android. All RAW paths (previews, 1:1 Scan detail tiles, thumbnails, Camera captures, and exports) must resolve baselines through `pad_camera_metadata` / `nativeReadCameraMetadata` and the shared `catalog.json` profiles, keeping `autoExposure = false` and `assisted = false` by default.
2. **Always combine DNG camera profiles with signed `BaselineExposure` (`SM-S928*` = `+1.75 EV`):** Galaxy S24 Ultra (`SM-S928B/N/U/U1/W/0/Q`) reports `android.control.postRawSensitivityBoostRange = [100, 100]` and writes `BaselineExposure = (0, 100)`. Under LibRaw `highlight = 2` (Blend, `no_auto_bright = 1`), white-balance normalization (`max(cam_mul) ≈ 1.92`, `-0.94 EV`) plus Bayer highlight headroom leaves metered DNGs a median `1.73 EV` dark relative to `0.18` middle gray (measured across 47 real shots). Python, Mac, iPad, and Android must all resolve `.dng` as `(cameraProfiles["dng/<make>/<model>"] ?? 0) + dngBaselineEV` (finite, clamped to `[-8, +8]`): never return `dngEV` before checking `cameraProfiles`, and never skip EXIF tag `50730` for non-profiled DNGs.
3. **Persist `cameraModel` and `dngBaselineEV` in `frame.json`:** Existing Android frames must refresh their Camera Exposure anchor dynamically from `catalog.cameraProfiles` when profiles are added or refined, instead of staying frozen at a cached `cameraEV = 0.0`, while leaving explicit manual EV offsets, `Linear RAW` choices, `Auto exposure` switches, and `.film.json` recipes unchanged.
4. **Never use adaptive HDR (`TONEMAP_MODE_HIGH_QUALITY`) on the live viewfinder when an sRGB curve is available:** Galaxy S24 Ultra exposes `availableToneMapModes = [0, 1, 2]` (`CONTRAST_CURVE`, `FAST`, `HIGH_QUALITY`, `maxCurvePoints = 64`) and omits `TONEMAP_MODE_PRESET_CURVE` (`4`). Falling back to `HIGH_QUALITY` activates Samsung’s adaptive HDR lifting and visibly overexposes the live viewfinder compared to the saved RAW. `SpectralCameraController` must select tonemap modes via `ViewfinderCalibration.selectPreviewTonemap` in strict order: `PRESET_CURVE` (`SRGB`) → `CONTRAST_CURVE` (64-point quadratically spaced IEC 61966-2-1 sRGB curve) → `HIGH_QUALITY` only if neither is supported.
5. **Do not double-compensate spectral lens filters:** Lens filter curves in `.fcp` packs (`filtered[6]`) already include Kodak exposure compensation (for example, `81B` has raw `-0.375 EV` luminous loss and `+⅓ stop` compensation, net `-0.04 EV`). Never add extra filter EV offsets in Camera metering or RAW decode.

## Spectral Camera Mode (Galaxy S24 Ultra)

- **Live Spectral Viewfinder**: OpenGL ES 3.0 shader (`SpectralGlRenderer.kt`) running the exact Film Computer spectral LUT pipeline (per-frame Camera2-to-LibRaw color & sRGB/tonemap calibration → linear-space optical halation → `exposeFilm` 38×38 barycentric LUT → `developFilm` H&D curves + 3×3 asymmetric interlayer DIR on color negatives / symmetric `tanh` on slides → density-space film grain → `finishPrint` 33³ printer LUT / 49³–81³ view LUT + gamut compression) directly on the live Camera2 `SurfaceTexture`. `ViewfinderCalibration.kt` pairs each preview frame's `TotalCaptureResult` (`SENSOR_NEUTRAL_COLOR_POINT`, `COLOR_CORRECTION_GAINS`, `COLOR_CORRECTION_TRANSFORM`, `TONEMAP_CURVE`) against the lens's DNG `SENSOR_COLOR_TRANSFORM` so ISP AWB/matrix drift and vendor S-curves are canceled out, and switches live between camera-WB (`use_camera_wb=1`) and daylight-gate (`use_camera_wb=0`, for CineStill 800T and One-light) to match the developed RAW print. Toggle live grain + halation with the `G+H` pill, and tap `FILTER` on the viewfinder to mount any of the 7 spectral glass filters (`81A`, `81B`, `81C`, `85B`, `82A`, `82B`, `80A`) in one tap with a live optical-glass reveal sweep. Camera captures default to **Lab Tech: Off** (toggleable in Camera → **⋯**) and carry your Camera `EV` dial into the shot's initial exposure so developed prints match the viewfinder; you can still turn Lab Tech on later in Develop.
- **Capture Formats**: Switch between `RAW + HEIC` (default), **`HEIC only`** (`HEIC`), `RAW + JPEG`, and `RAW (DNG)` from either the top telemetry bar or Camera → **⋯**. In `HEIC only` mode, Film Computer captures linear `RAW_SENSOR` temporarily (with JPEG fallback on non-RAW lenses), develops the full-resolution spectral HEIC print with your stock, filter, aspect crop, and Camera EV, saves it to your chosen developed folder, and immediately discards the temporary RAW without saving a `.dng` to storage or Library.
- **Direct Aspect Ratios**: `65:24` (XPan panoramic) and `4:3` (native sensor) on the primary bar, plus `3:2`, `1:1`, and `16:9`. When keeping RAW, the `.dng` is always saved **uncropped**; the frame's saved edit and developed print receive the exact aspect crop.
- **Unified Storage & Automatic RAW Edit Backup (`Pictures/Film Computer/`)**: All files live under one uninstall-safe, user-browsable folder mirroring iPad's `Roll/` convention with a dedicated `Camera/` branch:
  - `Pictures/Film Computer/Roll/` — imported originals (single copy on disk, survives uninstall, excluded from Google Photos auto-backup; Library references it directly with a compact 1440 px working cache)
  - `Pictures/Film Computer/Exports/` — Develop exports (HEIC / JPEG / 16-bit PNG / 16-bit TIFF; switchable in Export to `DCIM/Camera` or `DCIM/Film Computer`)
  - `Pictures/Film Computer/Camera/RAW/` — uncropped Camera `.dng` captures (single copy on disk, survives uninstall, excluded from Google Photos; Library references it directly without storing a duplicate internal DNG)
  - `Pictures/Film Computer/Camera/Developed/` — Camera-developed HEIC / JPEG prints (switchable in Camera → **⋯** to `DCIM/Camera` or `DCIM/Film Computer` for automatic Google Photos backup)
  - **Portable `.film.json` edit backup & reinstall recovery (3 layers)**:
    1. **One-tap side-by-side folder link (SAF)**: Tap **Library → `+` → Storage & Edit Backup → Link `Pictures/Film Computer/`** (or in **Camera → ⋯**) to write live `.film.json` edit sidecars right next to every RAW in `Camera/RAW/` and `Roll/`, plus `Library/index.json` & `virtual_stocks.json` in the same folder. Also supports one-tap **Restore** (directly from the empty Library or Storage & Edit Backup via `READ_MEDIA_IMAGES` or SAF) and auto-replays matching `.film.json` sidecars while preserving original capture timestamps.
    2. **Zero-setup fallback mirror**: Before linking a folder, live `.film.json` edits and library metadata automatically mirror in place to `Documents/Film Computer/`. After a reinstall (when Android Scoped Storage clears `owner_package_name`), use **Recover edits** / **Recover `.film.json` edits from `Documents/Film Computer/`** to grant SAF access and replay those sidecars onto restored RAWs (and mirror them into a linked `Pictures/Film Computer/` folder).
    3. **Android Cloud Backup (`data_extraction_rules.xml` / `backup_rules.xml`)**: Backs up only lightweight JSON edits (`Library/Edits/`), rolls/picks (`index.json`), Stock Lab virtual stocks (`virtual_stocks.json`), and preferences while excluding large RAW blobs (`Library/Frames/`), staying well under Google’s 25 MB cloud backup limit, plus `hasFragileUserData="true"` on uninstall.
- **Multi-Lens & High-Megapixel RAW**: Enumerates all back-facing physical lenses (`0.6×`, `1×`, `3×`, `5×`) and queries both `SCALER_STREAM_CONFIGURATION_MAP` and (on API 31+ with `ULTRA_HIGH_RESOLUTION_SENSOR`) `SCALER_STREAM_CONFIGURATION_MAP_MAXIMUM_RESOLUTION` for `ImageFormat.RAW_SENSOR`. Tap the MP pill to cycle every exposed RAW tier (`12 MP`, `50 MP`, `200 MP` when permitted by firmware; `★` marks `SENSOR_PIXEL_MODE_MAXIMUM_RESOLUTION`). Tap the **i** button to inspect the exact resolutions exposed by your device's Camera2 HAL. If the HAL rejects combining a maximum-resolution RAW stream with the preview stream, the controller automatically falls back to standard RAW and reports it.

## Parity & Known Differences vs Mac / iPad

- **Shared**: Film stock catalog (all 39 emulsions, `.fcp` schema `0x4643500B`), adaptive Bayer RAW cleanup for new imports and captures across every profile (`RawDenoise.hpp`, version 2, independent of film grain), 25-negative fidelity upgrades (fixed `PartialHighlight.hpp`, legacy color-only `BayerChromaClean.hpp` for replay, neutral-preserving 3×3 asymmetric DIR, and two-population density-varying grain), `fast_kernel.cpp` + `negative_fidelity_kernel.cpp` CPU pipeline, `Lab.cpp` metering solver, 7 spectral lens filters (`81A`, `81B`, `81C`, `85B`, `82A`, `82B`, `80A`) + interactive Filter Data Sheet + spring bayonet mount & optical-glass reveal wipe, CineStill 800T & tungsten cinema `Balanced` / `One-light`, color negative output (`Endura`, `Crystal Archive`, `Kodak 2383`, `Lab Scan M`), Stock Lab + virtual stock SHA-256 fingerprints, Lab Tech intents/locks/spot-meter, Test strips, Compare wipe, Crop editor, Library/Rolls/Picks, `.film.json` (`filmcomputer.photo.1` and `filmcomputer.photo.2`) recipe export & replay, 16-bit PNG & TIFF export (via C++ `zlib` and baseline uncompressed TIFF writer).
- **Android-specific**: Spectral Camera2 mode with live OpenGL ES 3.0 viewfinder and HEIC export.
- **Current differences**:
  - Interactive Develop previews use the reference multi-threaded C++ CPU path (`pad_render`) with cached 1440 px `.fcr` working negatives (no Vulkan/Metal compute shader for offline Develop yet; OpenGL ES 3.0 is used for the live camera viewfinder).
  - Face detection for Lab Tech uses Android's offline `android.media.FaceDetector` rather than Apple Vision, so fresh automatic face-metered decisions may differ slightly from Mac/iPad.
  - TIFF import currently supports uncompressed 8-bit and 16-bit RGB/RGBA TIFFs.
  - Develop Compare provides the Neutral and Lab Tech Off wipe. Finish has a four-output grid for color negatives. Presets and proofs are local. Roll-wide proof sync, batch export and automatic preset defaults are not available on Android.
