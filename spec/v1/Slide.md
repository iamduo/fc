# Developed slide · fc/slide-1

A `.fcslide` holds one developed transparency. A viewer can recover its spectral transmission and both D50 views from the file alone. Exposure, filtration, scattering, development and grain have already happened. Viewing must leave all stored dye values intact.

## File layout

1. Write one UTF-8 JSON object, 1 to 65,536 bytes inclusive, without a byte order mark, raw CR or raw LF. Follow it with exactly one separator byte `0A`. The header limit excludes this separator.
2. Immediately write `width × height` pixels. Start at top left, move right, then down. Each pixel contains cyan, magenta, yellow in that order, each an IEEE 754 binary32 value in little-endian byte order. Round once to nearest, ties to even. Values must be finite in [0, 16]. For instance `[1, 0.5, 0]` occupies `00 00 80 3F 00 00 00 3F 00 00 00 00`.
3. End the file after exactly `12 × width × height` payload bytes. Omit padding, compression and trailers. The payload can begin at an unaligned address.

Reject invalid UTF-8, lone surrogates, malformed JSON, duplicate object names after escape decoding, unknown or missing fields at any depth, invalid numbers and incorrect lengths. Member order is immaterial. Names and strings are case-sensitive. Interpret JSON numbers as finite IEEE 754 binary64, rounded to nearest with ties to even. Apply all bounds inclusively after that conversion. Integer fields must have integral values. Never coerce strings, booleans or null to numbers.

## Header

The following keys are required exactly once. An identifier matches the full ASCII pattern `[A-Za-z0-9][A-Za-z0-9_.-]{0,63}`. A positive uint32 ranges from 1 to 4,294,967,295.

| Key | Value |
| --- | --- |
| `model` | Literal string `fc/slide-1` |
| `id`, `revision` | Stock identifier and positive uint32 revision |
| `process` | Object with exactly `id` and `revision`, a process identifier and positive uint32 revision |
| `credit` | Plain Unicode text containing at least one character other than U+0020. Exclude U+0000–001F, U+007F–009F and U+2028–2029. Treat as inert text. |
| `width`, `height` | Positive uint32 pixel counts. Require `12 × width × height ≤ 2^53 − 1`. Check length with overflow-safe arithmetic before allocating. |
| `settings` | Object containing the applied values below |
| `base` | 81 base optical densities in [0, 16] |
| `dye` | Three arrays of 81 optical densities per unit dye in [0, 16], in cyan, magenta, yellow order |
| `views` | Object containing exactly `lightbox` and `lab_scan`. Each holds 81 rows of three signed weights in [−1, 1] in linear sRGB order. |

For the reference stock use `E100` revision 1 and `E-6` revision 1. Other identifiers and revisions are valid. Read the embedded optical arrays even when a local stock shares the name. Reject other model versions. The earlier draft `fc/slide-0.1` has a different layout.

### Applied settings

All nine keys are required. These values record how the slide was made. Never reapply them. The pixel pitch in both axes is `gate_mm / max(width, height)` millimeters. A viewer with insufficient memory may report a resource limit. The format has no preview-size restriction.

| Keys | Value |
| --- | --- |
| `gate_mm` | Long edge of the film in millimeters, 8 to 200 |
| `film_ev` | Exposure in stops, −3 to +3 |
| `warmth`, `tint` | Layer exposure controls in equivalent stops, ±0.60 and ±0.45 respectively |
| `filter` | JSON null or one string among `81C`, `81A`, `85B`, `82A`, `82B`, `80A`, `81B` |
| `diffusion`, `halation`, `grain` | Each a multiplier from 0 to 2 |
| `seed` | Integer from 0 to 4,294,967,295 |

Default to a 36 mm gate, zero exposure compensation, zero warmth and tint, no filter, all three spatial amounts at 1 and seed 137. Use Lightbox for the initial view. Save the actual settings even when all are at their defaults.

### Two-pixel example

Take the `Gray 0` and `Red` dye triples from [vectors.json](vectors.json) in that order. Use their common settings, width 2 and height 1. Copy the E100 identity, credit, base, dye and views verbatim. Copy only the process id and revision. The 24 bytes after the LF are

```text
3B BB 12 3F  D6 B9 17 3F  E6 5F 16 3F
11 2F CB 3D  DA 41 8A 3F  86 4D CD 3F
```

## Read the slide

Band `j` runs from 0 through 80 at `380 + 5j` nm. For a stored triple `d`, compute image density `A[j] = Σᵢ d[i] × dye[i][j]`. Transmission is `10^(−base[j] − A[j])`. The D50 weights already include the base, wavelength sampling and white adaptation. Lightbox uses the uncovered lamp as white. Lab Scan uses clear film.

Apply [Model §4](Model.md) to render either view. Use the embedded arrays in place of the stock arrays.
