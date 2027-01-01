<a id="film-computer--user-guide--platform-reference"></a>

# Film Computer

**A darkroom for computational film.**<br>
*Expose light. Develop color. Invent emulsions.*

## User Guide & Platform Reference

Film Computer is a digital darkroom for still photographs. Start with a RAW file, TIFF or JPEG. Choose a stock in **Develop**, decide how to print, scan or view it in **Output**, then make any final adjustments in **Finish**.

- **First photograph** · Follow [Develop, Output and Finish](ScanGuide/README.md) or [try one photograph](../README.md#try-one-photograph).
- **Interactive field manual** · Open [the offline guide](UserGuide/index.html) in a browser to explore exposure, filters, grain and the stock catalog.
- **Platform reference** · This guide covers Mac, Mac Field, iPad, Android and the command line. See the [README](../README.md) for builds and parity notes.
- **Further reading** · [Design standard](../Film-Computer-Design-Standard.md) · [Interactive design guide](Design-Standard/index.html) · [Product and research strategy](../Film-Computer-Strategy.md)

---

## Contents

1. [Computational Film](#1-computational-film)
2. [Spectral Development in Eight Stages](#2-spectral-development-in-eight-stages)
   - [Stage 1 · RAW & Image Input (Camera Exposure)](#stage-1--raw--image-input-camera-exposure)
   - [Stage 2 · Pre-Film RAW Fidelity](#stage-2--pre-film-raw-fidelity)
   - [Stage 3 · 81-Band Spectral Reconstruction & Wratten Lens Filtration](#stage-3--81-band-spectral-reconstruction--wratten-lens-filtration)
   - [Stage 4 · Emulsion Optics, MTF Spread & Layered Halation](#stage-4--emulsion-optics-mtf-spread--layered-halation)
   - [Stage 5 · Film Development & 3×3 Asymmetric Interlayer DIR](#stage-5--film-development--33-asymmetric-interlayer-dir)
   - [Stage 6 · Adjacency Effects & Two-Population Density-Varying Grain](#stage-6--adjacency-effects--two-population-density-varying-grain)
   - [Stage 7 · Enlarger Print, Lab Timing, Direct Scanner & Slide Viewing](#stage-7--enlarger-print-lab-timing-direct-scanner--slide-viewing)
   - [Stage 8 · Post-Development Finish, Geometry & Delivery](#stage-8--post-development-finish-geometry--delivery)
3. [Film Stock Catalog](#3-film-stock-catalog)
4. [Darkroom Workflow & Feature Set](#4-darkroom-workflow--feature-set)
   - [Develop, Output & Finish Stages](#develop-output--finish-stages)
   - [Optical Instrument v3 Interface & Vernier Controls](#optical-instrument-v3-interface--vernier-controls)
   - [Spectral Lens Filters & Lab Balance](#spectral-lens-filters--lab-balance)
   - [Lab Tech (Photographic Intelligence)](#lab-tech-photographic-intelligence)
   - [Stock Lab and Digital Emulsions](#stock-lab-and-digital-emulsions)
   - [Finish Workspace, Scopes, Proofs & Presets](#finish-workspace-scopes-proofs--presets)
   - [Library, Rolls, Batch Editing, Lighting Groups & Export](#library-rolls-batch-editing-lighting-groups--export)
   - [Crop, Straighten & Metadata Preservation](#crop-straighten--metadata-preservation)
5. [Android Live Spectral Camera](#5-android-live-spectral-camera)
6. [Versioning, Rollback, Opt-In Experiments & Reproducible Recipes](#6-versioning-rollback-opt-in-experiments--reproducible-recipes)
7. [Simulation Boundaries & Deliberate Non-Defaults](#7-simulation-boundaries--deliberate-non-defaults)
8. [Cross-Platform Parity Matrix](#8-cross-platform-parity-matrix)

---

<a id="1-what-film-computer-is-and-how-the-platform-fits-together"></a>

## 1. Computational Film

Computational film is a photographic medium made in software. Each stock is a **digital emulsion** that determines how light becomes an image. Film Computer estimates the light at each pixel across 81 wavelengths, then models how the emulsion responds to that exposure. We call this process **spectral development**.

### One photograph, two ways to develop it

| In Develop | In Output | What to look for |
|---|---|---|
| Choose **Portra 400** to make a **digital negative**. | Switch from **Endura** to **Lab Scan M**. | Compare the contrast of a paper print with a direct scan of the same negative. |
| Choose **Ektachrome 100** to make a **digital transparency**. | Switch from **Lightbox** to **Lab Scan**. | Look at the brightest areas. Lightbox shows the tint of the clear film base. Lab Scan treats that base as white. |

Try moving **Film Exposure** in Develop. It changes how much light reaches the emulsion. Now leave that setting alone and change the output. You’re viewing the same developed image a different way.

A **film simulation** models a particular physical stock, such as Ektachrome 100. The name tells you which film inspired the model. [Independent measurements](#7-simulation-boundaries--deliberate-non-defaults) are needed to say how closely it matches. Computational film also includes **Original 01**, an emulsion created in Film Computer, and the stocks you design in [Stock Lab](#stock-lab-and-digital-emulsions).

**Keep the source and the recipe together.** A DNG is a source file. The digital negative or transparency is the image formed during development. A TIFF or JPEG export shows your chosen output. The `.film.json` recipe records the settings you need to develop the source again.

### Single Source of Truth Across Five Interfaces

![Figure 01 · Single Source of Truth Across Five Interfaces](assets/user-guide/01-platform-architecture.svg)

All five interfaces share a development model and exchange `.film.json` recipes. Film Computer uses lookup tables (LUTs) to speed up individual steps, including film exposure and printing. Other steps, such as halation, depend on the light in neighboring pixels. A single RGB lookup table cannot capture that spatial behavior.

| Layer | Implementation | Role |
|---|---|---|
| **Computational Reference** | Python (`filmcomputer/*.py`) | Double-precision spectral integration, profile compilation, CLI `./film`, private visual log, and golden parity reference. |
| **Shared Native Core** | C++17 + Objective-C++ + Metal + LibRaw 0.22.2 (`native/iPad/Core/`, `filmcomputer/*_kernel.cpp`, `*.hpp`) | Compiled directly into Mac (`Film Computer.app`), Mac Field (`Film Computer Field.app`), iPad (`FilmComputerPad`), and Android JNI (`libfilmcomputer_jni.so`, `arm64-v8a` & `x86_64`). Zero runtime Python dependency in native apps. |
| **Calibration Packs (`.fcp` / `0x4643500B`)** | Packed by `native/iPad/prepare.py` | Compact binary material packs (`shared.fcp` `0x46435332` global spectral mesh + 4 illuminant SPDs, plus per-stock `<stock>.fcp` files embedding all 5 negative output calibrations including `drum_scan`, asymmetric 3×3 DIR matrices, two-population grain tables, layered halation tables, and 6 81-band B&W silver-halide sheet packs; `catalog.json` metadata & camera profiles). |
| **GPU Real-Time Preview** | Metal (`Preview.metal` on Mac/iPad; `preview.metal` in Python) & OpenGL ES 3.0 (`SpectralGlRenderer.kt` on Android Camera) | Interactive ~2 ms previews on Apple GPUs (verified to ≤ 1 LSB / 16-bit vs CPU across all 39 stocks) and live Camera2 viewfinder rendering on Android. |
| **Recipe Exchange (`.film.json`)** | `filmcomputer.photo.1` & `filmcomputer.photo.2` | Self-verifying JSON sidecars pinning source SHA-256, RAW exposure mode/anchor, stock revision, exact renderer SHA-256, Lab Tech decision, Stock Lab variation, crop/straighten geometry, and optional Finish edits. |

---

<a id="2-how-far-the-simulation-goes-the-8-stage-physical-pipeline"></a>

## 2. Spectral Development in Eight Stages

![Figure 02 · From the source photograph to the finished image](assets/user-guide/02-pipeline-overview.svg)

```text
RAW Bayer / X-Trans Mosaic (or Wide 16-bit TIFF / SDR)
  │
  ├─[Stage 1] LibRaw 0.22.2 / Wide TIFF Decode + Camera Exposure Baseline (or Tone Curve)
  │             └─ Optional Daylight-Gate Decode (Tungsten stocks & One-light mode)
  │
  ├─[Stage 2] Pre-Film RAW Fidelity
  │             ├─ 2a. Bayer color noise reduction for all profiles (BayerChromaClean.hpp)
  │             └─ 2b. Partial highlight recovery for color negatives (PartialHighlight.hpp)
  │
  ├─[Stage 3] 81-Band Spectral Reconstruction (380–780 nm, 5 nm) + Compensated Wratten Lens Filter
  │
  ├─[Stage 4] Physical Gate Scaling (mm → µm/px) + Emulsion MTF Scatter + Layered Halation
  │
  ├─[Stage 5] H&D Sensitometry + 3×3 Density-Coupled Asymmetric Interlayer DIR (25 Negatives)
  │             (Symmetric tanh DIR for Slides, Instant, Original & Legacy Negative Revisions)
  │
  ├─[Stage 6] Spatial Adjacency Inhibition + Pixel-Area Two-Population Density-Varying Grain
  │             (Deterministic Philox4x64-10 in global full-frame coordinates)
  │
  ├─[Stage 7] Viewing / Printing / Scanning Process
  │             ├─ Negatives: 3200 K Enlarger (+ 40% Lab Timing or 0% One-light) → Endura / CA II / 2383 → D50
  │             ├─ Negatives (Scan): ISO Status M Densitometry → Matched Dye Unmixing → ACES RRT/ODT (Lab Scan M)
  │             ├─ Reversal Slides: Bare D50 Lightbox or Clear-Base-Normalized Lab Scan
  │             ├─ Instant (FP-100C): Direct D50 Peel-Apart Positive Print
  │             └─ Original 01 / Natural: Original Positive / Digital Reference
  │
  └─[Stage 8] Optional Digital Finish (filmcomputer.photo.2) + Linear Crop/Straighten + Gamut Compression → 8/16-bit sRGB + EXIF
```

### Stage 1 · RAW & Image Input (Camera Exposure)

![Figure 03 · Stages 1–2 · Camera Exposure Curves, Chroma-Only Bayer Shadow Cleanup & Partial Highlight Recovery](assets/user-guide/03-raw-fidelity.svg)

*Source:* `filmcomputer/photo.py`, `filmcomputer/camera_exposure.py`, `filmcomputer/camera_profile.py`, `native/iPad/Core/Input.cpp`, `native/iPad/Core/Tiff.mm`

- **Scene-Referred Linear Rec.2020:** RAW files (`.3fr`, `.arw`, `.cr2`, `.cr3`, `.dng`, `.nef`, `.orf`, `.raf`, `.rw2`, etc., up to **200 MP active / 240 MP sensor**) are decoded via LibRaw 0.22.2 directly into floating-point linear Rec.2020 with `no_auto_bright = 1` and `HighlightMode.Blend`.
- **Camera Exposure Default (Never Hardcoded `0 EV`):** Across Mac, iPad, Android, and CLI, new RAW imports default to **Camera Exposure** with `0.0 EV` manual offset, **Auto exposure** off, and **Lab Tech** off:
  - **Hasselblad X2D 100C (`.3fr`):** Uses a calibrated v2 luminance-preserving tone curve (scaling RGB uniformly so chromaticity and values above `1.0` stay intact; v1 recipes retain their original flat `+2.0 EV` anchor).
  - **Samsung Galaxy S24 Ultra (`.dng`, `SM-S928*`):** Combines the calibrated `+1.75 EV` DNG profile with the file's signed EXIF `BaselineExposure` tag (`50730`), correcting Samsung's Camera2 HAL pinning `postRawSensitivityBoostRange = [100, 100]` and writing `BaselineExposure = 0`.
  - **Other DNGs & Profiled RAWs:** Every `.dng` resolves `(cameraProfiles["dng/<make>/<model>"] ?? 0) + signed BaselineExposure`; profiled non-DNG cameras apply fixed calibrated gains (`+2.0 EV` Canon EOS 40D `.cr2`, `+2.5 EV` Panasonic DC-G9 `.rw2`, `+2.25 EV` DC-LX100M2 `.rw2`); unprofiled cameras start cleanly at `0.0 EV`. In-camera EV compensation is already baked into the sensor exposure and is **never** added a second time.
  - **Alternatives:** Switch to **Linear RAW** (`0 EV` unscaled) or enable **Auto exposure** (center-weighted metering toward 16% linear luminance, bounded `−2..+6 EV`) at any time.
- **Wide 16-bit TIFF & SDR Inputs:** Tagged TIFFs up to 200 MP decode directly to linear Rec.2020 via strip-based Image I/O / ColorSync on Apple (retaining all 65,536 distinct 16-bit Display P3 levels rather than quantizing through 8-bit ICC) and C++ uncompressed 8/16-bit TIFF reader on Android. SDR JPEG/HEIC/PNG inputs linearize conservatively and flag `latitude = display-limited` so Lab Tech guards against pushing clipped highlights.

### Stage 2 · Pre-Film RAW Fidelity

New edits of supported Bayer RAWs use **color noise reduction on every profile**. This includes Original 01, Natural, Neutral, slides, Instant, black and white, and all color negative versions. Setting **Grain to 0** removes simulated grain while keeping RAW cleanup active. X-Trans files and rendered images bypass this step. Partial highlight recovery keeps its own color negative settings.

Saved edits and recipes keep the cleanup behavior they had when saved. New RAW recipes store `raw_chroma_clean` separately from the stock version. To see the new default on an older photograph, start a fresh edit on a separate copy of the RAW.

#### 2a. Variance-Calibrated Chroma-Only Pre-Film Bayer Shadow Cleanup (`bayer-chroma-clean-v1`)
*Source:* `filmcomputer/BayerChromaClean.hpp`, `filmcomputer/bayer_chroma_clean.cpp`, `filmcomputer/bayer_chroma_clean.py`, `native/iPad/Core/Input.cpp`

At high ISO, sensor noise can show up as magenta and green speckles in dark areas. Reducing these differences before demosaicing helps keep them from spreading into larger patches during development.

- Runs **in-place on the unpacked 16-bit Bayer mosaic right before demosaicing**, identical across full-frame decodes and tiled 1:1 native zoom.
- Estimates per-channel shot gain and read-noise variance `(gain, read_var)` directly from the frame's own raw pixels (zero camera LUTs or ML).
- Separates luminance from the color differences `R−G`, `B−G` and `G1−G2` at four scales using B3-spline wavelets. Wiener shrinkage targets only the color differences.
- **Hard protection guards:**
  - Any raw site at `≥ 97%` of channel saturation is **bit-identical** (zero impact on clipped highlights or specular edges).
  - Clean low-ISO frames naturally measure tiny noise variance so shrinkage vanishes automatically: verified **99.17% edge retention** on ISO 64 brick/sky detail while cutting native ISO 3200 shadow chroma RMS by **−79.2%** on 102 MP Hasselblad X2D `.3FR` frames.

#### 2b. Deterministic Zero-ML Partial Highlight Recovery Above `1.0` (`partial-highlight-v2`)
*Source:* `filmcomputer/PartialHighlight.hpp`, `filmcomputer/partial_highlight.py`, `native/iPad/Core/Input.cpp`

Digital sensors clip hard at `1.0` per channel, causing harsh white cutoffs or false hue shifts under bright lamps, backlit panels, and skies, whereas negative film rolls off gracefully several stops above middle gray.

- Operates on both **Bayer** and **Fujifilm X-Trans** raw mosaics right after demosaicing, reconstructing linear Rec.2020 radiance above `1.0` wherever 1 or 2 raw channels saturate while at least 1 channel survives.
- Estimates true local emitter chromaticity from nearby unclipped rim pixels weighted by brightness, spatial proximity, local variance, and RGB triangle closure, then scales the surviving channel(s) to recover the missing clipped channel energy.
- **v2 Green-Dominant Anti-Pink-Banding Fix:** Under typical daylight white balance (`R_mul > B_mul > G_mul`, e.g., `[2.4, 1.0, 1.8]`), neutral bright highlights saturate **Green first** while R and B are still unclipped. `partial-highlight-v2` explicitly detects and preserves neutral green-clipped luminance without over-boosting R/B, reducing high-luminance pink banding on backlit Hasselblad X2D frames from `12.10%` down to `≤ 0.01%` while still recovering 1–2+ stops of highlight headroom (e.g., linear peak `5.22 → 10.17` on backlit panels, `5.31 → 12.56` on glowing night windows).
- **Hard protection guards:**
  - Unclipped pixels (`< 95%` sensor saturation) are **bit-identical** (`0.0` diff).
  - Pure 3-channel-clipped neutral white cores receive **zero artificial boost** (continuous weakest-channel lower bound applies only to saturated colored emitters).

### Stage 3 · 81-Band Spectral Reconstruction & Wratten Lens Filtration

![Figure 04 · Stages 3–4 · Real 81-Band Emulsion Sensitivities, Wratten Transmittance & Remjet-Free Halation](assets/user-guide/04-spectral-and-halation.svg)

*Source:* `filmcomputer/spectra.py`, `filmcomputer/filters.py`, `native/SpectralFilters.swift`, `native/FilterDataSheet.swift`

- Film emulsion sensitivities (`S_R(λ), S_G(λ), S_B(λ)`) are defined across **81 wavelength bands from 380 nm to 780 nm at 5 nm intervals**, sourced from manufacturer datasheets and pinned spectral archives.
- Because a camera captures 3 RGB values rather than 81 wavelengths, Film Computer reconstructs the smoothest physically plausible nonnegative spectrum matching each linear Rec.2020 chromaticity under the reference illuminant (D55 for daylight stocks; 3,200 K Planckian tungsten for tungsten stocks) and contracts it against the 81-band film sensitivities onto a **38×38 barycentric chromaticity exposure table** (`exposeFilm`), preserving exact linear scaling with intensity.
- **7 Compensated Spectral Wratten Glass Filters:** `81A` (+18 mired, +⅓ stop), `81B` (+27 mired, +⅓ stop), `81C` (+35 mired, +⅓ stop), `85B` (+131 mired amber daylight→tungsten conversion, +⅔ stop), `82A` (−21 mired, +⅓ stop), `82B` (−32 mired, +⅔ stop), and `80A` (−131 mired blue tungsten→daylight conversion, +2 stops).
  - Each filter's 400–700 nm spectral density curve multiplies the reconstructed 81-band light **before emulsion capture** (rebuilding the exposure LUT rather than tinting RGB after the fact).
  - Kodak's published exposure compensation is baked directly into the filter table inside `.fcp` packs—never double-compensated in RAW metering or exposure sliders.
  - Because filters act on light entering the lens, **Lab Tech always meters the unfiltered film** so swapping glass shifts color authentically instead of being cancelled out.

### Stage 4 · Emulsion Optics, MTF Spread & Layered Halation

*Source:* `filmcomputer/optics.py`, `filmcomputer/halation.py`, `native/iPad/Core/Render.cpp`, `native/iPad/Core/Preview.metal`

- **Physical Gate Scaling (`Film format`):** Every spatial optical effect is parameterized in physical **micrometers (`µm`)** and scaled by the virtual film frame's long edge (`16, 24, 36, 56, 69, 90, 120, 200 mm` — default `36 mm` full-frame, up to `200 mm` for 8×10 sheet film). Moving from 36 mm to 90 mm or 200 mm large format shrinks optical blur, halation radius, and grain size proportionally at the same pixel resolution.
- **Emulsion Scatter & Tail PSF:** Each stock's datasheet MTF is modeled as a per-channel two-component Gaussian scatter + wide optical tail applied to linear exposure before development.
- **Remjet-Free 81-Band Layered Halation (CineStill 800T):** Standard stocks include subtle anti-halation scatter, whereas CineStill 800T (Kodak Vision3 500T with its carbon remjet backing removed) runs a dedicated **81-band layered Beer–Lambert optical transport model** (`halation.py`): light passes through the blue, green, and red emulsion layers, reflects off the polyester base / air interface via an **8-term separable multi-bounce Fresnel & total internal reflection (TIR) ring PSF** plus a **diffuse pressure-plate bounce**, and re-exposes the bottom red-sensitive layer from behind. At the `1.0` default slider it delivers `32.3%` red / `3.4%` green / `0%` blue return with exact energy conservation on uniform fields (zero global red cast).

### Stage 5 · Film Development & 3×3 Asymmetric Interlayer DIR

![Figure 05 · Stages 5–6 · Portra 400 Real 3×3 Asymmetric DIR Matrix & Two-Population Density-Varying Grain](assets/user-guide/05-dir-and-grain.svg)

*Source:* `filmcomputer/material.py`, `filmcomputer/negative_fidelity.py`, `filmcomputer/negative_fidelity_kernel.cpp`

Each emulsion layer converts log-10 relative exposure `h = log10(E / 0.18) + shift` into analytical dye density `D_c(h)` via its sensitometric H&D curve (toe, straight-line gamma, and highlight shoulder).

- **Slides, Instant, Original 01 & Legacy Negatives:** Use symmetric interlayer inhibition (`h_eff = h + strength · 0.7 · tanh((h − mean(h)) / 0.7)`).
- **All 25 Color Negatives (`asym-dir-v1`, new default):** Real C-41 and ECN-2 negatives use **Developer Inhibitor Releasing (DIR) couplers** whose cross-layer inhibition is **asymmetric** (for example, strong blue-to-green and red-to-green chemical coupling, weaker distant blue-to-red coupling) and proportional to **actual developed dye activity** rather than raw log exposure. Film Computer computes:

  $$
  h_{\mathrm{eff},i} = h_i + \sum_{j \neq i} K_{ij}\,\Big(D_j\big(h_i + (s_j - s_i)\big) - D_j(h_j)\Big)
  $$

  - **Exact Neutral Invariance (`0.00e+00` drift):** On any direct neutral exposure across `−3..+3 EV`, `h_i + (s_j − s_i) = h_j`, so every term vanishes identically. Gray ramps, neutral skin balance, and exposure curves cannot drift.
  - **Zero Photo/Chart Overfitting:** Every stock's 6 off-diagonal `K_{ij} ≥ 0` couplings are fitted strictly against **310 synthetic analytic Gaussian reflectances** (never trained on ColorChecker targets or user photos), then validated on ColorChecker hue/chroma separation.
  - **End-to-End Consistency:** Matched Lab Scan M unmixing (`scanUnmixAsym`, `scanStrength = 0`), matched tungsten 4050 K fallback & 40% Lab Timing enlarger filtration, Stock Lab proportional `K` scaling (`K_draft = K · (strength_draft / strength_base)`), Lab Tech analytic/FD Jacobian derivatives, Metal GPU (`op.kind == 19` / `developFilm`), and Android's live OpenGL ES 3.0 viewfinder shader all execute the exact same 3×3 coupling.

### Stage 6 · Adjacency Effects & Two-Population Density-Varying Grain

*Source:* `filmcomputer/grain_sampling.py`, `filmcomputer/grain_v2.py`, `filmcomputer/negative_fidelity.py`, `native/iPad/Core/Render.cpp`, `native/iPad/Core/Preview.metal`

- **Chemical Adjacency (Eberhard / Mackie Line Edge Contrast):** High-density regions release exhausted developer into adjacent low-density boundaries via a physical micrometer-scale unsharp difference-of-Gaussians kernel in density space, giving crisp analog micro-contrast without digital sharpening halos.
- **Deterministic Full-Frame Grain Coordinates (Philox4x64-10):** Noise is generated per global pixel coordinate `(x, y)` using counter-based Philox4x64-10 PRNG seeded from `finish.seed` (default `137`), so a 1:1 native detail crop or streamed zoom tile reproduces the **exact same grain pattern** as a full-frame export.
- **Pixel-Area Sampling Integration:** Rather than point-sampling grain (which aliases across megapixel counts), every stock integrates grain variance over the physical area of each pixel (`µm × µm`). Downscaled interactive previews apply `pad_preview_gain` so preview texture matches 1:1 export RMS.
- **Two-Population Density-Varying Grain (`two-pop-grain-v1`, new default across all 25 color negatives):**
  - Real color negatives coat **fast coarse tabular/cubic grains** (sensitive to low shadow light) together with **slow fine grains** (dominating dense highlights).
  - Film Computer models two correlated spatial noise streams per channel scaled directly to each stock's `grain_um`: a **fine population** (`σ_fine ≈ 0.51 × grain_um`, `1.3–2.1 µm`) and a **coarse population** (`σ_coarse ≈ 1.27 × grain_um`, `3.3–5.3 µm`), blended smoothly by local normalized density `p(D)` from shadow-coarse (`p_lo ≈ 0.06–0.19`) to highlight-fine (`p_hi ≈ 0.55–0.68`) with mild physically bounded log-normal highlight skewness.
  - **Analytical 48 µm RMS Match:** Using 32-point Gauss-Legendre integration over a 48 µm circular microdensitometer aperture, `cal_gain` anchors the combined two-population RMS at `0 EV` to the stock's exact published granularity—giving organic shadow texture and cleaner, tighter highlight grain without inflating overall noise.

#### Calibrated Fidelity Parameters (Released Color Negatives)

| Stock | Current Revision | Native Output | `grain_um` | Fine / Coarse `σ` | Shadow→Highlight Fine Mix (`p_lo` → `p_hi`) | Asymmetric DIR `K` (`R←G, R←B, G←R, G←B, B←R, B←G`) |
|---|---|---|---:|---:|---|---|
| **Portra 400** | `portra400-endura-v3` | Endura | 3.8 µm | 1.93 / 4.82 µm | `[0.10, 0.14, 0.16]` → `[0.55, 0.60, 0.61]` | `0.000, 0.081, 0.201, 0.724, 0.051, 0.000` |
| **CineStill 800T** | `cinestill800t-v7` | Endura | 4.2 µm | 2.13 / 5.33 µm | `[0.13, 0.18, 0.15]` → `[0.62, 0.60, 0.62]` | `0.000, 0.122, 0.331, 0.433, 0.000, 0.000` |
| **Pro 400H** | `pro400h-v2` | Crystal Archive | 3.6 µm | 1.83 / 4.57 µm | `[0.17, 0.17, 0.14]` → `[0.68, 0.66, 0.60]` | `0.000, 0.034, 0.058, 0.287, 0.000, 0.028` |
| **Ektar 100** | `ektar100-v2` | Endura | 2.6 µm | 1.32 / 3.30 µm | `[0.06, 0.11, 0.17]` → `[0.57, 0.60, 0.61]` | `0.000, 0.036, 0.259, 0.675, 0.035, 0.000` |
| **Vision3 250D** | `vision3-250d-v2` | Kodak 2383 | 3.3 µm | 1.68 / 4.19 µm | `[0.17, 0.18, 0.19]` → `[0.61, 0.60, 0.64]` | `0.000, 0.179, 0.420, 0.465, 0.065, 0.199` |
| **Aerocolor 125** | `aerocolor125-v2` | Lab Scan M | 3.1 µm | 1.57 / 3.93 µm | `[0.14, 0.17, 0.17]` → `[0.64, 0.66, 0.67]` | `0.000, 0.000, 0.134, 0.717, 0.000, 0.102` |

*(All 19 Under Review color negatives carry the same stock-specific calibration under `-v2`.)*

### Stage 7 · Enlarger Print, Lab Timing, Direct Scanner & Slide Viewing

![Figure 06 · Stages 7–8 · Output Optical Paths, Three-Exposure Polarity & Non-Destructive Finish](assets/user-guide/06-outputs-and-finish.svg)

*Source:* `filmcomputer/papers.py`, `filmcomputer/balance.py`, `filmcomputer/slide_view.py`

- **Negative Optical Enlarger Printing (33³ Printer LUT + 49³–81³ Display LUT):**
  - Film Computer models a 3,200 K enlarger lamp shining through color filters and the digital negative. **Warmth** and **Tint** control the filtration. The model uses 81 wavelengths to calculate how much light passes through the dyes and mask, then applies the response curves of **Kodak Portra Endura**, **Fujifilm Crystal Archive Type II** or **Kodak 2383** print stock.
  - **Higher Print Exposure / Printer Exposure darkens the print**—just like a real darkroom enlarger timer.
- **Direct Negative Scanning (`Lab Scan M` & `4×5 Drum Scan`):**
  - **Lab Scan M** skips photographic paper entirely and digitizes the simulated negative through **ISO 5-3 Status M spectral densitometry**, exact 3×3 Jacobian dye unmixing (matched to asymmetric DIR with `scanStrength = 0`), midtone slope normalization, datasheet-solved ColorChecker matrix, and Stephen Hill's ACES RRT+ODT tone curve pinned to exact `0.18` middle gray. Higher **Scan Balance** darkens the scan.
  - **4×5 PMT Drum Scan (`drum_scan`, opt-in 5th output):** Packed into all 25 color negative `.fcp` files (`isScanner = 2`), modeling a fluid-mount photomultiplier drum scanner with a D-min-calibrated wide-latitude Hill tone curve (`10.09` stops dynamic range, exact `0.1800` gray anchor) and clean shadow-to-highlight separation for medium- and large-format negatives. Higher **PMT Gain** darkens the scan.
- **Enlarger-Space Optical Dodge & Burn (`enlarger_burn`, opt-in):**
  - Applies graduated sky/horizon (`grad_ev`, `grad_y`, `grad_feather`, `grad_angle`) and radial (`rad_ev`, `rad_x`, `rad_y`, `rad_radius`, `rad_feather`, `rad_invert`) dodging/burning directly in `log10` enlarger exposure space *before* paper H&D curves and Beer–Lambert dye formation—matching real darkroom burning with `0.0000` unburned ground drift and pixel-identical behavior across full-frame exports and 1:1 tiles. Mac and iPad provide interactive on-canvas Rebate-Gold horizon and radial drag handles (`Guides` toggle).
- **81-Band Spectral B&W Sheet Film, Wratten Filters, Multigrade & Physical Split-Grade Baryta Printing (opt-in):**
  - Six single-layer silver-halide emulsions (**Fuji Acros 100 II**, **Kodak Tri-X 400**, **Ilford Delta 100**, **Ilford HP5 Plus 400**, **Kodak Double-X 5222**, and true orthochromatic **Ilford Ortho Plus 80** with a 570–585 nm red cutoff) paired with four physical Kodak Wratten pre-emulsion absorption filters (**#8 Yellow** `W8`, **#21 Orange** `W21`, **#25 Red** `W25`, **#11 Green** `W11`), continuous **Multigrade G0–G5** paper contrast (`bw_grade`), true **Physical Split-Grade Printing** (`bw_split_soft` Soft G0 + `bw_split_hard` Hard G5 dual-exposure silver formation `D_max·(1 − (1 − f₀)(1 − f₅))` anchored to exact `0.1800` Zone V), and three 81-band D50 baryta fiber paper reflectance tones (**Neutral FB**, **Warmtone FB**, **Selenium FB**).
- **Tungsten Lab Timing (40%) vs Strict One-Light (`0%`):**
  - On **CineStill 800T** and the **6 tungsten cinema Under Review stocks** (`vision3_200t`, `vision3_500t`, `eterna500`, `eterna_vivid500`, `exr_100t`, `eastman_5247`), **Balanced** mode decodes RAWs on a fixed daylight gate (`use_camera_wb = False`) so the true scene color temperature hits the 3,200 K emulsion, then applies **40% Lab Timing** via the enlarger using the RAW's `daylight_wb / camera_wb` Rec.2020 ratio (`scene_wb`)—preserving 60% of the authentic tungsten warmth, cool daylight blue, and fluorescent crossover while keeping prints balanced (non-RAWs fall back to a `4050 K` mired-midpoint enlarger).
  - Switching **Lab balance** to **One-light** (RAW only) locks fixed daylight decode on every stock and disables Lab Timing (`0%`, strict `3200 K` enlarger on tungsten stocks—ideal for pairing with an `85B` filter outdoors).
- **Reversal Slides (`Lightbox` vs `Lab Scan`):**
  - **Lightbox** (default for new slide edits on Mac/iPad) sets the uncovered D50 lamp to white, so clear film base density and tint remain visible just like holding a slide on a light table.
  - **Lab Scan** normalizes clear film (`D_min`) to white and unlocks the digital Finish workspace. Both views share the same digital transparency and **Advanced Film Calibration**.
- **Instant and original emulsions**
  - **FP-100C** models a peel-apart positive print viewed under D50 light. **Original 01** is a positive emulsion designed in Film Computer.
- **Digital reference**
  - Choose **Natural** to compare a photograph with and without film. Older recipes that specify **Neutral** retain their original rendering.

### Stage 8 · Post-Development Finish, Geometry & Delivery

*Source:* `filmcomputer/ScanKernel.hpp`, `filmcomputer/scan.py`, `filmcomputer/framing.py`, `native/iPad/Core/Framing.hpp`

- **Non-Destructive Digital Finish (`filmcomputer.photo.2`):** Operates on the developed, pre-gamut linear RGB image (`pad_render_pregamut`) without touching film exposure or print chemistry; neutral Finish defaults automatically stay on `filmcomputer.photo.1`.
- **Linear Crop & Straighten:** Continuous straighten (`−45°..+45°` with inscribed-rectangle clamping so zero black corners appear), lossless 90° rotate/flip, and Catmull-Rom bicubic resampling run in linear RGB before display gamut compression.
- **Smooth Gamut Compression & Wide-Gamut / EDR Encoding (`output_space`):** Out-of-gamut Rec.2020 colors compress smoothly above 85% saturation edge toward luminance before encoding into default 8-bit/16-bit sRGB, or opt-in **Display P3** (`display_p3`, 16-bit Display P3 PNG/TIFF + wide-gamut preview) and **Optical EDR 2.5× / 4×** (`edr_2_5` / `edr_4_0`, Rec.2100 ST 2084 PQ 16-bit PNG/TIFF at 203-nit SDR white reference preserving exact `0.1800` middle gray; JPEG exports safely fall back to Display P3). Supports adjustable quality (`60–100%`, default `96%`), optional post-crop long-edge resize (`Original / 4096 / 3000 / 2048 / 1600 / 1080 px`, never upscaling), and source EXIF/GPS/IPTC preservation by default.

---

<a id="3-film-stock-catalog-all-45-emulsions"></a>

## 3. Film Stock Catalog

The catalog includes **44 digital emulsions**. There are 12 released stocks, 26 under review and 6 opt-in black-and-white sheet films. **Natural** is a separate digital reference in the picker and in **Compare**.

![Figure 07 · Color stocks and the Natural reference, grouped by family](assets/user-guide/07-emulsion-vault.svg)

Every color negative opens with a default output. You can switch between **Endura**, **Crystal Archive**, **Kodak 2383**, **Lab Scan M** and **4×5 Drum Scan** without changing the digital negative.

<a id="released-stocks-13"></a>

### Released Stocks (12)

| Family | Stock | CLI ID | Current Revision | Native Output / View | Key Characteristics |
|---|---|---|---|---|---|
| **Negative** | Kodak Portra 400 | `portra400` (`negative`) | `portra400-endura-v3` | Endura | Versatile daylight portrait C-41; smooth highlights, neutral skin, full fidelity upgrades. |
| **Negative** | CineStill 800T | `cinestill800t` | `cinestill800t-v7` | Endura | 3,200 K tungsten Cs41; 81-band remjet-free red-orange halation; 40% Lab Timing / One-light. |
| **Negative** | Fujifilm Pro 400H | `pro400h` | `pro400h-v2` | Crystal Archive | Cool pastel greens & airy highlights; paired with Fuji Crystal Archive Type II paper. |
| **Negative** | Kodak Ektar 100 | `ektar100` | `ektar100-v2` | Endura | Ultra-fine grain (`2.6 µm`), punchy micro-contrast, saturated reds & blues. |
| **Negative** | Kodak Vision3 250D | `vision3_250d` | `vision3-250d-v2` | Kodak 2383 | Daylight ECN-2 motion picture negative paired with theatrical Kodak 2383 print stock. |
| **Negative** | Kodak Aerocolor IV 125 | `aerocolor125` | `aerocolor125-v2` | Lab Scan M | Maskless clear-base aerial C-41 negative; defaults to direct Status M scanning. |
| **Reversal** | Kodak Ektachrome 100 | `ektachrome100` | `ektachrome100-v3-lightbox` / `v2` | Lightbox / Lab Scan | Clean modern E-6 daylight transparency; supports opt-in R10A–R17 experiments. |
| **Reversal** | Fujifilm Provia 100F | `provia100f` | `provia100f-v3-lightbox` / `v2` | Lightbox / Lab Scan | Neutral-cool balanced E-6 daylight slide with fine grain. |
| **Reversal** | Fujifilm Velvia 100 | `velvia100` | `velvia100-v3-lightbox` / `v2` | Lightbox / Lab Scan | High-saturation landscape E-6 transparency. |
| **Reversal** | Kodak Kodachrome 64 | `kodachrome64` | `kodachrome64-v3-lightbox` / `v2` | Lightbox / Lab Scan | K-14 archival slide palette with crisp contrast and warm highlights. |
| **Instant** | Fujifilm FP-100C | `fp100c` | `fp100c-v1` | Direct D50 print | Classic peel-apart instant positive print. |
| **Original** | Original 01 | `original` | `original01-v2` | Direct positive | Authored Film Computer positive with cool shadows, warm highlights, broad shoulder. |

<a id="under-review-stocks-26--datasheet-proven-emulsions"></a>

### Stocks Under Review (26)

Categorized into three sub-groups in the Emulsion Vault picker across all platforms:

- **Color Negative (12, all `-v2` with full fidelity upgrades):**
  - *Kodak / Agfa (default `Endura`):* **Gold 200** (`gold200`), **Portra 160** (`portra160`), **Portra 800** (`portra800`), **Ultramax 400** (`ultramax400`), **Agfa Vista 100** (`agfa_vista100`), **Vericolor III** (`vericolor3`).
  - *Fujifilm (default `Crystal Archive`):* **Superia X-Tra 400** (`superia400`), **Fujifilm C200** (`fujic200`), **Natura 1600** (`natura1600`), **Superia Reala** (`reala100`), **Pro 160S** (`pro160s`), **Pro 160C** (`pro160c`).
- **Cinema (7, all `-v2` with full fidelity upgrades, default `Kodak 2383`):**
  - *Daylight:* **Vision3 50D** (`vision3_50d`).
  - *3,200 K Tungsten (with 40% Lab Timing & RAW One-light):* **Vision3 200T** (`vision3_200t`), **Vision3 500T** (`vision3_500t`), **Eterna 500T** (`eterna500`), **Eterna Vivid 500** (`eterna_vivid500`), **EXR 100T 5248** (`exr_100t`), **Eastman 5247 II** (`eastman_5247`).
- **Reversal (7, all `v2-lightbox` / `v1`, Lightbox + Lab Scan):**
  - **Velvia 50** (`velvia50`), plus 6 archival vector-PDF emulsions cross-validated against fresh Wolf Faust IT8.7/1 spectral archives: **Fujichrome Astia 100F** (`astia100f`, gentle portrait highlights), **Fujichrome Provia 400X** (`provia400x`), **Fujichrome T64** (`t64`, 3,200 K tungsten slide—no enlarger; warms with `85B`), **Ektachrome E100VS** (`e100vs`, 3-channel RGB MTF), **Kodachrome 25** (`kodachrome25`, 122% MTF adjacency peak), and **Kodachrome 200** (`kodachrome200`, RMS 16).

### B&W Sheet · Lab Emulsions (6 — 81-Band Silver-Halide Darkroom)

| Stock | CLI ID | Spectral Response | Grain / Halation | Character |
|---|---|---|---|---|
| **Fujifilm Neopan Acros 100 II** | `acros100` | Orthopanchromatic (635 nm red roll-off) | Ultra-fine `2.2 µm` | Deep skies, smooth tonal transitions, crisp architectural micro-contrast. |
| **Kodak Tri-X 400** | `trix400` | Classic panchromatic (`660 nm`) | Classic cubic `4.2 µm` | Iconic punchy midtones, organic shoulder, gritty high-speed character. |
| **Ilford Delta 100** | `delta100` | Core-shell panchromatic (`655 nm`) | Fine `2.4 µm` | Linear tonal separation, high resolution for medium/large format. |
| **Ilford HP5 Plus 400** | `hp5plus` | Wide-latitude panchromatic (`665 nm`) | Organic `4.4 µm` | Open shadows, generous highlight latitude, classic documentary look. |
| **Kodak Double-X 5222** | `doublex5222` | Motion-picture panchromatic (`665 nm`) | Cinema `4.1 µm` + elevated halation (`6.8%`) | S-curve noir contrast and luminous silver-halide highlight bloom. |
| **Ilford Ortho Plus 80** | `ortho80` | **True Orthochromatic** (`570–585 nm` red cutoff) | Ultra-fine `2.1 µm` | Red-blind response: darkens reds/skin blemishes, brightens blues/foliage. |

All 6 B&W emulsions mount directly on the primary rail with the 5-slot **Wratten B&W Contrast Bay** (`Bare`, `#8 Y`, `#21 O`, `#25 R`, `#11 G`), **Multigrade G0–G5** or **Physical Split-Grade (`Soft G0` + `Hard G5`)**, **Baryta Fiber Paper Tone** (`Neutral FB`, `Warmtone FB`, `Selenium FB`), **Enlarger Dodge & Burn**, and **Optical Lab** controls.

---

## 4. Darkroom Workflow & Feature Set

![Figure 08 · Optical Instrument v3 Controls, Lab Tech & Stock Lab Architecture](assets/user-guide/08-darkroom-workflow.svg)

| Real App Examples (`ScanGuide`) | | |
|---|---|---|
| ![Develop Stage](ScanGuide/develop.jpg)<br>**Develop:** Portra 400 Film Exposure & 5-crop strip | ![Output Stage](ScanGuide/output.jpg)<br>**Output:** Endura Print Exposure, Warmth & Tint | ![Compare 4 Outputs](ScanGuide/outputs.jpg)<br>**Compare 4:** Endura · CA II · 2383 · Lab Scan M |
| ![Finish Tone](ScanGuide/tone.jpg)<br>**Finish Tone:** Digital Exposure & detail marker | ![Inspect Scopes](ScanGuide/inspect.jpg)<br>**Inspect:** Native 1:1 loupe, clipping & histogram | ![Wipe & Proofs](ScanGuide/wipe.jpg)<br>**Compare & Apply:** Interactive wipe & named proofs |

### Develop, Output & Finish Stages

| Stage | Controls | What It Changes |
|---|---|---|
| **Develop** | **Film Exposure** (`±3 EV`); **Advanced Film Calibration** (`Warmth ±0.60`, `Tint ±0.45` on slides); **Film Stock** & **Film Settings** | Light reaching the film emulsion before chemical development. For slides, Warmth & Tint shift simulated layer exposures before development and affect *both* Lightbox and Lab Scan. |
| **Output** | Negatives: **Endura / Crystal Archive / Kodak 2383 / Lab Scan M / 4×5 Drum Scan**, **Print / Printer Exposure / Scan Balance / PMT Gain** (`±2 EV`), **Warmth**, **Tint**, **Compare 5**. B&W: **Enlarger Exposure**, **Baryta Tone** (`Neutral / Warmtone / Selenium`), **Multigrade G0–G5** or **Split-Grade G0+G5**. Slides: **Lightbox / Lab Scan**. Also: **Display P3 / Optical EDR** and **Enlarger Dodge & Burn** (with draggable on-canvas guides on Mac & iPad). | Physical printing paper, motion-picture print, direct Status M or PMT drum scan, B&W multigrade/split-grade baryta fiber print, or transparency viewing mode. Opening Output never alters Film Exposure; Neutral, Original 01, and Instant skip Output and Finish. |
| **Finish** | **Tone** (`Digital Exposure ±3 EV`, Midtones, Contrast, Shadows, Highlights, Input Clip, Black/White levels, Roll-off, Fade, Glow, 6 Profiles), **Color** (Neutral Sample, Suggested Balance, Global Warmth/Tint/Saturation, 3-way Tonal Color with mask overlay, 4 treatments), **Detail** (Edge Sharpening, Grain/Chroma Smoothing, 1:1 native check), **Inspect** (Native Loupe, Clipping Overlay, 5 Scopes). | Independent, non-destructive post-development digital polish saved in `filmcomputer.photo.2`. Each negative output retains its own separate Finish draft. |

### Optical Instrument v3 Interface & Vernier Controls

- **Dual Calibrated Appearance:** **Darkroom** (neutral `#0A0A0C` surround) and **D50 Light Table** (`#F0EEE8` archival baryta paper chrome with the photograph well locked darkroom-neutral `#0B0B0D` and smoked-glass docks). **Rebate Gold** (`#E2A13B` / `#A6690B`) marks measurement fiducials, Vernier needles, reticle chevrons, seated filter alignment ticks, and active readouts; primary buttons use high-contrast monochrome inversion.
- **5-Crop Visual Scale + Continuous Vernier Tape:** Drag the movable white inspection bracket anywhere on the photo to see five live previews at fine steps (`0.50 EV` exposure/paper, `0.10` warmth, `0.05` tint). Hover (Mac) or sweep-and-lift (iPad/Android) to audition and commit. Below the five crops sits a continuous unclamped **Vernier tape** (10 subdivisions per fine step, Mac trackpad/scroll-wheel support with `Shift` 4× precision, haptic detents, direct numeric entry, and a slim read-only range bar showing your window across the full control domain).
- **Interactive Reticles:** 2D Color Head reticle for Warmth/Tint, sensitometer dial for exposure, 35 mm perforated `ArchivalRebateBadge` stock tiles, and `CalibratedScale` micrometers across Film Settings, Stock Lab, and Finish.

### Spectral Lens Filters & Lab Balance

Open the active stock name on the deck to access **Film Stock** and **Film Settings** together:
- **Bayonet Filter Mount & Filter Data Sheet:** Mount any of the 7 Wratten filters (`81A`, `81B`, `81C`, `85B`, `82A`, `82B`, `80A`) with an optical-glass reveal wipe. Tap the Data Sheet icon to inspect transmittance/density curves with wavelength scrubbing, stock sensitivity overlays, a rotatable 3D optical path with Kelvin beam preview, and 400–700 nm spectral provenance tables.
- **Film Format & Finish:** Virtual film gate (`16–120 mm`), **Grain**, **Halation**, and **Diffusion** (`0.0–2.0`, default `1.0` physical baseline).
- **Lab Balance:** Toggle **Balanced** (default: camera WB on daylight stocks; daylight-gate + 40% Lab Timing on tungsten RAWs) vs **One-light** (RAW only: fixed daylight WB decode + strict 3,200 K enlarger on tungsten stocks).

### Lab Tech (Photographic Intelligence)

*Source:* `filmcomputer/assistant.py`, `filmcomputer/scene.py`, `native/iPad/Core/Scene.hpp`, `native/iPad/Core/Lab.cpp`

- Analyzes scene exposure distribution, texture, subject regions, face evidence (Apple Vision on Mac/iPad; `android.media.FaceDetector` on Android; cascade fallback in headless tests), and regional lighting agreement once per photo.
- Evaluates candidate exposures and color shifts **through the actual forward model of the currently selected stock and output** (including asymmetric DIR on negatives), checking whether alternative spectral assumptions destabilize the recommendation before proposing an adjustment.
- **6 Intents:** `Auto`, `Preserve` (holds balance), `Portrait` (prioritizes skin/face), `Low Key`, `High Key`, and `Silhouette` (protects deliberate dark silhouettes across stock changes).
- **Explicit Controls & Safety:** Lock any axis (`Exposure`, `Paper`, `Warmth`, `Tint`) to pin its total across re-metering; unlocked manual offsets always layer cleanly on top; click **Mark subject** to weight metering on a specific ROI; backlit frames trigger optional 3-up **Test Strips** (`⅓`, `½`, or `1 EV` intervals); display-limited SDR files automatically abstain from unsafe pushes; every exported `.film.json` freezes the exact decision so replayed prints never shift.

<a id="stock-lab-virtual-emulsions"></a>

### Stock Lab and Digital Emulsions

*Source:* `filmcomputer/stock_lab.py`, `native/StockLab.swift`, `native/StockFigures.swift`, `native/iPad/Core/Draft.hpp`

Choose a film, then select **Film Stock → Open in Stock Lab…** to design your own digital emulsion. Start by moving one layer’s **Sensitivity Peak**. Compare the draft against the starting stock on the same photograph. The original stock stays intact.

- **25 Physical Axes:** Per-channel (`r`, `g`, `b`) **Sensitivity Peak** (nm), **Width**, **Curve Shift**, **Contrast**, **Maximum Density**, **Dye Peak** (nm), **Dye Spread**, **Dye Strength**, plus global **Interlayer Interaction** (which proportionally scales the asymmetric 3×3 DIR matrix `dirK` and recalculates two-population grain calibration on color negatives).
- **Interactive Diagnostics:** 3-layer emulsion schematic, 81-band wavelength scrubber (`380–780 nm`), gray exposure tester, full sensitometry/dye data sheets, 5-variation live strip, and before/after wipe comparison.
- **Save or apply** · Keep a named copy in **My Stocks** or apply the draft once. The `.film.json` recipe embeds the `virtual` parameters and SHA-256 fingerprint. Another device can replay the emulsion with the source photograph and recipe, even without your local stock library.

### Finish Workspace, Scopes, Proofs & Presets

- **Compare 5 Outputs:** Side-by-side grid of `Endura`, `Crystal Archive`, `Kodak 2383`, `Lab Scan M`, and `4×5 Drum Scan` sharing the exact same negative development, Lab Tech decision, framing, and grain seed; toggle between **Saved finishes** (each output's own draft) and **Same settings** (audition one Finish across all five outputs) with linked detail crops.
- **1:1 Native Detail & Scopes:** Inspect sharpening and grain smoothing at exact 1:1 native pixels (with full optical + detail tile margin padding so edges match full export), drag a live native **Loupe**, hold **Clipping** or **Bypass**, and read real-time **Histogram**, **Tone Curve**, **Waveform**, **RGB Parade**, **Vectorscope**, and **Color-by-Brightness** zone casts.
- **Drag-Coalesced History, Named Proofs & Presets:** Save multiple named Proofs per photograph and **Pin & Compare** (`Side by side`, `Stacked`, or `Wipe`). Export/import portable `filmcomputer.preset.1` (`.fcpreset.json`) Finish presets to reuse tone/color/detail curves across photographs.

### Library, Rolls, Batch Editing, Lighting Groups & Export

- **Singles & Rolls:** Import one photo directly into Develop or multiple photos into a **Roll** sharing a default roll stock. Individual frames can diverge onto their own stock, relink (**Use roll stock**), or promote (**Make \<stock\> roll default**). Filter by **Picks** across rolls.
- **Contact-Sheet Batch Operations (Mac & iPad):** Copy/Paste edits, Sync across selected frames with selective protection masks, Relative Adjust (nudge exposure/color across a roll while preserving per-frame differences), Match Reference Finish, and single-step group Undo/Redo.
- **Lighting Groups (Mac & iPad):** Opt-in roll analysis clusters frames by scene lighting consistency (`pad_measure_scene_evidence`) so mixed-lighting shoots can be reviewed and balanced by lighting setup without cross-contaminating daylight and tungsten shots.
- **Atomic Batch Export (Mac & iPad):** Multi-frame export with collision-safe naming, optional paired unadjusted/finished proofs, clean cancellation rollback, and per-frame relink/retry recovery.

### Crop, Straighten & Metadata Preservation

- **Crop Easel:** Freeform, original ratio, or standard presets (`1:1`, `5:4`, `4:3`, `3:2`, `16:9`, `2:1`, `65:24` XPan) with aspect swap and **As shot · RAW** (reading embedded camera framing from LibRaw).
- **Straighten, Rotate & Flip:** Continuous `−45°..+45°` straighten with 9×9 grid and automatic inscribed-rectangle clamping (no black corners), plus 90° CW/CCW rotation and H/V flip (full interactive UI on Mac/iPad; recipe & library round-trip on Android).
- **Export Sizing, Quality & EXIF:** Export 8-bit JPEG / HEIC (`60–100%`, default `96%`) or 16-bit lossless PNG / uncompressed TIFF at `Original` or bounded long edge (`4096 / 3000 / 2048 / 1600 / 1080 px`). Preserves capture date, camera, lens, exposure, and GPS EXIF/TIFF/IPTC metadata by default (`Orientation = 1`, `Software = "Film Computer"`), with an explicit privacy toggle to strip metadata.

---

## 5. Android Live Spectral Camera

![Figure 09 · Android Live Spectral Camera2 Calibration & Stock Revision Lineage](assets/user-guide/09-android-camera-and-versioning.svg)

*Source:* `android/app/src/main/java/studio/filmcomputer/android/camera/`, `android/README.md`

Android includes a full **Spectral Camera2 mode** built for Galaxy S24 Ultra and modern Camera2 RAW phones:
- **Live OpenGL ES 3.0 Spectral Viewfinder (`SpectralGlRenderer.kt`):** Runs the exact Film Computer LUT pipeline directly on the live Camera2 `SurfaceTexture`—per-frame Camera2-to-LibRaw color calibration, linear-space optical halation, 38×38 barycentric `exposeFilm`, `developFilm` (now including **3×3 asymmetric interlayer DIR** matching developed RAW prints), density-space grain, and 33³ printer / 49³–81³ view LUTs.
- **Deterministic sRGB Viewfinder Calibration (`ViewfinderCalibration.kt`):** Cancels ISP AWB/CCM drift per frame and locks `TONEMAP_MODE_PRESET_CURVE` (`SRGB`) or a 64-point quadratically spaced IEC sRGB `TONEMAP_MODE_CONTRAST_CURVE` (preventing Samsung's `TONEMAP_MODE_HIGH_QUALITY` adaptive HDR from overexposing the live preview relative to the saved DNG). Switches automatically between camera-WB and daylight-gate preview for tungsten stocks and One-light mode.
- **Capture Modes & Lenses:** Enumerates all physical back lenses (`0.6×`, `1×`, `3×`, `5×`) and maximum-resolution `RAW_SENSOR` tiers; supports `RAW + HEIC`, `HEIC only` (develops from temporary RAW and discards DNG), `RAW + JPEG`, and `RAW (DNG)`; direct `65:24` XPan and `4:3 / 3:2 / 1:1 / 16:9` framing guides (always saving uncropped `.dng` + exact crop in the edit); one-tap live spectral lens filter mount (`FILTER`) and grain/halation toggle (`G+H`).
- **Uninstall-Safe Storage & 3-Layer Backup:** Writes originals and prints under `Pictures/Film Computer/` (`Roll/`, `Camera/RAW/`, `Camera/Developed/`, `Exports/`) with side-by-side `.film.json` SAF sync, automatic `Documents/Film Computer/` mirror fallback, and Android Cloud Backup of lightweight edits/rolls/virtual stocks.

---

## 6. Versioning, Rollback, Opt-In Experiments & Reproducible Recipes

*Source:* `filmcomputer/stock_versions.json`, `filmcomputer/versions.py`, `research/stock_versions.py`, `research/visual_log.py`

### Non-Breaking Upgrade Guarantee

Film Computer **never silently alters an existing saved edit or exported recipe**:
- Every stock revision in `filmcomputer/stock_versions.json` records its date, change summary, evidence and uncertainty, external profile SHA-256s, reference renderer SHA-256, and accelerated renderer SHA-256 (`75` active/installed revisions verified by `research.stock_versions check`, with all earlier revisions preserved permanently).
- Legacy saved library edits on Mac, iPad, and Android decode omitted fidelity fields as `false` (including a specific guard on iPad so pre-fidelity saved Portra 400 edits remain bit-identical to `portra400-endura-v2`).
- Replaying any historical `.film.json` recipe verifies `source_sha256`, `input_version`, `anchor_ev`, `renderer_sha256`, and `stock_revision`, reproducing the exact original rendering—including `portra400-endura-v2`/`v1`, `cinestill800t-v5`, and `-v1` on all 23 other negatives.

### Switching Stock Versions & Opt-In Experiments

- **Mac & iPad (`Film stock → Version`):**
  - **Portra 400:** `v3 · Fidelity (default)`, `v2 · Area grain`, `v1 · Point grain`.
  - **CineStill 800T:** `v7 · Fidelity (default)`, `v5 · Standard`, plus optional `Experiments → 15D · Highlight recovery` (`cinestill800t-15d-v1`, RAW-only, when local `.fcv` pack is built).
  - **All 23 other color negatives:** `v2 · Fidelity (default)`, `v1 · Standard`.
  - **Ektachrome 100:** `v3 · Lightbox (default)`, `v2 · Area grain`, `v1 · Point grain`, `Stock grain · Experimental`, plus optional `Experiments → R10A / R11 / R14 / R15 / R16 / R17` when local E100 packs are built.
- **CLI Opt-In Darkroom & Rollback Flags:**
  - `--material bw --bw-stock <acros100|trix400|delta100|hp5plus|doublex5222|ortho80>` with `--bw-filter <W8|W21|W25|W11>`, `--bw-grade <0..5>`, `--bw-split-soft <EV> --bw-split-hard <EV>`, and `--bw-tone <neutral_fb|warmtone_fb|selenium_fb>`.
  - `--paper drum_scan`, `--output-space <srgb|display_p3|edr_2_5|edr_4_0>`, `--chemical-acutance`, `--lens-glass <subtle|vintage>`, `--dev-process <pull_1|push_1|push_2>`, `--scene-light <tungsten|fluorescent|warm_led|sodium>`, and `--burn-grad*` / `--burn-rad*` for enlarger-space optical dodge & burn.
  - `--legacy-negative` restores the prior standard negative release (`v2` on Portra 400, `v5` on CineStill 800T, `v1` on all other negatives). Add `--no-bayer-chroma-clean` to also disable RAW color noise reduction.
  - Granular toggles `--no-highlight-recovery`, `--no-asymmetric-dir`, `--no-two-pop-grain`, and `--no-bayer-chroma-clean` allow isolating individual stages for diagnostics or A/B comparisons.
  - `--replay <print.film.json>` strictly reproduces any saved print.
- **Private Visual Log:** Every calibration change appends an immutable, checksum-verified run to the private visual log (`research.visual_log record` & `verify`, run `000075` for the 25-negative fidelity release) comparing every stock against both initial baseline and last accepted revision on a pinned RAW photograph.

---

## 7. Simulation Boundaries & Deliberate Non-Defaults

![Figure 10 · Simulation Boundaries, Safe Global Upgrades vs. Deliberate Non-Defaults](assets/user-guide/10-simulation-boundaries.svg)

A stock model can follow published measurements and still differ from a particular roll. The original spectrum cannot be uniquely recovered from RGB. The [physical validation plan](../research/Physical-validation.md) calls for independent comparisons under documented exposure, processing and viewing conditions. Those comparisons are still pending.

### Tested Research Ideas Deliberately Kept Out of Default Looks

During controlled experiments on 102 MP Hasselblad X2D `.3FR` scenes and spectral benchmarks, four additional physical mechanisms were evaluated and intentionally **excluded from default looks** because they introduce film's undesirable artifacts or fragile calibration failure modes (two of them—Illuminant Priors and Zone System Push/Pull—are now exposed strictly as **opt-in Optical Lab controls**, off by default):

| Candidate | What It Models | Default Status & Rationale |
|---|---|---|
| **Illuminant-Aware Spectral Priors (T1.1)** | Reconstructing spectra under non-daylight lamps (`tungsten`, `fluorescent` FL11, `warm_led`, `sodium` HP1) instead of D55. | **Opt-in only (Optical Lab):** Reintroduces sickly green fluorescent skin and heavy amber casts; under mixed lighting (daylight window + warm indoor lamps), a single global lamp prior twists the daylight region into unnatural hues. |
| **Real Push/Pull Chemistry (T2.2 / MF4A)** | Physical N−1 pull and +1/+2 stop push development curves with gamma/toe shifts and matched enlarger retiming. | **Opt-in only (Optical Lab):** Intentionally alters shadow density, contrast, and crossover; valuable for Zone System pull or gritty push moods, harmful as an everyday default. |
| **Direct Camera CFA → Film Mapping (T2.3)** | Bypassing RGB reconstruction by mapping raw camera spectral sensitivities straight to emulsion layers. | **Excluded:** Fragile to tiny calibration errors: a 5% channel gain drift spiked error (`0.23 → 0.38` stops, severe misses `15 → 70`), and narrowband RGB LEDs still produced severe outliers. |
| **Finite f/8 Enlarger Optics (Tier 3 / R7)** | Optical MTF blur of a physical darkroom enlarger lens projecting onto paper. | **Excluded:** Added virtually zero color improvement (`7.38` vs `7.39 ΔE₀₀`) while imposing a pure resolution tax on 102 MP micro-detail. |

### Fundamental Physical & Engineering Limits

1. **RGB-to-Spectrum Metamerism:** Reconstructing 81 wavelengths from 3 camera RGB channels cannot uniquely separate metameric light sources—particularly narrowband RGB LEDs, cheap fluorescents, or sodium vapor lamps (where synthetic 24-patch p95 error rises from `4.38 ΔE₀₀` under D55 to `16.47 ΔE₀₀` under narrowband stress light).
2. **Physical Photographic Validation Is Deferred:** Emulsion curves, dye spectra, and MTFs come from published manufacturer datasheets and pinned spectral archives, verified by numerical checks and visual review; physical validation against matched lab-developed rolls, prints, and spectrophotometric measurements remains deferred under *Nice to have* in the [Master Strategy](../Film-Computer-Strategy.md#nice-to-have).
3. **Output Color Spaces & Adaptive Detail:** Default exports target 8-bit/16-bit sRGB; opt-in **Display P3** and **Optical EDR 2.5× / 4×** (Rec.2100 ST 2084 PQ 16-bit PNG/TIFF) are available across Mac, iPad, Android, and CLI. ISO Gain Map JPEG/HEIC output and adaptive detail preservation remain outside the current build.
4. **Input-Dependent Headroom:** Pre-film Bayer chroma cleanup and partial highlight recovery require a RAW mosaic; rendered JPEG/HEIC/TIFF inputs remain display-limited and cannot recover highlights clipped before import.

---

## 8. Cross-Platform Parity Matrix

| Capability | Mac (`Film Computer.app`) | Mac Field | iPad (`FilmComputerPad`) | Android | CLI (`./film`) |
|---|---|---|---|---|---|
| **44 digital emulsions (25 negative, 11 reversal, 6 B&W, instant, Original 01) + Natural** | Yes | Yes | Yes | Yes | Yes |
| **25-Negative Fidelity (`T1.2` + `T2.1` + `T1.3`)** | Yes (default) | Yes (default) | Yes (default) | Yes (default) | Yes (default) |
| **Shared Native C++17 + LibRaw 0.22.2 Core (`.fcp` `0x4643500B` + `shared.fcp` v2)** | Yes (in-process) | Yes (in-process) | Yes (in-process) | Yes (NDK JNI) | Python ref + C++17 |
| **GPU Acceleration** | Metal GPU | Metal GPU | Metal GPU | OpenGL ES 3.0 (Live Camera) / CPU (Develop) | Metal (via worker) / CPU |
| **Camera Exposure RAW Default (X2D v2 curve, S24U `+1.75 EV`, DNG `BaselineExposure`)** | Yes | Yes | Yes | Yes | Yes |
| **5 Negative Outputs (`Endura`, `CA II`, `2383`, `Lab Scan M`, `4×5 Drum Scan`) & Compare 5** | Yes | Yes | Yes | Yes | Yes (`--paper`) |
| **Optical Lab (Chemical Acutance, MF Glass, Push/Pull N−1/+1/+2, Scene Light Priors)** | Yes (opt-in) | Yes (replay) | Yes (opt-in) | Yes (opt-in) | Yes (opt-in flags) |
| **Display P3 & Optical EDR 2.5× / 4× (Rec.2100 PQ 16-bit PNG/TIFF)** | Yes (XDR + export) | Yes (export) | Yes (XDR + export) | Yes (P3 preview + 16-bit PQ export) | Yes (`--output-space`) |
| **Enlarger-Space Optical Dodge & Burn (Graduated + Radial)** | Yes (on-canvas guides) | Yes (replay) | Yes (on-canvas guides) | Yes (sliders) | Yes (`--burn-*`) |
| **B&W Sheet Darkroom (6 Stocks, Wratten `#8/#21/#25/#11`, Multigrade & Split-Grade G0+G5, Baryta Tone)** | Yes (primary rail) | Yes | Yes (primary rail) | Yes (primary rail) | Yes (`--material bw`) |
| **Slide `Lightbox` / `Lab Scan` & Advanced Film Calibration** | Yes (`Lightbox` default) | Yes | Yes (`Lightbox` default) | Yes (`Lab Scan` default) | Yes (`--slide-view`) |
| **7 Color Spectral Wratten Filters & Interactive Filter Data Sheet** | Yes | Yes | Yes | Yes | Yes (`--filter`) |
| **Tungsten 40% Lab Timing & RAW One-Light** | Yes | Yes | Yes | Yes | Yes (`--one-light`) |
| **Lab Tech Metering & Intents** | Yes (Apple Vision) | Yes (Apple Vision) | Yes (Apple Vision) | Yes (`FaceDetector`) | Yes (Vision / cascade) |
| **Stock Lab (25-Axis Digital Emulsions)** | Yes | — | Yes | Yes | Via recipe replay |
| **Finish Workspace (`filmcomputer.photo.2`), Scopes, Loupe, Proofs & Presets** | Yes | — | Yes | Yes (local proofs/presets) | Yes (`--scan-*` flags) |
| **Film Stock → Version Rollback Picker & Opt-In Experiments (E100 / 15D)** | Yes | — | Yes | Legacy replay & saved-edit preservation (no UI picker) | Yes (`--legacy-negative`, `--stock-variant`) |
| **Crop, Straighten (`±45°`), Rotate & Flip** | Yes | Crop | Yes | Crop UI; geometry recipe/store round-trip | Via recipe replay |
| **Contact-Sheet Batch Sync, Lighting Groups & Batch Export** | Yes | — | Yes | — | Single + `--compare` |
| **Live Spectral Camera2 Viewfinder & High-MP RAW Capture** | — | — | — | Yes | — |
| **16-bit PNG/TIFF, 8-bit JPEG/HEIC, Resize, Quality & EXIF Preservation** | PNG/TIFF/JPEG | PNG/TIFF/JPEG | PNG/TIFF/JPEG | PNG/TIFF/JPEG/HEIC | PNG/TIFF/JPEG |
| **Bit-Exact `.film.json` v1/v2 Cross-Platform Replay** | Yes | Yes | Yes | Yes | Yes |
