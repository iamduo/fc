# Experimental Dye Controls Study (`Dye saturation`, `Purity`, `Overlap`)

27 December 2026 · Stock Lab study on branch `codex/negative-lab-pro-study`

**Summary decision.** Keep **Dye saturation**, **Purity**, and **Overlap** strictly labeled **Experimental** inside Stock Lab's collapsible **Dye study** disclosure on virtual copies. Do **not** promote uncompensated linked dye-band edits to a released default or alter any released stock revision in `filmcomputer/stock_versions.json`.

## Method

Following [Film-Computer-Scan-Plan.md](../Film-Computer-Scan-Plan.md#dye-controls-in-stock-lab), we first tested linked adjustments mapped strictly onto existing valid Stock Lab controls (`interaction`, `r/g/b.strength`, `r/g/b.spread`, `r/g/b.width`, `r/b.peak`, `g/b.dye`) so all resolved layer deltas stay within existing bounds, zero restores the parent identically, and existing `VirtualStock` / iPad bridge schemas remain intact.

We evaluated Portra 400 (`PLAIN` optics/grain) across all four negative outputs (**Endura**, **Crystal Archive**, **Kodak 2383**, **Lab Scan M**) on a 14-patch synthetic target (9-step neutral gray wedge from `0.018` to `0.82` linear Rec.2020, skin, red, yellow, green, blue) using the float64 reference renderer, comparing:
- Ordinary **Scan saturation** (`+25%` post-development)
- Experimental **Dye saturation** (`+60`: DIR `interaction +0.13`, `r/g/b.strength +4`, `r/g/b.spread -11`)
- Experimental **Purity** (`+60`: `r/g/b.spread -17`, `r/g/b.width -11`, `r.peak +5`, `b.peak -5`)
- Experimental **Overlap** (`+60`: `g.dye +7`, `b.dye +8`, `g/b.spread +11`)

## Quantitative Results (Portra 400 · Reference Renderer)

| Output | Treatment | Max Gray ΔE₀₀ | Max Gray ΔC* | Skin ΔE₀₀ | Y–G Sep Δ (deg) | Patch Chroma Ratio | Clip % |
|---|---|---:|---:|---:|---:|---:|---:|
| **Endura** | Scan saturation +25% | **0.75** | 0.61 | 3.32 | −1.26° | 1.086× | 0.0% |
| | Dye saturation +60 | 7.56 | 7.16 | 5.38 | −2.73° | 1.001× | 0.0% |
| | Purity +60 | 10.53 | 4.41 | 8.23 | +1.01° | 0.875× | 0.0% |
| | Overlap +60 | 7.63 | 5.52 | 5.28 | +0.06° | 1.011× | 0.0% |
| **Crystal Archive** | Scan saturation +25% | **1.76** | 1.79 | 3.29 | −0.44° | 1.047× | 0.0% |
| | Dye saturation +60 | 14.64 | 20.89 | 13.24 | −6.60° | 1.033× | 0.0% |
| | Purity +60 | 19.92 | 29.31 | 16.61 | −4.86° | 0.947× | 0.0% |
| | Overlap +60 | 11.30 | 11.10 | 8.83 | +2.81° | 0.995× | 0.0% |
| **Kodak 2383** | Scan saturation +25% | **2.12** | 2.36 | 3.17 | −0.68° | 1.051× | 4.8% |
| | Dye saturation +60 | 3.83 | 2.74 | 3.51 | +2.71° | 0.981× | 4.8% |
| | Purity +60 | 11.52 | 9.18 | 12.44 | +11.82° | 0.858× | 4.8% |
| | Overlap +60 | 8.75 | 4.98 | 5.60 | −4.37° | 1.035× | 4.8% |
| **Lab Scan M** | Scan saturation +25% | **0.40** | 0.37 | 3.02 | −1.88° | 1.125× | 0.0% |
| | Dye saturation +60 | 9.58 | 11.96 | 10.27 | +0.73° | 0.964× | 0.0% |
| | Purity +60 | 17.83 | 23.90 | 22.87 | +2.28° | 0.823× | 0.0% |
| | Overlap +60 | 9.93 | 9.06 | 8.04 | −5.18° | 0.990× | 0.0% |

## Findings & Recommendation

1. **Uncompensated dye-band edits shift the gray axis substantially.** Because `stock_lab.process` intentionally preserves `p.offsets`, `p.lamp`, and `p.view` without re-solving enlarger or Status M white balance, narrowing dye bandwidth (`spread`) or shifting dye peaks (`dye`) alters integrated gray transmission, producing **3.8–19.9 ΔE₀₀** gray drift and noticeable skin shifts (3.5–22.9 ΔE₀₀) across outputs — largest on Crystal Archive and Lab Scan M.
2. **Neutral preservation favors post-development Scan controls and DIR interaction.** Post-development Scan Saturation maintains gray drift at **0.40–2.12 ΔE₀₀** while cleanly raising color chroma (`1.05×–1.13×`), and Stock Lab's existing DIR interlayer `interaction` control alone produces **0.00 ΔE₀₀** gray-axis drift because `tanh(h - mean(h)) = 0` on neutral grays.
3. **Zero restoration & stock safeguards verified.** Returning all three experimental controls to `0` (or clicking Cancel / Reset dye study) restores the untouched parent stock (`<= 1e-6` float32 tolerance; bit-exact when returning to `virtual=None`). All 38 entries in `filmcomputer/stock_versions.json` remain untouched.
4. **Private visual log note.** The private visual log (`calibration-private/`) lives outside this isolated worktree and remains preserved intact in the main checkout. Because no released stock calibration or renderer default was modified, no baseline stock revision changed; before promoting any future gray-balanced dye transform to release, append a pinned private visual log run and version the transform and iPad bridge together.
