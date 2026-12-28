# Film Computer — Art Direction Studies

Two standalone, high-fidelity native macOS design prototypes built in an isolated git worktree (`prototype/art-direction`), both powered in-process by Film Computer's real C++17 / Metal / LibRaw core, all 39 film emulsions, Wratten spectral filters, Lab Tech metering, and live Scan/Finish scopes.

Open [index.html](index.html) in any browser for an interactive split-curtain comparison of all 12 Retina captures, or launch either working Mac app directly from this checkout.

## 1 · Nothing Edition — `Film Computer (1)`

- **Build & Launch:**
  ```bash
  bash native/ArtDirection/build-nothing.sh
  open "Film Computer (1).app"
  ```
- **Design Language:** London industrial transparency — procedural 5×7 circular **Ndot** dot-matrix display font, Obsidian OLED (`#000000` / `#111214`) and Chalk Matte (`#EAEAE5`) hardware toggle with a pure neutral black optical well, exposed faint optical traces and corner micro-screws, segmented white LED **Glyph Exposure Arc**, continuous circular-dot Vernier tape with 5 live linked proof frames, transparent smoked-glass **X-Ray Cartridges** (3-layer emulsion cue + 9-band spectral dot signature + DX pads), Finish dot-matrix sliders with live quantized dot-matrix RGB Histogram/Curve/Waveform scopes, singular **Nothing Red (`#D71921`)** discipline, and an interactive **`FC (1) // Design Spec`** window (`⌘/`).

## 2 · Teenage Engineering Edition — `Film Computer OP–FC`

- **Build & Launch:**
  ```bash
  bash native/ArtDirection/build-te.sh
  open "Film Computer OP-FC.app"
  ```
- **Design Language:** Stockholm CNC-milled field hardware — bead-blasted **Field Aluminum** (`#E4E3DF`) and **OP–XY Stealth** (`#1E1F22`) chassis toggle with Torx corner fasteners, **4 simultaneous OP-1 color-coded rotary encoders** (Signal Orange, Sky Blue, Field Green, Cap Bone) with knurled collars and Shift-fine/scroll/double-click-reset behavior, a recessed **Black OLED vector instrument display** showing live animated H&D curves + grain/halation/MTF optics in Develop, a live 3200 K Color Enlarger optical schematic with rotating dichroic dials in Output, and a live RGB Oscilloscope + Tone Curve in Finish; circular-in-square OP-1 keycaps with drilled LED pinholes, TP-7 motorized 35 mm film reel bay, 39 geometric film cassettes, collapsible 5-frame exposure strip, and an interactive **`OP–FC // Industrial Spec`** poster window (`⌘/`).

## Verification & Retina Capture Suite

Run the headless verification harness to assert all 39 stocks, live Metal rendering, Finish RGB scopes, and regenerate all 12 Retina PNG captures under `.work/art-captures/`:

```bash
swiftc -swift-version 5 -parse-as-library -D ART_TEST -module-cache-path "$PWD/.work/swift" \
    -import-objc-header native/iPad/Core/Bridge.h \
    native/Brand.swift native/FilmModel.swift native/ExportMetadata.swift \
    native/ScanModel.swift native/ScanScopes.swift native/ScanPresets.swift \
    native/ScanHistory.swift native/ScanBatch.swift native/ScanLightingGroups.swift \
    native/ScanBatchExport.swift native/MacLibrary.swift native/CropEditor.swift \
    native/MacNativeEngine.swift native/Engine.swift native/Studio.swift \
    native/SpectralFilters.swift native/FilterDataSheet.swift native/VisualScale.swift \
    native/ArtDirection/Shared/ArtShared.swift \
    native/ArtDirection/Nothing/*.swift \
    native/ArtDirection/TeenageEngineering/*.swift \
    tests/ArtDirectionChecks.swift \
    .work/mac/libFilmComputerCore.a .work/mac/libLibRaw.a \
    -lc++ -lz \
    -framework Metal -framework Accelerate -framework Vision -framework CoreML -framework ImageIO -framework CoreGraphics \
    -o .work/art-direction-checks && .work/art-direction-checks
```
