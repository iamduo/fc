# Testing an implementation

Use [E100](E100.json) revision 1 with its embedded E-6 revision 1. [Film Computer](https://github.com/iamduo/fc/tree/db795aeca3985d3a86d19d4b0a2de44cbfea98fa/filmcomputer) produced the answers in [vectors.json](vectors.json). No camera, auto exposure or file decoder participates.

First check the direct spectral path without a filter. A flat spectrum of 0.18 gives layer exposures (0.18, 0.18, 0.18). Set just band 54 (650 nm) to one and all others to zero. Expect (0.135920796403, 0.000001094000, 0.000008903486). Use the point tolerance.

Require all 29 cases and 65 probes in the supplied order. Use exactly the width, height and settings in each case. An array input is one scene-linear Rec.2020 pixel. For `chart` compute the entire frame. Coordinates start at (0,0) in the upper left, x right and y down. Multiplication applies to all three components.

```text
cx = floor(width/2)
cy = floor(height/2)
rgb = ((x mod 17)/32, (y mod 13)/16, ((x+y) mod 11)/16)
if x ≥ cx, multiply rgb by 0.125
replace pixel (cx,cy) by (32,9,2)
replace pixel (0,0) by (4,1,0.2)
```

At every listed (x,y) compare all components in order. Use unrounded intermediates apart from required spatial storage.

| Probe | Meaning |
|---|---|
| exposure | Layer H after the lens, before spatial sampling |
| scattered | Layer H entering logarithmic development |
| dyes | Final cyan, magenta, yellow values before file encoding |
| transmission | Total T at 450, 550, 650 nm in that order |
| lightbox and lab_scan | Gamut-mapped linear sRGB |

For a reference match the maximum absolute error per component is **10⁻⁷** for point cases and **0.000003** for charts. Reject missing, extra or nonfinite results. Check all cases, including border pixels. Alternate precision is fine within these limits. Report accelerated results separately if they miss a limit.

The chart probes record Film Computer’s final clamp before serialization. At saturation a probe can equal the binary64 curve maximum. A binary32 spatial buffer rounds this by at most half a binary32 step. Use the chart tolerance here.

For file exchange, write every case as a [slide](Slide.md). Reopen without the stock or source. Require the same header values and all dye pixels exactly as rounded once to binary32. Recheck transmission and both views within 0.000003. Invalid lengths, unsupported models and nonfinite data must fail. Repeating development with a fixed seed must reproduce its pixels. Switching view must leave saved bytes unchanged.

Passing demonstrates agreement on this suite. The rules still apply between samples. This is a computational reference for the named version. It makes no claim of agreement with physical E100.
