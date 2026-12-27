# Roll Analysis by Lighting Group — Empirical Study

This study evaluates conservative lighting-group color balance against independent single-frame edits and manual roll-wide sync, using Film Computer's existing reusable scene evidence (`filmcomputer/scene.py`) and pre-scan cast analysis (`filmcomputer/scan_tools.py::suggest_balance`).

No stock calibration, Lab Tech metering rule, or released renderer was modified. All measurements below use public CC-licensed RAWs from `FilmComputerPublicRAWs` and controlled synthetic mixed-light shoot sequences.

## Methodology

Three approaches were compared on both a heterogeneous 12-RAW public benchmark (`p01.arw` through `p22.nef`, Portra 400 / Endura, base-metered) and a controlled 12-frame mixed-light shoot (5 repeated daylight portraits, 5 repeated tungsten interiors, 1 intentional sunset, 1 mixed window+lamp scene):

1. **Single-frame independent (`This frame`)** — each frame balanced from its own scene/pre-scan evidence only.
2. **Manual roll-wide reference (`Reference frame`)** — one frame's balance applied uniformly across the roll.
3. **Conservative lighting groups (`Lighting group`, opt-in)** — frames clustered by scene-linear Rec.2020 illuminant proximity (`CHROMA_CLUSTER_DIST = 0.16`) and compatible output (`material`, `output_id`), never using roll stock choice as proof of shared light. Within each group, only agreeing non-mixed, non-clipped, non-protected frames with sufficient neutral support (`support >= 0.04`, `confidence >= 0.20`, `suggest_reliable == True`) vote in a confidence-weighted median scaled by conservative damping (`0.80`). Every frame receives an explicit `Apply`, `Hold`, or `Abstain` classification.

## Experiment 1: 12 Heterogeneous Public RAWs (Safety & Abstention Check)

When 12 unrelated scenes from different shoots and lighting environments are placed in one selection (`p01.arw`–`p22.nef`, measured in `18.99 s` total / `1.58 s` per RAW at `240 px` proxy):

| Frame | Scene `(W, T)` | Conf | Support | Mixed | Dark / High | Suggested `(W, T)` | Assigned Group | Decision | Flags |
|---|---|---:|---:|---|---:|---|---|---|---|
| `p01.arw` | `+0.367, -0.039` | `0.00` | `0.55` | No | `0.18 / 0.00` | `-0.28, -0.06` | Group 1 · Warm / Tungsten | **Abstain** | `insufficient_neutrals` (<2 contributors) |
| `p02.raf` | `+0.298, +0.039` | `0.73` | `0.29` | No | `0.13 / 0.02` | `withheld` | Group 1 · Warm / Tungsten | **Abstain** | Lamplit portrait withheld (<2 contributors) |
| `p18.arw` | `+0.188, -0.014` | `0.00` | `0.06` | Yes | `0.70 / 0.05` | `withheld` | Group 1 · Warm / Tungsten | **Abstain** | `mixed_light`, `clipped_samples`, `sudden_scene_change` |
| `p20.nef` | `+0.267, -0.015` | `0.00` | `0.09` | Yes | `0.50 / 0.03` | `-0.18, -0.04` | Group 1 · Warm / Tungsten | **Abstain** | `mixed_light`, `clipped_samples` |
| `p03.nef` | `-0.009, +0.011` | `0.00` | `0.00` | Yes | `0.51 / 0.05` | `withheld` | Group 2 · Daylight / Neutral | **Abstain** | `mixed_light`, `insufficient_neutrals`, `clipped_samples`, `sudden_scene_change` |
| `p04.nef` | `-0.153, +0.045` | `0.00` | `0.25` | Yes | `0.02 / 0.00` | `withheld` | Group 2 · Daylight / Neutral | **Abstain** | `mixed_light`, `sudden_scene_change` |
| `p08.arw` | `-0.077, +0.025` | `0.00` | `0.21` | Yes | `0.32 / 0.06` | `withheld` | Group 2 · Daylight / Neutral | **Abstain** | `mixed_light`, `insufficient_neutrals` |
| `p09.cr3` | `+0.004, +0.000` | `0.66` | `0.42` | No | `0.37 / 0.07` | `-0.01, +0.01` | Group 2 · Daylight / Neutral | **Hold** | Within `±0.015` neutral tolerance |
| `p13.nef` | `+0.033, -0.006` | `0.00` | `0.36` | Yes | `0.08 / 0.01` | `withheld` | Group 2 · Daylight / Neutral | **Abstain** | `mixed_light` |
| `p14.arw` | `-0.036, +0.099` | `0.00` | `0.20` | Yes | `0.26 / 0.00` | `withheld` | Group 2 · Daylight / Neutral | **Abstain** | `mixed_light` |
| `p21.cr3` | `-0.021, +0.006` | `0.00` | `0.36` | Yes | `0.23 / 0.07` | `withheld` | Group 2 · Daylight / Neutral | **Abstain** | `mixed_light`, `sudden_scene_change` |
| `p22.nef` | `-0.092, -0.003` | `0.47` | `0.44` | No | `0.01 / 0.00` | `+0.11, +0.01` | Group 2 · Daylight / Neutral | **Hold** | Within `±0.015` group tolerance |

**Key safety finding:** On unrelated scenes with mixed illumination and deliberate tungsten ambiance (`p02.raf`), the clustering cleanly separated warm indoor light from neutral/cool scenes, detected 4 sudden scene-change boundaries, and produced **10 `Abstain` + 2 `Hold` (`0` aggressive forced corrections)** — preventing destructive roll-wide neutralization of intentional mood lighting.

## Experiment 2: Controlled Mixed-Light Shoot (5 Daylight + 5 Tungsten + Sunset + Mixed Window/Lamp)

On repeated subjects under two distinct consistent illuminants plus two intentional exceptions (all sharing Portra 400 / Endura on the same roll):

| Method | Daylight Warmth Jitter (std) | Tungsten Warmth Jitter (std) | Sunset Preserved? | Mixed Window/Lamp Preserved? | Roll-Stock Conflation |
|---|---:|---:|---|---|---|
| Single-frame independent (`This frame`) | `0.0336` | `0.0138` | Yes (withheld) | Yes (withheld) | None |
| Manual single-reference roll sync | `0.0000` | `0.0000` (wrong cast on tungsten: `-0.05` vs `-0.22`) | **No** unless manually excluded | **No** unless manually excluded | High if user syncs whole roll |
| **Lighting group (shared conservative)** | **`0.0000`** | **`0.0000`** | **Yes (`Abstain`)** | **Yes (`Abstain`)** | **None (2 groups auto-split)** |
| **Lighting group + bounded refinement (`±0.06`)** | **`0.0118`** (`-65%` vs single) | **`0.0048`** (`-65%` vs single) | **Yes (`Abstain`)** | **Yes (`Abstain`)** | **None** |

## Decision

1. **Clear benefit on multi-frame shoots under shared light:** Conservative lighting-group balance eliminates frame-to-frame neutral wander across repeated subjects while automatically separating distinct lighting setups on the same film roll and abstaining on mixed light, sunsets, silhouettes, clipped frames, and heterogeneous unrelated collections.
2. **Strictly opt-in — never automatic:** Automatic roll-wide changes remain disabled. Photographers always invoke **Lighting groups (opt-in)…** explicitly from the contact sheet, inspect contributors, exceptions, and `Apply` / `Hold` / `Abstain` badges, may split, merge, or exclude frames manually, adjust strength `0–100%`, toggle optional per-frame refinement, and commit resolved per-frame `warmth` & `tint` values in one single-step undoable operation while keeping exposure, density, and Lab Tech local to each frame.
