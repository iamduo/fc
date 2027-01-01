# Film Computer Design Standard (Optical Instrument v3)

> **Visual Design System Guide:** Open [docs/Design-Standard/index.html](docs/Design-Standard/index.html) in any browser for the interactive, offline visual specimen manual—including live **Darkroom ↔ D50 Light Table** polarity switching, click-to-copy color tokens, an interactive top-bar width simulator, draggable Vernier/micrometer/2D Color Head/Sensitometer/Horizon instruments, knurled spectral filter `LensReveal` animations, and visual Do/Don’t guardrails.

This specification is the canonical UI and interaction standard for **Film Computer** across **macOS**, **iPadOS**, and **Android** (`Film Computer.app`, `FilmComputerPad`, and `studio.filmcomputer.android`; the experimental `Field 01` concept app under `native/Concept/` remains separate). Every new screen, sheet, popover, dialog, control, or layout refinement must conform to this standard unless an intentional platform divergence is documented in [README.md — Mac and iPad parity](README.md#mac-and-ipad-parity).

---

## 1. Design Philosophy

Film Computer is a **calibrated darkroom optical instrument**—an interface closer to a Leica viewfinder, a Hasselblad focusing screen, a Durst dichroic color head, and a 35mm emulsion rebate than a consumer photo-filter app.

1. **The photograph is the only colorful hero.** Interface chrome stays optically neutral and monochrome so human color adaptation never biases exposure, white balance, or print evaluation.
2. **One restrained measurement accent: Rebate Gold.** Inspired by warm amber 35mm film edge-code markings and brass optical vernier needles, **Rebate Gold** marks *measurements, active indices, and calibration fiducials*—never primary button fills or decorative chrome.
3. **Monochrome inverted primary actions.** Commit and export actions (`Apply`, `Export`, `Save`, `Create`, `Mount`) stand out by crisp polarity inversion (`invBg` / `invInk`), not saturated color.
4. **Physical optics earn material craft.** Elements that correspond to real physical light—machined knurled spectral lens filters, multi-coated optical glass reflections, bayonet twist-lock mounts, skewed meniscus `LensReveal` wipes, `81λ` spectral sensitivity curves, and H&D / E-6 sensitometer reticles—are rendered with high-precision instrument geometry. Everything around them stays quiet Swiss-grid hairlines and flat neutral planes.
5. **No old-UX seams.** Every secondary flow—popovers, sheets, dialogs, Finish sub-panels, Stock Lab, Crop Easel, Batch workflows, Proofs/Presets, and the Android Camera HUD—must feel like the exact same instrument as the primary Develop stage in both Darkroom and Light Table modes.

### 1.1 Computational Film

> **Film Computer**<br>
> A darkroom for computational film.<br>
> *Expose light. Develop color. Invent emulsions.*

Use **Computational Film** to name the medium in product introductions, guides, and interface copy. It covers both original emulsions such as Original 01 and models of existing stocks such as Ektachrome 100. Use *film simulation* when describing the work of modeling a particular physical stock. A stock name alone makes no claim of physical equivalence.

| Role | Preferred term |
|---|---|
| Instrument | **Film Computer** |
| Medium | **Computational Film** |
| Stock | **Digital Emulsion** |
| Process | **Spectral Development** |
| Workspace | **Digital Darkroom** |
| Developed negative | **Digital Negative** |
| Developed slide | **Digital Transparency** |

Keep **Film Computer** capitalized. Use title case for the other terms in headings and lowercase in running text. Set the descriptor directly below the product name. The third line is an optional tagline. See the [brand specimen](docs/Design-Standard/index.html#computational-film).

Use *digital negative* and *digital transparency* for the developed image. When referring to a file, name the actual format or role, such as a DNG source, a saved recipe, or a TIFF export.

---

## 2. Dual Workspace Polarity & Color System

Film Computer supports two calibrated workspace polarities toggled via `OpticalModeToggle` (`@AppStorage("opticalLightTable")` on Apple; `OpticalThemeMode` + `LocalOpticalPalette` on Android):

- **Darkroom (`#0A0A0C`)** — Default low-flare darkroom workspace.
- **D50 Light Table (`#F0EEE8`)** — Warm D50 archival baryta paper inspection workspace.

### 2.1 Color Token Table (Source of Truth)

| Semantic Role | Darkroom Hex | D50 Light Table Hex | Contrast / Invariant | Apple (`OpticalPalette` in `native/Brand.swift`) | Android (`OpticalPalette` in `Theme.kt`) |
|---|---|---|---|---|---|
| Window / Canvas Chrome | `#0A0A0C` | `#F0EEE8` | Plane 00 Ground | `bg` | `bg` |
| Instrument Rail / Top Bar | `#0F0F12` | `#F5F3EE` | Plane 01 Rail | `rail` | `rail` |
| Card / Input Surface | `#141418` | `#EBE8E0` | Plane 02 Surface | `surface` | `surface` |
| Elevated Control Well | `#1B1B20` | `#E3E0D7` | Plane 03 Well | `elevated` | `elev` |
| **Photo Surround Well (Invariant)** | `#09090B` | `#0B0B0D` | **Locked Darkroom** | `photoWell` | `well` |
| **Optical Reticle / Scope Well** | `#070709` | `#121215` | **Locked Darkroom** | `reticleWell` | `well` |
| Primary Ink | `#F3F2EE` | `#141418` | `17.7:1` / `15.8:1` AAA | `ink` | `ink` |
| Secondary Ink | `#8C8C92` | `#61605B` | `5.8:1` / `5.7:1` AA+ | `inkSecondary` | `ink2` |
| Tertiary / Disabled Ink | `#525259` | `#999790` | Low-emphasis labels | `inkTertiary` | `ink3` |
| Architectural Hairline | `#FFFFFF @ 9.5%` | `#141418 @ 11–12%` | `0.5 pt` Swiss rule | `line` | `line` |
| Strong Border / Divider | `#FFFFFF @ 21%` | `#141418 @ 25%` | `0.75 pt` Card/Input | `lineStrong` | `lineStrong` |
| **Primary CTA Fill (Inverted)** | `#F3F2EE` | `#141418` | `15.8:1+` AAA | `invBg` | `invBg` |
| **Primary CTA Ink (Inverted)** | `#0A0A0C` | `#F5F3EE` | Paired w/ `invBg` | `invInk` | `invInk` |
| **Measurement Signal (Rebate Gold)** | `#E2A13B` | `#A6690B` | `8.9:1` / `4.6:1` AA | `signal` *(alias `coral`)* | `signal` *(alias `coral`)* |
| **Signal Over Dark Well / Bezel** | `#E2A13B` | `#E2A13B` | `8.9:1` AAA on well | `FilmIdentity.signal` | `wellSignal` |
| Smoked-Glass Floating Dock | `#101014 @ 82–84%` | `#121216 @ 84%` | `blur(16px)` locked | `OpticalFloatingDock` | `glass` / `glassLine` |
| Spectral Curves (R / G / B) | `#FF8660` / `#74E7BF` / `#5EBDFF` | `#D64E34` / `#20986C` / `#2672D2` | `81λ` RGB channels | `redRay`, `greenRay`, `blueRay` | `curveRed`, `curveGreen`, `curveBlue` |
| Destructive / Failed Status | `#E05246` | `#C93B30` | Semantic alert | semantic red | `danger` |

### 2.2 Dimensional, Spatial & Motion Standards

- **4 pt / 4 dp spatial rhythm:** `4 pt` (micro gaps, dock padding), `8 pt` (control rows, inline spacers), `12 pt` (compact card/bar spacing), `16 pt` (standard card padding), `20 pt` (sheet margins, photo well inset), `50–56 pt` (top architectural bar height).
- **Corner radius scale (`.continuous` squircles on Apple):** `4 px` (`OpticalTag`, proof badges, rebate sprocket slots), `6 px` (inputs, segmented wells, frame counter pill), `8 px` (`OpticalCard`, preset/proof list rows), `10 px` (modal sheets, output comparison cards, scope wells), `999 px` (`OpticalFloatingDock`, `OpticalMeterSwitch`, `OpticalModeToggle`).
- **Stroke & hairline ladder:** `0.5 pt` (`OpticalHairline`), `0.75 pt` (cards, inputs, secondary buttons), `1.25 pt` (Rebate Gold active borders), `1.5 pt` (Vernier needle & crop box), `2.0 pt` (active stage `NavigationRule`).
- **Ergonomic minimum targets:** macOS `26–32 pt` pointer controls (plus keyboard shortcuts `⌘0`, `⌘1`, `⌘Z`, `⇧⌘Z`); iPadOS `≥ 44 × 44 pt` touch targets; Android `≥ 48 × 48 dp` touch targets.
- **Motion & haptic detents:** `LensReveal` glass wipe (`520 ms`, cubic-out `1 - (1-t)³`), `OpticalMeterSwitch` / pill transitions (`180 ms`, damped spring), bayonet filter twist-lock (`360 ms`, `18°` seat), and major EV stop detents (macOS `NSHapticFeedbackManager` `.alignment`, iPadOS `UIImpactFeedbackGenerator(.light)`, Android `HapticFeedbackConstants.CLOCK_TICK`). All animations cut immediately to end state when `accessibilityReduceMotion` / reduced motion is enabled.

> **Brand mark exception:** In `FilmIdentity.drawMark` (`native/Brand.swift`), the 5th prism dispersion ray intentionally stays physical spectrum red (`#EB5E45`) as part of the optical prism spectrum (`#9E89FF → #5EBDFF → #74E7BF → #FFCF7A → #EB5E45`).

### 2.2 Non-Negotiable Color Rules

1. **Photo wells never turn white.** `photoWell` / `well` stays neutral near-black (`#09090B` / `#0B0B0D`) in both Darkroom and D50 Light Table modes so print contrast and black points are judged consistently. Floating docks over the photo well always stay smoked dark glass with light ink and luminous `#E2A13B` indicators.
2. **Android Camera stays Darkroom.** `CameraScreen.kt` always pins to `DarkroomPalette` so live viewfinder chrome never flares into the photographer’s eye.
3. **Strict Rebate Gold discipline:**
   - **Use `signal` for:** Vernier needles, reticle calibration chevrons and live crosshairs, seated 12-o’clock filter alignment ticks, active measurement values/borders, numbered section eyebrows (`01 / ...`), active/pinned/modified tags, and active dots.
   - **Never use `signal` (or legacy orange/coral `#FF7852`, `#E8623C`, `.orange`) for:** primary CTA button fills, full-bleed backgrounds, or arbitrary decorative accents.
4. **No hardcoded dark-only tokens in polarity-aware UI.** Never write `.foregroundStyle(.white)`, `Color.white.opacity(...)`, legacy global `silver`, `hairline`, `Color.marker`, or hardcoded dark fills inside views that can render in D50 Light Table mode—except explicitly inside permanently dark containers (`photoWell`, `reticleWell`, `OpticalFloatingDock`, dark scrim badges over photography, or dark anodized filter bezels).

---

## 3. Typography, Numerics & Micro-Copy

- **Monospaced instrument voice (`design: .monospaced` / `FontFamily.Monospace`):**
  - Numbered section eyebrows: `01 / FILM EXPOSURE`, `02 / EMULSION & OPTICS`, `01 / DIGITAL FINISH`, `01 / COLOR HEAD`, `01 / EMULSION VAULT`, `01 / ARCHIVAL LEDGER` (`8.5–10 pt`, uppercase, tracking `+0.8…+1.2`, medium/semibold).
  - Live measurements and telemetry: EV readouts (`+0.33 EV`, `-0.50 EV`), warmth/tint (`W +0.06 · T -0.02`), wavelengths (`545 nm`), frame indices (`01 / 12`, `01A`), 35mm rebate metadata (`C-41`, `E-6`, `5500K`, `400`, `36MM`), and floating dock labels (`FIT`, `1:1`, `STRIP`, `ROLL`, `SPLIT`, `CROP`, `4×`).
  - **Tabular digits are mandatory** (`.monospacedDigit()` on Apple; `fontFeatureSettings = "tnum"` or `FontFamily.Monospace` on Android) on every readout that updates during dragging or metering so layouts never jitter horizontally.
- **Grotesque sans-serif editorial voice:**
  - Stock titles (`Portra 400`, `Ektachrome 100`), stage headers (`Develop`, `Output`, `Finish`), sheet titles, and explanatory prose.
- **Terminology consistency:**
  - Follow the [Computational Film vocabulary](#11-computational-film) for product language. Keep established control labels and individual stock names intact.
  - Always distinguish **Develop** (film exposure & emulsion chemistry), **Output** (print paper, direct scan, or slide view), and **Finish** (optional digital edits in a reversible draft).
  - Use plain photographic language (`Film Exposure`, `Print Exposure`, `Printer Exposure`, `Scan Balance`, `Digital Exposure`, `Lab Tech`, `Camera Exposure`, `Linear RAW`). Never expose internal JSON field names or engine codes in user-facing labels.

---

## 4. Layout & Ergonomic Architecture

### 4.1 Top Navigation Bar (Anti-Overlap Invariant)

Every editor top bar (`CommandBar` on Mac, `Studio.bar` on iPad) **must never render stage tabs (`Develop · Output · Finish`) in a `ZStack` or `.overlay` above sibling navigation elements** (back button, roll name, frame pagination `< 01 / NN ▾ >`, or right-hand action icons).

- **Required pattern:** Lay out all three regions inline inside one `HStack`:
  `[Left Cluster: Back + Hairline + Frame Counter] — Spacer(minLength: 8) — [Stages (.fixedSize())] — Spacer(minLength: 8) — [Right Actions]`
- **Responsive breakpoint:** When width cannot comfortably hold all three regions with breathing room (iPad: `< 1080 pt` inside a roll or `< 880 pt` for a single photo), drop the frame counter and stage bar cleanly onto a hairline-separated second row (`HStack { counter; Spacer(minLength: 8); stages }`, stacking below `490 pt`).
- **Frame counter compactness:** Anchor the pagination counter directly beside the Back button (never floating with a left `Spacer` into the middle of the bar), with fixed-size chevron targets and monospaced `01 / NN` formatting (`%02lld` with `Int64(...)` on Apple to satisfy strict Foundation format checks).

### 4.2 Workbench Geometry (Develop & Output)

- **Mac & iPad Landscape (`width ≥ 980 pt`):** Asymmetric two-zone layout separated by a `0.5–1 px` vertical `OpticalHairline`:
  - **Left Zone:** Calibrated darkroom `photoWell` containing the photograph, floating smoked-glass `OpticalFloatingDock` (`FIT`, `1:1`, `STRIP`, `ROLL`, `SPLIT`/`DETAIL`, `CROP`, `OUTPUTS`/`PIN`), and optional toggleable bottom tray (**5-frame Linked-Crop Strip** or **35mm perforated Roll Filmstrip**).
  - **Right Zone:** Fixed-width `OpticalInstrumentRail` (`364–404 pt` on Mac, `384 pt` on iPad landscape) housing numbered optical instrument modules (`01 / EXPOSURE` + Vernier tape + on-demand Exposure curve, `02 / EMULSION & OPTICS` + `ArchivalRebateBadge` + gate selector + `81λ` `SpectralSensitivityCard` + `OpticalFilterBayInline` + finish micrometers, `Lab Tech` switch + ledger, and full-width monochrome inverted `Export` CTA).
- **iPad Portrait / Split View / Android Phones:** Stacked layout with the photograph in the neutral darkroom `photoWell` above the instrument deck, preserving access to every control, stage, and secondary sheet.

#### Hierarchy in the instrument rail

- Give the exposure value the largest type in the rail. Use regular weight and tabular digits. When there is just one adjustment, the number opens precise entry and there is no need for a second selection button.
- Use Rebate Gold for the two-digit section number. Set the title in primary ink and the range in secondary ink. Keep the ledger flat, with three equal columns, vertical hairlines and a gold total.
- Put the eight film gates in one segmented control. The active segment uses the elevated surface. Leave space around each lens and mark its selection on the ring and under the name. Keep the brightest inverted fill for the primary action.
- Open **Spectrum** from the emulsion heading. Plot the 81 samples from 380 to 780 nm on a dark well in either polarity. Place ticks at their measured positions with `x = width × (nm − 380) / 400`.
- Keep the live EV number and ruler together. **Exposure curve** opens an illustrative response curve with a single neutral trace and a gold point. On Apple the curve is draggable. On Android use the main scale for edits. Keep the two-axis **Color balance** pad in Output, labeled and free of radial graduations.
- Align the stock name with the exposure value. Place the smaller rebate and disclosure arrow at the trailing edge. Use sentence case for secondary actions. Use a thin rim, an open Bare position and a matte tint sample in the rail. Reserve optical reflections and detailed machined surfaces for the full mount.
- Line up Grain, Halation and Diffusion or Acutance on compact scales in the Mac and landscape iPad rails. Use 0–2× with 0.05× increments. Keep wheel scrolling available for the rail and preserve touch targets at short heights.
- Use a translucent light selection inside the smoked dock. Keep captions and progress messages clear of its controls.

### 4.3 Finish Workspace (`ScanStudio` / `ScanDeck` / `ScanWorkspace`)

- **Inspection bar stability (Mac Finish `Fit` invariant):**
  - `Fit` and `1:1` MUST be two separate stationary pills (`⌘0` / `⌘1` on Mac) inside a segmented well—never a single button whose label mutates and shifts adjacent buttons under the pointer.
  - `Clipping` and `Bypass` MUST be click-toggle buttons (never `DragGesture(minimumDistance: 0)` hold buttons that can wedge gesture state on macOS).
  - `canvasArea` MUST apply `.contentShape(Rectangle()).clipped()` so oversized `1:1` native tiles cannot intercept pointer events over `comparisonBar` or `topBar`.
  - Leaving `1:1` MUST immediately cancel any in-flight `detailTask`, clear `detailImage`, and ensure `mainImage` reloads if absent. Serial backend queues (`Studio.requestFrames`) must honor task cancellation before executing heavy RAW decodes.
- **Interactive reticles:** Finish displays `Tone Loupe` in **Tone** and an interactive 2D `Color Head` (`Warmth × Tint`) in **Color** across Mac, iPad, and Android. Read-only reticles MUST NOT attach `DragGesture` handlers so vertical scrolling inside inspector rails is never hijacked.

---

## 5. Canonical Component Library

Reuse existing shared primitives before inventing new controls.

| Concept | Apple (`native/`) | Android (`android/.../ui/`) | Usage Standard |
|---|---|---|---|
| Polarity & Palette | `OpticalPalette`, `@Environment(\.opticalLightTable)` (`Brand.swift`) | `OpticalPalette`, `LocalOpticalPalette` (`Theme.kt`) | Source all surface, ink, hairline, CTA, and signal colors from the active palette. |
| Mode Switcher | `OpticalModeToggle` (`OpticalInstrument.swift`) | `OpticalModeToggleButton` (`OpticalInstrument.kt`) | Darkroom / Light Table toggle in top bars and Finish headers. |
| Section Eyebrow | `OpticalSectionHeader` (`OpticalInstrument.swift`) | `OpticalSectionHeader` (`OpticalInstrument.kt`) | Numbered monospaced header (`01 / ...`) with optional trailing telemetry/action. |
| Sheet / Modal Header | `OpticalSheetHeader` (`OpticalInstrument.swift`) | Top eyebrow + title + trailing actions (`DarkroomSheets.kt`) | Every modal sheet opens with an eyebrow index, concise title, optional subtitle, and hairline divider. |
| Hairline Divider | `OpticalHairline` (`OpticalInstrument.swift`) | `HorizontalDivider(thickness = 0.5.dp, color = p.line)` | Crisp 0.5–1 px Swiss rules between instrument zones. |
| Card Container | `OpticalCard` (`OpticalInstrument.swift`) | `Surface` with `p.surface`, `0.75–1.dp` `p.line` border | Structured cards for settings, presets, proofs, export summaries, and lighting groups. |
| Primary & Secondary CTAs | `OpticalPrimaryButton`, `OpticalSecondaryButton` (`OpticalInstrument.swift`) | Monochrome `p.invBg`/`p.invInk` buttons & `OpticalPill` (`OpticalInstrument.kt`) | Primary = monochrome inverted; Secondary = `p.surface`/`p.line` (highlights border/text in `p.signal` when active). |
| Status / Metadata Tag | `OpticalTag` (`OpticalInstrument.swift`) | `OpticalPill` / monospaced badge (`OpticalInstrument.kt`) | `DIGITAL`, `EMULSION BENCH`, `PINNED`, `MODIFIED`, `DEFAULT`, `EXPERIMENTAL`. |
| Instrument Switch | `OpticalMeterSwitch` (`OpticalInstrument.swift`) | `OpticalMeterSwitch` (`OpticalInstrument.kt`) | Anodized monochrome pill switch (never default green/blue OS toggle colors in optical rails). |
| Telemetry Ledger | `OpticalLedger` (`OpticalInstrument.swift`) | `OpticalLedger` (`OpticalInstrument.kt`) | Monospaced key/value readout strips (`MANUAL / LAB / TOTAL`, `SHUTTER / ISO / EV / STOCK`, export summary). |
| 35mm Emulsion Badge | `ArchivalRebateBadge`, `OpticalCompactRebateBadge` (`OpticalInstrument.swift`) | `ArchivalRebateBadge` (`OpticalInstrument.kt`) | Perforated sprocket rebate badge showing process (`C-41`, `E-6`, `ECN-2`, `INST`), illuminant (`5500K`, `3200K`, `D50`), and ISO speed. |
| Calibrated Micrometers | `VernierTape`, `VernierRangeBar`, `CalibratedScale` (`Brand.swift`) | `OpticalCaliperSlider` (`OpticalInstrument.kt`) | Etched tick rules with Rebate Gold chevron needle; prefer over bare OS `Slider` in every Develop, Finish, Stock Lab, and Batch sheet. |
| Circular Reticles | `OpticalReticleView` (`OpticalInstrument.swift`) | `OpticalReticle` (`OpticalInstrument.kt`) | H&D / E-6 Sensitometer, interactive 2D Color Head, Finish Tone Loupe, and Crop Horizon level. |
| Spectral Sensitivity | `SpectralSensitivityCard` (`OpticalInstrument.swift`) | `SpectralSensitivityCard` (`OpticalInstrument.kt`) | Continuous `81λ` (`380–780 nm`) spectral sensitivity curves over a dark `reticleWell`. |
| Floating Photo Dock | `OpticalFloatingDock` (`OpticalInstrument.swift`) | `OpticalFloatingDock`, `OpticalDockButton` (`OpticalInstrument.kt`) | Smoked dark glass capsule anchored cleanly over `photoWell`. |
| Text Input Styling | `p.surface` fill + `p.lineStrong` 0.75 pt border (`p.ink` text) | `opticalTextFieldColors()` (`OpticalInstrument.kt`) | Guaranteed legibility in both Darkroom and D50 Light Table modes. |

---

## 6. Physical Optics & Spectral Filter Standard

Spectral lens filters (`81A`, `81B`, `81C`, `85`, `85B`, `80A`, `82A`, `82C`, etc.) are a signature tactile highlight across Mac, iPad, and Android (`native/SpectralFilters.swift`, `native/FilterDataSheet.swift`, `android/.../SpectralFiltersUi.kt`):

1. **Machined hardware fidelity:** Every full-size Bayonet Lab filter ring renders an anodized matte barrel with fine radial micro-knurling, recessed inner thread bevel, multi-layer anti-reflective glass coating glint, Beer-Lambert edge absorption tint, and a 12-o’clock engraved alignment tick that illuminates in **Rebate Gold (`#E2A13B`)** when seated.
2. **Optical truthfulness:** Loose filter glass is backlit to show its real D55 spectral tint; once seated over the lens opening, the aperture displays the *actual spectrally developed photograph* without applying a fake second tinted overlay.
3. **Interactive mount & reveal:**
   - Inline rail bay (`OpticalFilterBayInline`) gives one-tap mounting from Develop. Mark selection with a gold 12-o’clock tick and an underline beneath the filter code.
   - Full bayonet filter mount supports drag/tap twist-lock seating and opens the tabbed **Filter Data Sheet** (`Overview`, `Transmission`, `Data`) in matching Darkroom or D50 Light Table polarity.
   - Changing a filter triggers the skewed optical glass meniscus `LensReveal` wipe across the photograph (instantly suppressed when `accessibilityReduceMotion` / reduced motion is enabled).

---

## 7. Secondary Flows, Sheets, Popovers & Camera HUD

### 7.1 Mandatory Polarity Propagation

Every presented container must inherit the active workspace polarity explicitly so a user on D50 Light Table is never flashed by a dark modal (or vice versa):

- **Apple (SwiftUI):** Pass `.environment(\.opticalLightTable, lightTable)` and `.preferredColorScheme(lightTable ? .light : .dark)` onto every `.sheet`, `.popover`, and `.fullScreenCover` root view.
- **Android (Compose):** Keep all `ModalBottomSheet` and `Dialog` surfaces inside `LocalOpticalPalette` (`containerColor = p.rail` or `p.bg`, `contentColor = p.ink`) and use `opticalTextFieldColors()` for all text inputs.

### 7.2 SwiftUI Popover State Safety (Mac & iPad)

Never render a computed property of an *uninstalled* SwiftUI `View` struct inside a `.popover` or `.sheet` (e.g., `FilmControl(m: m).contact`). SwiftUI will log *"Accessing State's value outside of being installed on a View"* and freeze `@State` / `@ViewState` controls inside that popover. Always wrap popover content in a dedicated, properly installed `View` struct (like `FilmControlPopover`, `LabReadoutPopover`, and `ParameterEditorPopover` in `native/Controls.swift`).

### 7.3 Secondary Flow Checklist

Every secondary flow across Mac, iPad, and Android must conform to these patterns:
- **Emulsion Vault / Stock Picker:** Numbered header (`01 / EMULSION VAULT`), family tabs/sections with collapsed `Under Review` categories (`Color Negative`, `Cinema`, `Reversal`), 35mm perforated rebate badges, and Rebate Gold selection stroke.
- **RAW Exposure & Metering:** Structured telemetry ledger (`Camera Exposure` / `Linear RAW` segmented toggle, `Auto exposure` switch, EXIF & profile gain details, `Reset exposure`), never a bare system alert.
- **Stock Lab:** Numbered emulsion bench sections, Light-Table-aware characteristic plots with dashed baseline comparison, `CalibratedScale` / `OpticalCaliperSlider` micrometers, and monochrome inverted `Apply` CTA.
- **Proofs, History & Presets:** Archival ledger header, `OpticalCard` rows, `OpticalTag` badges (`PINNED`, `MODIFIED`, `DEFAULT`), smoked-glass Pin & Compare toolbar, and etched strength caliper.
- **Batch Sync, Lighting Groups & Batch Export:** `OpticalSheetHeader`, `OpticalCard` proposals/queues, etched strength/quality calipers, Rebate Gold warmth/tint telemetry readouts, and monochrome inverted commit CTAs.
- **Android Optical Viewfinder Camera (`CameraScreen.kt`):** Pinned to `DarkroomPalette`; 1 px corner gate fiducials, edge center registration ticks, engraved focal/aspect spec badge, live monospaced `SHUTTER / ISO / EV / STOCK` ledger via read-only `SpectralCameraController` telemetry listener, knurled shutter release ring with 12-o’clock Rebate Gold index pip, physical mounted filter badge, and `ModalBottomSheet` camera settings.

---

## 8. Hard Engineering Invariants

Design and UI updates must **never** alter or compromise core computational or platform invariants:

1. **Zero renderer/stock drift:** Do not modify film stock calibrations, `filmcomputer/stock_versions.json` (all installed revisions must pass `research.stock_versions check`), spectral math, or `.film.json` recipe schemas/replay during UI changes.
2. **RAW Camera Exposure & Android Camera2 sRGB:** Keep **Camera Exposure** as the RAW default across Mac, iPad, Android, and CLI, and keep Android `ViewfinderCalibration.kt` IEC sRGB tonemapping untouched (see [AGENTS.md](AGENTS.md#raw-exposure--android-camera-parity)).
3. **Standalone target hygiene:**
   - `native/Brand.swift` must continue compiling standalone for `native/build-icon.sh` (`OpticalPalette` and `opticalLightTable` stay in `Brand.swift`).
   - `native/SpectralFilters.swift` and `native/FilterDataSheet.swift` must continue compiling with `-D FIELD` for `bash native/build-field.sh`.
   - Always format Swift `Int` values via interpolation or `%lld` with `Int64(...)`—never `String(format: "%d", intVal)` or `"%02d"`.

---

## 9. Pre-Ship Verification Checklist for UI Changes

Before committing any UI or design change:

1. **Color hygiene audit:** Confirm zero stray legacy coral/orange hexes (`#FF7852`, `#E8623C`, `#FF815D`) and zero unintentional `.foregroundStyle(.white)` / `Color.white.opacity(...)` on Light Table chrome.
2. **Both polarities verified:** Check modified screens, sheets, popovers, and text fields in both **Darkroom** and **D50 Light Table** modes.
3. **Top-bar & responsive checks:** Verify no element overlaps `Develop · Output · Finish` or frame pagination at compact and wide sizes (Mac `1000 px` & `1280+ px`; iPad `834 pt` portrait, `1133–1210 pt` landscape with roll, `1376 pt` landscape; Android compact phone & tablet).
4. **Motion & accessibility:** Ensure animations honor `reduceMotion` and interactive controls retain accessibility identifiers and `≥ 44 pt` / `48 dp` touch targets on iPad/Android.
5. **Cross-platform builds & tests:**
   - Core invariants: `tests/test_raw_exposure.py`, `research.stock_versions check`
   - Mac & Field: `bash native/build.sh --install`, `bash native/build-field.sh`, `ScanWorkspaceChecks`, `ScaleChecks`, `StockLabChecks`
   - iPad: `bash native/iPad/prepare.sh`, Simulator `PadChecks`, Release build & install on paired iPad
   - Android: `./gradlew testDebugUnitTest compileDebugAndroidTestKotlin --rerun-tasks`, `bash android/build.sh debug`
6. **Parity note:** Record any intentional platform difference or unverified physical hardware check in [README.md — Mac and iPad parity](README.md#mac-and-ipad-parity).
