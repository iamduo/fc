# Ektachrome E100 and Provia 100F at equal exposure

**Priority 1 · Revision 1 · 16 December 2026**

**Decision.** Keep the shared 18% gray reference and the two released profiles. Both slides reproduce that gray exactly at the meter reading. The match leaves clear differences in red, skin and highlights. Neither a global warming correction nor a change in film speed is supported by this comparison.

The question was whether matching gray hides the entire difference between the stocks. It does remove any offset at that one patch. It leaves the slopes of the curves and the response to other colors free to differ. The test measures that remaining character. It cannot tell us what absolute color or speed the gray match may have removed from either real film.

## Where to look

On the rendered patches, a positive lightness difference means Provia looks lighter. Positive b* means more yellow relative to blue. ΔE00 includes differences in lightness, chroma and hue. It measures the distance between two simulations. Neither is the physical reference.

| D55 input at 0 EV | E100 L* | Provia L* | Difference in b*, Provia minus E100 | ΔE00 |
|---|---:|---:|---:|---:|
| 18% neutral | 49.50 | 49.50 | 0.00 | 0.00 |
| Dark skin patch | 34.20 | 36.37 | −3.29 | 3.28 |
| Light skin patch | 69.83 | 73.49 | +0.47 | 2.79 |
| Red | 35.02 | 42.70 | +3.86 | 7.71 |
| Green | 52.12 | 50.67 | −9.81 | 4.49 |
| Blue | 19.58 | 18.66 | +4.09 | 1.46 |

**Color depends on the subject and the light.** At 0 EV, red separates by 7.71 ΔE00 in D55 daylight, 7.37 in cool D75 and 8.52 under simulated 3200 K studio tungsten. For the light skin patch in D55, the Provia minus E100 shift in b* changes from +0.47 at 0 EV to −1.69 at +1 EV. A uniform warmth adjustment would move both exposures the same way. This helps explain why the [published comparisons](Materials.md#using-film-archives) are useful leads even where their impressions disagree.

**Brightness and texture can move in opposite directions.** The table measures how far apart two dark and two light patches remain after rendering. A larger gap preserves more tonal contrast between those inputs. It measures tone separation only. Optical sharpness, grain and lens detail are outside this test.

| Exposure | Shadows E100 | Shadows Provia | Whites E100 | Whites Provia |
|---|---:|---:|---:|---:|
| −2 EV | 0.45 | 0.60 | 6.25 | 6.71 |
| −1 EV | 2.25 | 2.78 | 6.15 | 6.91 |
| 0 EV | 10.19 | 10.49 | 3.83 | 3.52 |
| +1 EV | 17.01 | 15.85 | 1.63 | 1.07 |
| +2 EV | 19.07 | 18.92 | 0.35 | 0.12 |

Values are ΔL* between 2.25% and 4.5% neutral inputs for shadows, and 72% and 90% for whites. At +1 EV the white pair is brighter on Provia, while E100 retains a wider gap. At +2 EV both pairs approach display white. Inspect texture before judging a brighter reproduction preferable.

## Method

1. Verify all seven registered renderers, accelerated implementations and profiles. Require `ektachrome100-v1` and `provia100f-v1`. Use the reference path, D50 slide viewing and linear sRGB output. Leave the lens filter, grain, diffusion and halation off. Preserve the original meter reading throughout each sweep.
2. Combine 24 ColorChecker N Ohta reflectances from Colour 0.4.7 with each illuminant and add five ideal neutral steps. Adapt each light's white to Rec.2020 with [the existing observer](../filmcomputer/spectra.py). D75 approximates blue shade and a 3200 K blackbody approximates tungsten. The renderer receives these white-balanced RGB values. This tests the existing RGB reconstruction path, including its limitations. There are 435 paired patch comparisons across three lights and five exposures.
3. Reuse the 60 development RAWs, with the pinned photograph separate. Resolve recipes on the cached 960-pixel inputs and the pinned overview at its recorded size. Resize each linear input once to a 640-pixel long edge for the paired proofs. Compare −2 through +2 EV manually, then repeat with the same manual offsets added to each stock's own Lab Tech decision. Fix the face detector to the cascade fallback. Leave independent assessment and preference labels sealed.
4. Measure before PNG quantization. Sample every eighth row and column starting at pixel (3, 3), convert linear sRGB to CIELAB relative to display D65, and measure matched pixels. Compute the median and 95th percentile of ΔE00 for each scene. Give every development scene equal weight by taking the median of the scene statistics. Inspect individual regions when scene medians hide a strong local difference.

## Regression checks

The archived renderer and the working checkout produced identical input hashes, recommended controls, patch results, scene measurements and 1,220 PNG checksums. Separately the pinned replay matched all 83 original proofs across seven materials, including the native crops and both film gates. This establishes repeatability for the tested paths. It says nothing about agreement with a physical transparency or independent photographer preference.

The [regression tests](../tests/test_slide_character.py) retain numerical checks on both sides of gray, saturated colors under three lights and both skin patches. An intentional future revision should retain the revision 1 evidence and receive a separate comparison. Follow the [rollback and private log procedure](../README.md#stock-history-and-rollback) before promoting any calibration change.

## Reproduce privately

Run in Bash from the project root with the local profiles, development roll, cache and pinned photograph available. The tool creates a new timestamped directory under ignored `results/slide-character/`. Open its `index.html` beside the PNGs. The offline viewer switches scenes, exposure, Lab Tech and the input light for the patch table. Each proof links to its 16-bit sRGB PNG. Keep the directory private.

```bash
source env.sh
"$PY" -m research.stock_versions check
"$PY" -m research.visual_log verify
"$PY" -m unittest discover -s tests -p test_slide_character.py -v
set -o pipefail
viewer=$("$PY" -m research.slide_character | tail -n 1) &&
    printf '%s\n' "$viewer" &&
    "$PY" -m research.slide_character --verify "$(dirname "$viewer")"
```

For a second pass with the archived renderer, source the same environment, change into the private snapshot in a subshell and set `FC_DATA="$PWD/stock-data"`. Keep the project on `PYTHONPATH` so the current study reads the same inputs. Confirm that `filmcomputer.material.__file__` points into the snapshot, run the study again and compare the two private `measurements.json` files. The records include the PNG hashes. Keep both runs separate from the [physical pilot](Physical-validation.md).
