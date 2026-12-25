# E100 · Stock 001

**Film Computer · Slide 0.1 · Draft**

Color reversal film · ISO 100 · Daylight · Fixed E-6 response

Expose a photograph once. Save the developed slide, reopen it and switch between **Lightbox** and **Lab Scan**. The two views share every dye value. The bare lamp sets white on the lightbox. Clear film sets white in the scan.

| 18% gray at 0 EV | Result |
| --- | --- |
| Developed cyan, magenta, yellow | 0.573169 · 0.592679 · 0.587401 |
| Transmission at 550 nm | 11.54% |
| Brightness relative to display white | 14.20% Lightbox · 18.00% Lab Scan |

### Run the sheet

With the [Film Computer lab](../README.md#installation-boundary) and Node installed, run from the repository root in Bash.

```bash
source env.sh
"$PY" spec/reference.py
open .work/e100/E100.html
```

The sheet runs offline. **Get E100** saves the complete stock. **Specification** includes the reader. Together they run independently with `node model.js E100.json`. The [small public record](e100.reference.json) pins the profile, reference and seven tests. The local build adds the numerical tables.

### What counts as a match

[Film Computer at db795ae](https://github.com/iamduo/fc/tree/db795aeca3985d3a86d19d4b0a2de44cbfea98fa/filmcomputer) defines the calculation. Match every dye, transmission probe and linear sRGB component in both views within **0.0000001 absolute error**. These tests cover color and tone. Physical validation, grain, halation, diffusion, lens filters and Lab Tech are outside this draft.

<details>
<summary>Implement the reader</summary>

1. **Expose.** Use finite scene-linear Rec.2020 triples. [Exposure](https://github.com/iamduo/fc/blob/db795aeca3985d3a86d19d4b0a2de44cbfea98fa/filmcomputer/spectra.py#L114-L146) clamps negative input channels to zero before triangular interpolation. The D55 prior 0 mesh stores integrated layer responses in row-major order, shaped `(n+2, n+2, 3)`. Use coordinates `n × (R,G) / max(R+G+B, 1e−30)`. Split each cell along the descending diagonal. Scale the interpolated triple by the input sum.
2. **Develop.** For each exposure H use `h = log10(max(H/0.18, 1e−12)) + EV × log10(2)`. Use the original mean of the three h values for `u = h + offset + 0.7 × strength × tanh((h − mean(h))/0.7)`. Clamp u to the knots. Evaluate the stored [piecewise cubic](model.js) in distance from the left knot. Coefficients are indexed by channel, descending power, then interval.
3. **View.** At 81 bands from 380 to 780 nm, `T = 10^(−base − dyes · dye)`. Both D50 weight matrices already include the base. Sum their rows weighted by dye transmission alone. Apply [Film Computer’s gamut mapping](https://github.com/iamduo/fc/blob/db795aeca3985d3a86d19d4b0a2de44cbfea98fa/filmcomputer/material.py#L194-L203) once. Test linear output before display encoding.
4. **Save.** A draft `.fcslide` starts with a UTF-8 JSON header of at most 65,536 bytes, then LF and row-major little-endian float32 cyan, magenta and yellow triples. The [codec](model.js) stores dimensions, EV, model, stock, optical data and credit. Dye values must lie in [0, 3]. Edges are limited to 960 pixels and exposure to ±2 EV in tenths. Saved EV records the exposure already applied.

The [build](reference.py) verifies both renderer identities before compiling the local tables. [Replay checks](check.cjs) open a slide with its optical data alone and reject damaged samples. The [sample scene](../experiments/light-path/README.md#sample-artwork) is synthetic. Browser photo decoding and resizing are outside conformance.

</details>

[Spektrafilm 0.3.3](https://github.com/andreavolpato/spektrafilm/tree/v0.3.3) by Andrea Volpato, © 2026 · [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Local adaptations fill missing samples, enforce monotonic curves and compile exposure, dye and viewing tables. [Observer data and credits](../research/Materials.md#reproduction-and-provenance).
