# Independent E100 transparency

**Research only · 25 December 2026 · ektachrome100-independent-r1**

For the newer camera model, Ektachrome transmission measurements and relightable slides, see [independent E100 R2–R4](Independent-E100-R2.md). This page preserves the R1 comparison.

A camera and a slide respond differently to the same light. We estimate what E100's three sensitive layers would record, predict how much cyan, magenta and yellow dye would remain after development, then shine a daylight lamp through the result. The model uses published film curves. It does not reconstruct the exact light in the original scene or simulate every chemical reaction.

## Reading a comparison

The viewer always shows the released Lightbox E100 on the left. Choose which input goes into the independent film model on the right.

| Input | What it tests |
| --- | --- |
| Same input | Reuse the released linear Rec.2020 decode and spectral reconstruction. Change the film response, texture and transmission. |
| Camera-specific | Start from the demosaiced, white-balanced sensor channels instead. Use the [X2D or Q1 fit](Camera-fidelity.md) to estimate E100 exposures directly. |

Each comparison uses the same RAW, camera white balance, metering decision, framing, 0 EV manual adjustment, 36 mm long edge, D50 lamp and grain seed 137. Lab Tech is off. Both renderers use their own default texture. The released stock includes halation. The experiment uses Kodak's detail response once with no added halo. The same seed does not imply identical grain. The viewer's 1:1 detail samples a 1200 × 900 native crop rounded to 8-bit sRGB. Follow the TIFF links for full-resolution 16-bit sRGB.

## What determines the look

- **Light.** The direct path assumes the file's white balance maps a neutral subject to the model's D55 gray. The camera sensitivities are published predictions. Bound extreme color ratios to the range of the training swatches and lamps. The same-input control uses the existing reconstruction with the new film sensitivity.
- **Film.** Read the vector paths in [Kodak E-4000, August 2018, pages 3–4](https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3). Align the dye spectra to the plotted sum. Fit dye amounts at each neutral exposure so that measuring the transmitted light through the three Status A filters reproduces Kodak's density curves. Hold the dye spectra at the plotted endpoints beyond 400–700 nm. A small reversal in the inferred magenta amount near black is flattened. The interpolated amounts assume separable color records. The neutral chart cannot establish how the layers interact on saturated colors.
- **Texture.** Fit one nonnegative spread kernel per layer to the chart of fine-detail contrast (MTF). Apply it to layer exposure before development. Assume separable spread, a 1.5 µm grain cloud and neutral density noise. Match Kodak's single RMS granularity point at density 1 with a 48 µm aperture. The color, size distribution and density dependence of real grain remain uncertain.
- **Viewing.** Calculate transmission through the dyes at 81 wavelengths from 380 to 780 nm. The brightest chart endpoint estimates clear film. Lab Scan treats clear film as white and sets 18% gray once for all photographs. Lightbox uses the bare lamp as white and retains the film's absorption and tint. The same output gamut mapping and sRGB encoding serve both renderers.

| Model check | Result |
| --- | --- |
| Largest Status A residual after monotonic adjustment, 72 steps | under 0.002 density |
| Largest axial MTF RMSE across three layers and two native pitches | under 0.016 |
| Simulated granularity at 36 mm, target 8 | 8.06 at 11664 px, 8.05 at 6016 px |
| Modeled clear-film luminance, Lightbox | 69.92% independent, 78.89% released |
| Modeled 18% gray luminance, Lightbox | 12.59% independent, 14.20% released |

The lower transmission explains part of the darker image at matched exposure. These checks establish internal consistency. A difference from a released render gives no accuracy ranking. Keep the released stock, recipes and rollback history intact. [Physical photographic validation](Physical-validation.md) remains deferred.

## Reproduce privately

Use Bash at the worktree root. Prepare the two camera CSVs, Kodak PDF and sensitivity extraction in [Camera fidelity](Camera-fidelity.md#reproduce). Use pdfplumber 0.11.9 for the graph readers. The instrument table comes from [Jan Lohse's spectral_film_lut](https://github.com/JanLohse/spectral_film_lut/blob/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut/core/densiometry.py) under MIT. The extractor reads only the numeric STATUS_A constant from the pinned source in the lab. No renderer from that project is imported.

```bash
source env.sh
umask 077
python3 -m research.e100_density_chart
python3 -m research.e100_mtf_chart
"$PY" -m research.e100_status
"$PY" -m unittest discover -s tests -p 'test_e100*.py'
```

Set `X` and `Q` to local X2D 100C and Leica Q (Typ 116) RAW paths. Use a new folder per pair. The renderer refuses to replace existing proofs. Only the current control requires the released stock data.

```bash
out=output/E100-comparison
for raw in "$X" "$Q"; do
    "$PY" -m research.e100_proof current "$raw" --folder "$out"
    for method in shared camera; do
        env -u FC_DATA -u FC_LAB "$PY" -m research.e100_proof "$method" "$raw" --folder "$out"
    done
done
"$PY" -m research.e100_compare --folder "$out"
```

Open `index.html` in the output directory. Use `--x2d X Y` and `--q1 X Y` with normalized crop centers to choose inspection areas. The TIFFs, JPEGs, crop PNGs, JSON and assembled viewer stay in ignored local storage. The [register](../filmcomputer/stock_versions.json) identifies the research code and calibration hashes. The experiment has no accelerated path, app recipe or stock selector.

For **each calibration change** set `FC_VISUAL_LOG` to the existing private log in a linked worktree. Record the new revision against the pinned input and verify it. Do not reinitialize the log. The adapter compares each viewing mode with its first and last non-experimental runs and preserves the earlier proofs.

```bash
"$PY" -m research.e100_log --note "Describe this calibration, its uncertainties and what to examine."
"$PY" -m research.visual_log verify
```
