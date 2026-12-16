# Grain and halation for a future CineStill 800T study

**Research proposal · 16 December 2026 · No change to released stocks**

Keep the spectral renderer. Test whether we can predict the color and reach of the halo around a small lamp and the texture of a uniform wall at several exposures. Use the simplest model that can predict both at the intended viewing size.

**Detail and accuracy are separate questions.** A measured map of where a point of light lands can predict the halo without tracing a single ray. A simulation of billions of particles can still predict the wrong texture if their sizes or sensitivities are wrong. Our current models capture useful behavior, but their parameters have limited support for any specific emulsion.

## What we can claim today

**Halation has a physical basis.** Light that passes through film can return from the base or camera pressure plate and expose nearby emulsion. [CineStill describes this path](https://help.cinestillfilm.com/hc/en-us/articles/360029185291-What-is-Halation). [Kodak illustrates several ways to suppress it](https://www.kodak.com/content/products-brochures/Film/kodak-essential-reference-guide-for-filmmakers.pdf#page=33). Removing remjet alone cannot tell us how much light comes back or how far it travels.

Our [optics model](../filmcomputer/optics.py#L79) spreads a fraction of each layer's linear exposure over two distances before development. A bright sign can therefore expose the dark wall beside it. No brightness threshold selects the sign. At Halation 1, the negative uses weights of 2.2%, 0.5% and 0.18% for the red-, green- and blue-sensitive layers. These are chosen mixing weights. Reading them as measured reflectances would be wrong.

The model preserves a uniform field by redistributing exposure. That convention helps keep the stock's existing response to uniform light intact. It cannot independently predict how changing the backing affects film speed. The model also collapses wavelength into three layer exposures before spreading light. Two spectra that produce identical layer exposures must therefore produce identical halos in this model. A real backing could return them differently. The [Portra contrast fit](Materials.md#spatial-formation-and-checks-against-chart-data) constrains the combined spread and development response. It cannot uniquely identify the halo.

**Grain is a statistical approximation.** In processed color negative film, dye clouds form at exposed sites and the silver is normally removed. [Kodak explains the distinction](https://www.kodak.com/content/products-brochures/Film/kodak-essential-reference-guide-for-filmmakers.pdf#page=57). We [vary dye concentrations](../filmcomputer/optics.py#L137) before printing or viewing. Neighboring points and color layers share some variation. Larger sampling areas average out more texture.

Our standard deviation follows `√(4p(1−p))`, where `p` is the fraction of the modeled maximum dye concentration. The shape resembles independent grains developing with equal probability. We have no measurement equating dye fraction with that probability. The assumed symmetry, single grain scale and fixed correlation can miss how grain changes with exposure. All four slides currently share spatial parameters. Changing output resolution can also change the grain pattern.

## Two checks on the current negative

Both checks use the negative stage of [Portra 400 with Endura, revision 1](../filmcomputer/stock_versions.json), at a 6 µm sampling pitch. They test the equations. Neither establishes agreement with a photograph.

| Input | Result | What it tells us |
|---|---|---|
| One unit of exposure in the center of each layer, Halation 1 and Diffusion 0 | 2.198%, 0.500% and 0.180% fell outside the center sample. Each layer summed to one. | The model spreads light most strongly in the red record even with grain disabled. |
| Uniform green-sensitive layer at 0.1% of maximum dye, Grain 1 | 24.7% of simulated concentrations fell below zero. After clipping, mean dye rose from 0.100% to 0.121% of maximum. | Gaussian noise can bias the mean near a boundary. The absolute shift was small. Its visibility in a print is unknown. |

<details>
<summary>Reproduce the checks from the project root in Bash</summary>

```bash
source env.sh
"$PY" - <<'PY'
import numpy as np
from filmcomputer.optics import PROPERTIES, _optical, _granulate
from filmcomputer.material import _process

o = PROPERTIES["negative"]
f = np.zeros((513, 513, 3), float)
f[256, 256] = 1
_optical(f, 6, o, 1, 0, np.empty(f.shape[:2]))
total = f.sum((0, 1))
print("Total", total, "Outside center (%)", 100 * (total - f[256, 256]))

layer = _process("negative").film
m = layer.develop(np.full((1, 3), layer.hi))[0]
f = np.broadcast_to(.001 * m, (512, 512, 3)).astype("f")
_granulate(f, 6, o, 137, 1, m)
g = f[8:-8, 8:-8, 1] / m[1]
print("Below zero (%)", 100 * (g < 0).mean())
print("Mean before and after clipping (%)", 100 * g.mean(), 100 * g.clip(0, 1).mean())
PY
```

</details>

## Proposed experiment

**Define the target.** Start with a 35 mm negative exposed under 3200 K tungsten at EI 800 and developed in standard C-41. [CineStill specifies the exposure](https://help.cinestillfilm.com/hc/en-us/articles/360028874632-How-do-I-rate-CineStill-800Tungsten) and [reports different density and contrast for ECN-2](https://cinestillfilm.com/collections/best-selling-products/products/800tungsten-c41-36exp-35mm-high-speed-color-negative-135). Use [VISION3 500T data](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-VISION3-5219-7219-technical-information.pdf#page=3) only as a documented starting hypothesis. Changing EI and increasing a halo slider cannot establish 800T color, speed or grain. Evaluate the developed negative first. Name the paper or scanner and inversion separately for every finished comparison.

1. **Isolate the optics.** Compare zero return, the existing model and a candidate with separate direct and returned light. Hold the scene, development and finish fixed. Weight the return by wavelength before summing into the layers. Express its spread in micrometers. If the stock curve already contains uniform reflected exposure, normalize to that reference once to avoid counting it twice. Keep the direct term fixed when predicting a backing change.
2. **Test the grain distribution.** Compare the current model with a bounded distribution that preserves mean dye and allows grain strength and scale to change with exposure. Measure clipping, mean drift, variance, color correlation and noise power by spatial frequency. Try multiple grain populations or individual dye clouds only if the simpler model misses repeatable structure. [Stephenson and Saunders](https://eprints.bournemouth.ac.uk/10547/1/grain.pdf) show why matching the noise spectrum alone can still miss visible structure at high magnification.
3. **Separate the effects.** Use uniform patches, a sharp edge and white, red and blue points against dark and gray backgrounds. Sweep source brightness without clipping. Double the source exposure and check that the excess exposure in the halo doubles before development. Check halo color and distance after development independently. With grain off the halo should remain. With all spatial light spread off, grain alone should produce no systematic halo. Compare fixed seeds for edits and many seeds for statistics.
4. **Check the workflow.** Compare native crops, downsampled exports and previews at matched physical size. Check repeated renders, tile boundaries, memory and latency. Treat clipped lamps and unknown LED spectra as uncertain inputs. The [RGB reconstruction](Materials.md#how-rgb-ambiguity-is-handled) cannot recover missing highlight energy or uniquely identify the source spectrum.

## Decision and release

The first deliverable would be a side-by-side comparison of the existing and proposed models on synthetic inputs. Report how much the mean dye shifts, where the halo falls and how long each render takes. Reject a candidate that introduces a systematic shift on uniform fields at the reference setting or fails the exposure scaling check. Keep any parameter without stock data labeled as an assumption.

Describe an exploratory profile as **a tungsten negative inspired by CineStill 800T with modeled halation and statistical grain**. Keep the [existing priorities](../Film-Computer-Strategy.md#film-stock-priorities). Physical photographic validation and Adaptive detail preservation remain [deferred](../Film-Computer-Strategy.md#nice-to-have).

When [physical comparison](Physical-validation.md) becomes possible, reserve separate rolls, scenes and light sources for evaluation. Record the camera, lens, pressure plate, process and reader. Repeat scans to estimate reader noise. Compare halo profiles by channel and distance, grain statistics at matched density and aperture, and exposure and color curves. Require improvement beyond measured repeatability on held-out cases without unacceptable regressions in the other measures. A match to one scanning workflow supports a claim about that workflow only.

Keep revision 1 and earlier recipes intact. For any future calibration candidate, follow the [private visual log](../README.md#private-visual-log) and [rollback procedure](../README.md#stock-history-and-rollback), test every stock affected by shared code and record revisions, evidence, uncertainty and hashes. Keep the current default if the evidence is inconclusive.
