# Film Computer

## Feature delivery

For each completed feature change, run the relevant checks, review the diff, and commit the files belonging to that feature. Push the commit to `origin` at [iamduo/fc](https://github.com/iamduo/fc) on `main` unless the user specifies another branch. Verify the remote branch contains the commit and share its link.

After each completed feature change, also deploy locally by default: rebuild the Mac app (`bash native/build.sh`) and build and install a Release iPad build (`bash native/iPad/prepare.sh`, `xcodebuild -configuration Release`, `xcrun devicectl device install app`) to the paired iPad whenever it is available. Report if the iPad is unavailable or locked for launch.

Keep unrelated work, local photos, private study data, credentials and generated builds out of commits. Preserve existing remote history. If a push fails, report what remains unpublished.

## Mac and iPad parity

Treat Mac and iPad as two interfaces to the same darkroom. For every feature, fix or performance change, check both apps in the same change. Share models and controls where possible. Preserve equivalent behavior for Library and rolls, Stock Lab, Lab Tech, adjustment ranges, inspection, previews, export and recipe replay. Keep platform-specific input and file handling native.

Run the relevant checks on both platforms and compare rendering and recipe compatibility when they change. Record an intentional difference or an unverified device check in the [parity note](README.md#mac-and-ipad-parity) and the delivery summary. Never silently change an existing edit when defaults change.

## Design standard (Optical Instrument v3)

Follow [Film-Computer-Design-Standard.md](Film-Computer-Design-Standard.md) and its interactive visual reference ([docs/Design-Standard/index.html](docs/Design-Standard/index.html)) for every UI, layout, sheet, popover, dialog, or control change across Mac, iPad, and Android.

- **Dual polarity:** Every screen, sheet, popover, and dialog must work cleanly in both **Darkroom** (`#0A0A0C`) and **D50 Light Table** (`#F0EEE8`) using `OpticalPalette` (`@Environment(\.opticalLightTable)` + `.preferredColorScheme` on Apple; `LocalOpticalPalette` on Android). Keep photograph wells (`photoWell`/`well`) darkroom-neutral (`#09090B`/`#0B0B0D`), floating docks smoked dark glass, and Android Camera pinned to Darkroom.
- **Rebate Gold & monochrome CTAs:** Reserve **Rebate Gold** (`#E2A13B` dark / `#A6690B` light, `signal`) strictly for measurement fiducials, Vernier needles, reticle chevrons, seated 12-o’clock filter ticks, section eyebrows, and active readouts. Use monochrome inverted fills (`invBg`/`invInk`) for all primary CTAs (`Apply`, `Export`, `Save`, `Create`, `Mount`); never introduce legacy coral/orange hexes or colored primary CTA pills.
- **Shared optical primitives & non-overlapping chrome:** Reuse the canonical optical components (`OpticalSheetHeader`, `OpticalCard`, `OpticalPrimaryButton`, `OpticalSecondaryButton`, `OpticalTag`, `OpticalMeterSwitch`, `OpticalReticleView`/`OpticalReticle`, `ArchivalRebateBadge`, `SpectralSensitivityCard`, `CalibratedScale`/`OpticalCaliperSlider`, `OpticalFloatingDock`) instead of bare OS dialogs/sliders. Never place `Develop · Output · Finish` in a `ZStack`/`.overlay` over navigation or frame pagination; keep Finish `Fit`/`1:1` stationary with clipped canvas hit-testing; and never call sub-views of uninstalled SwiftUI structs inside popovers.

## RAW exposure & Android camera parity

Keep **Camera Exposure** as the RAW default across Mac, iPad, Android, and CLI; never hardcode `0.0 EV` Linear RAW on any platform. Resolve every RAW baseline through the shared catalog (`filmcomputer/camera_exposure.py` → `catalog.json`) and `pad_camera_metadata`. For `.dng` files, always combine any calibrated DNG camera profile with the file’s signed `BaselineExposure` tag (`50730`)—preserving the `+1.75 EV` Galaxy S24 Ultra (`dng/samsung/sm-s928*`) baseline where Samsung’s Camera2 HAL pins `postRawSensitivityBoostRange = [100, 100]` and writes `BaselineExposure = 0`. Persist camera make/model and raw `BaselineExposure` on Android frames so existing Camera Exposure frames stay in sync with catalog profile updates while keeping explicit manual offsets, Linear RAW choices, Auto exposure switches, and earlier `.film.json` recipes intact.

Keep the Android live Camera2 viewfinder brightness and color matched to developed RAW output. Never fall back to vendor adaptive HDR (`TONEMAP_MODE_HIGH_QUALITY`) when a deterministic sRGB curve is available: prefer `TONEMAP_MODE_PRESET_CURVE` (`SRGB`) and fall back to `TONEMAP_MODE_CONTRAST_CURVE` with a monotonic IEC sRGB curve (up to 64 quadratically spaced points) on devices without `PRESET_CURVE` (such as Galaxy S24 Ultra). Spectral lens filters (`81B`, etc.) are already exposure-compensated inside `.fcp` packs; never apply a second filter compensation in metering or RAW exposure.

Any change touching RAW decoding, `camera_exposure.py`, `catalog.json`, or Android Camera2 preview/capture must keep these invariants passing in `tests/test_raw_exposure.py`, Android `testDebugUnitTest` (`ModelsTest`, `ViewfinderCalibrationTest`), and iPad `PadChecks` RAW exposure tests. See [Android RAW exposure requirements](android/README.md#raw-exposure-requirements) for the measured hardware invariants.

## Film stock changes

Keep the released look stable until a candidate has supporting evidence. Preserve prior entries in `filmcomputer/stock_versions.json`. For each changed stock, record the new revision, date, change, evidence and uncertainty, profile hashes and renderer hashes. Check the impact of shared renderer changes on every stock. Keep earlier recipes intact. Follow the [rollback procedure](README.md#stock-history-and-rollback) to preserve and test the previous version before replacing a default. Keep physical photographic validation and Adaptive detail preservation deferred under Nice to have in the [master strategy](Film-Computer-Strategy.md#nice-to-have).

For every stock calibration change, including experimental candidates, append a [private visual log](README.md#private-visual-log) run with the pinned photograph. Keep the initial baseline and all intermediate runs, including rejected ones. Verify the log and compare the affected stocks with both the baseline and last accepted version. Additional samples complement the pinned photograph. If it is unavailable, flag the missing comparison and preserve the baseline. Never commit the original, proofs, private manifests, or identifying details. Keep visual review separate from [physical validation](research/Physical-validation.md).
