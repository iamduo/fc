# Independent CineStill 800T

**26 December 2026 · R6 default · R7 optical print · R8 coupled scattering study · Cs41 at EI 800 · Portra Endura print**

Light enters a tungsten-balanced negative. A small fraction travels through the clear base and back into the film near its point of entry. The light changes the amount of cyan, magenta and yellow dye in each tiny area of the negative. A second light shines through those dyes onto color paper. We show the resulting print under D50.

R8 follows how far each ray has already moved sideways when it enters the base. It preserves the amount of reflected light in R7. The red fringe fits more of the observed profiles under a shared estimate of the lamp, but the width errors are mixed. R6 and R7 improve on the released version on six of eight night scans. Thirteen chart pairs leave R6 and the released v5 close overall. The scans are third-party positive images with their own lab decisions. They cannot establish how a new 800T negative of a given scene would measure.

R6 is the default **only** for `python -m research.tungsten`. The Mac, iPad and normal CLI retain `cinestill800t-v5`, prior edits, Stock Lab controls and recipe replay. Research manifests are separate from app recipes. No new stock is registered in the app.

## Try it

Use a separate environment to demonstrate independence. This example uses CPython 3.13.12 and `uv` from the repository root. Use a fresh output stem for each proof. These paths are local and ignored by Git.

```bash
uv venv --python 3.13.12 .work/tungsten-env
py="$PWD/.work/tungsten-env/bin/python"
uv pip install --python "$py" -r research/tungsten/requirements.txt
"$py" -m research.tungsten.prepare --fetch --glass
"$py" -m research.tungsten develop /path/to/photo.dng output/night --archive
"$py" -m research.tungsten print output/night.json output/optical --enlarger 8x
"$py" -m research.tungsten develop /path/to/photo.dng output/coupled --revision 8 --archive
"$py" -m research.tungsten develop /path/to/photo.dng output/no-return --revision 8 --halation 0
"$py" -m research.tungsten print output/night.json output/fixed --timing 0
"$py" -m research.tungsten bracket output/night.json output/extra --ev 1
"$py" -m research.tungsten develop /path/to/photo.dng output/day --filter 85
```

The explicit preparation step retrieves the film data. Omit `--fetch` for offline verification or supply `--local /path/to/inputs`. The five core inputs are listed in [source.py](tungsten/source.py). The optional [Kodak Wratten 85 series plot](https://www.kodak.com/content/products-brochures/Film/Color-Conversion-Filters-85-Series-Spectral-Transmittance.pdf) adds one PDF and a local trace. Preparation checks SHA-256 before accepting the data. Rendering performs no network operations. The isolation test used only the shared photo decoder, spectral math and stock history from Film Computer, alongside the research code and dependencies.

A proof writes a 16-bit sRGB TIFF, a JPEG preview up to 2400 pixels and a JSON manifest. With `--archive`, two float32 arrays preserve the exposure field before the EV adjustment and the developed dye amounts. Budget 24 extra bytes per pixel for both arrays together. Reprinting changes the enlarger light. Bracketing develops the saved light field again with an added film exposure. Neither needs the original RAW. Both use the original development manifest. Each verifies the relevant data and implementation hashes. The original study manifests predate the extra metadata checksum. Checksums detect accidental changes.

| Choice | What changes |
|---|---|
| `--edge 1600` | Smaller input for a quick proof. Use native size to inspect grain or bright edges. Grain depends on film sampling pitch. |
| `--timing 0` to `1` | A single enlarger correction for the frame. RAW defaults to 0.4 of the scene-neutral log exposure. A balanced positive lacks the original illuminant and uses a 4050 K fallback at 0.4. |
| `--grain 0`, `--halation 0`, `--diffusion 0` | Disable individual effects. Each runs from 0 to 2, centered at 1. Grain uses a fixed seed of 137 by default. The gate defaults to a 36 mm long edge. |
| `--filter 85` or `85B` | Apply the filter transmission before film exposure with two thirds of a stop compensation. [CineStill suggests 85](https://help.cinestillfilm.com/hc/en-us/articles/360029186431-Should-I-use-a-filter-on-800Tungsten-in-daylight) for a warmer daylight result. |
| `--lamp T3200`, `--lamp FL11`, `--lamp LICA:LED` | Optional prior for an identified light in a daylight-decoded RAW. LICA needs `prepare --audit`. Leave unset for unknown or mixed light. |
| `--spectrum lamp.csv` | Use a measured illuminant in place of a name. Two numeric columns, wavelength in nm and proportional power, increasing over at least 380–780 nm. Prefix a header with `#`. |
| `--neutral X Y WIDTH HEIGHT` | With a specified light, use a known neutral patch in the decoded RAW at the chosen size. Preserve its luminance and match its color to the lamp. Avoid clipped or dark patches. |
| `--sensor-noise` | Optional Bayer noise reduction before the film. Exposure, balance and film settings stay fixed. Fine scene detail may be lost. |
| `--revision 1` through `8` | Choose a study revision. R3/R4 and R6/R7 each share a negative. In either pair, `print --enlarger ideal` or `8x` switches the projection. R8 needs a fresh exposure and keeps the 8× projection for replay. |

## Where the data comes from

The [released model](CineStill-800T.md) reads SpektraFilm's Vision3 500T and Portra Endura profiles. The [SpektraFilm data license](https://github.com/andreavolpato/spektrafilm/blob/v0.3.3/SPEKTRAFILM_LICENSE.txt) identifies the profiles and direct derivatives as CC BY-SA 4.0. No SpektraFilm table, LUT, fit target, learned coefficient or generated default is used to construct the independent stock. The optional `--released` benchmark arms and [control script](tungsten/released.py) run the existing renderer separately.

The input sources have different terms.

- [Jan Lohse, spectral_film_lut, pinned revision](https://github.com/JanLohse/spectral_film_lut/tree/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d) supplies 5219 sensitivity, dyes, minimum density, sharpness and granularity, the Portra Endura paper curves and Status M and A readers. The repository uses the [MIT license](https://github.com/JanLohse/spectral_film_lut/blob/9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/LICENSE), copyright 2026 Jan Lohse. Preparation retains the license with the files. The loader parses numeric literals without executing the downloaded modules.
- [CineStill's process comparison](https://cinestillfilm.com/collections/cinestill-processing-supplies/products/cs2-cine-simplified-ecn-2-bath-kit-low-contrast-motion-picture-color-negatives-for-ecp-scanning), reproduced by [EMULSIVE](https://emulsive.org/articles/a-deeper-dive-into-cinestill-simplified-cs2-chemistry-ecn-2-cinestill), supplies **one** chart of actual 800T at 3200 K, 1/50 s. We trace the Cs41 panel locally. [CineStill's rating guidance](https://help.cinestillfilm.com/hc/en-us/articles/360028874632-How-do-I-rate-CineStill-800Tungsten) supports EI 800. We assume the graph's −1.535 log exposure reference corresponds to metered 18% gray and assume a Status M reading.
- [Colour](https://www.colour-science.org/) supplies the CIE observer, standard illuminants and color-difference functions. The manufacturer graphics and optional evaluation sources retain their own terms. We have no general MIT grant for those materials. No charts, downloaded profiles, camera estimates, scans, originals or proofs ship here. Recheck rights before distributing assets.

## Eight preserved revisions

The [stock register](../filmcomputer/stock_versions.json) records all eight research hashes, evidence and remaining uncertainties. The released v5 stays last in the history. Each experiment has its own pinned private visual run against the initial and last accepted 800T renderings and preceding experiments. The study reader checks profile bytes, the rendering modules, observer and standard lights. The manifest additionally records optional input treatments. These hashes identify a rendering implementation.

| Revision | Change and decision |
|---|---|
| R1 | Solve for three dye loads simultaneously at the 21 neutral exposure positions. A densitometer reads the log of total transmitted light through broad filters. Reading the plotted densities as dye amounts would double-count some absorption. Integrate at 401 wavelengths from 380 to 780 nm, including the paper exposure and final view. |
| R2 | Calibrate the nonlinear transmission fluctuations through a circular 48 µm aperture. Match the negative before asking how grain appears in a print. |
| R3 | Model how development of one record inhibits its neighbors. The neutral wedge stays fixed. The color separation is a hypothesis tested independently of the scan pixels. |
| R4 | Reprint the identical R3 dye array through an 8× f/8 enlarger with wavelength-dependent diffraction, paper scatter during exposure and a second dye traversal in reflection. [Engeldrum’s example](https://www.imaging.org/common/uploaded%20files/pdfs/Papers/2003/PICS-0-287/8514.pdf) gives generic substrate constants. This softer option remains available on its own. |
| R5 | Follow a distribution of ray directions into the clear base. Separate internal reflection from light that reaches the pressure plate and returns through the air gap. Retain the ideal enlarger for comparisons. |
| R6 | Replace fixed grain populations with two cluster sizes whose proportions vary with density and layer. Keep the R5 exposure field, timing and directional return. This is the default independent negative. |
| R7 | Project the unmodified R6 dyes through the same f/8 lens and paper model as R4. Choose this version to see the effect of a finite enlarger. |
| R8 | Carry the exit position of each ray together with its direction. Retain R5 path weights, R6 grain and R7 print optics. Keep this candidate optional while the wide-angle scattering remains uncertain. |

The light estimate is a nonnegative spectrum at each vertex of a triangular linear Rec.2020 grid. A maximum-entropy solve matches the observed RGB under a D55 prior. Interpolation is linear in scene intensity. A known lamp changes the prior and fixes the response of a uniform reflector. The scene spectrum is not uniquely determined by three RGB values. The print light is adjusted once per frame, before projecting the negative. Display gamut clipping occurs at proof encoding.

## What the measurements establish

### Neutral response and sharpness

We read the upper left graph by the centers of its colored strokes, then interpolated the dye loads. At 20 intermediate positions per channel the RMS error against another reading of **that same chart** was 0.00070 D. Moving the reading window and changing the color threshold shifts some readings by 0.0166 D. These numbers measure interpolation and chart-reading precision. They cannot establish film accuracy to four decimals. The Cs2 panel differs by 0.206 D and the unmodified cinema curve by 0.172 D. V5 gives 0.0539 D on the comparison reader, or 0.0055 D after removing each channel’s constant offset. Both renderers reproduce the curve shape within the plotted precision.

We checked the external numeric readings against [Kodak H-1-5219, pp. 3–4](https://www.kodak.com/content/products-brochures/motion-picture/KODAK-VISION3-5219-7219-technical-information.pdf#page=3). All 350 knots across MTF, sensitivity, dye density and the paired granularity graphs fall within three original raster pixels of dark ink after removing long grid lines. Adjacent curves and labels can produce false matches. The MTF series in this input is ordered blue, green, red. The fitted responses at 80 cycles/mm are 0.363 red, 0.286 green and 0.154 blue. Alternating-point RMS errors are 0.009, 0.009 and 0.013 respectively. These are pre-return 5219 estimates.

We followed the vector paths in [Kodak E-4021, pp. 7–8](https://125px.com/docs/paper/kodak/e4021-200909.pdf#page=7), including the cubic segments. Paper dye spectra differ by 0.0027–0.0039 D RMS and the three characteristic curves by 0.012–0.018 D RMS. After aligning each curve at gray, first-order propagation through the paper reader gives a median estimated ΔE00 of 0.56 and p95 of 1.41 across 257 equal-exposure offsets of ±0.64 log units. This tests the reading of the graph, with all other assumptions held constant.

### Halation

Light travelling back into a red-sensitive layer adds red exposure around bright objects. The original R3 model assumed broad scattering. R5 and R6 infer the outgoing directions from the red-layer spread and a **35.5 µm proxy depth** in [Clément Montméa’s 500T micrograph, appendix 4](https://www.ens-louis-lumiere.fr/la-recherche/memoires-et-travaux-de-fin-detudes/etude-de-la-texture-du-film-grain-halation-et-rendu-de-details-recherche-de-pipelines-de-traitement-dimages-redonnant-de-la-materialite-aux-images-numeriques/). Assumptions include a 127 µm base, index 1.485, a nominal f/2.8 pupil, 20 µm air gap and 9% diffuse plate. We use Snell refraction and unpolarized Fresnel reflection. The shape of each layer’s kernel assumes a tungsten spectrum. The relative energy in each path still varies with wavelength. Counted together, the direct and returned paths conserve exposure at each wavelength for a uniform field.

At 3200 K the modeled red-record share arriving via the base and plate falls from 29.5% in R3 to 10.3% in R6. This number comes from the model. We assessed the visible fringe using 11 lights from [Arandomphotographer’s road scan, CC BY 4.0](https://commons.wikimedia.org/wiki/File:Long_Exposure_at_Night_of_a_Road_on_Cinestill_800T.jpg) and two sets of bulb exposures from the [CS-413 study](https://github.com/cs-413-cinestill/800t-emulation).


For each light we sampled 192 directions in 10 µm radial steps, assuming 36 mm across the image. We subtract the local background and normalize each encoded channel by its own peak. The apparent fringe width is the difference between the radii where red and green first fall to 20%. To give every renderer the same light, we choose its size and peak exposure by comparing the **average predicted green profile** to the scan. The search spans 2–15 stops above gray, with a Gaussian source for the street and a disk for the bulb. No red sample selects a parameter. All three use a 3200 K lamp and omit grain, short-range diffusion, adjacency and projection blur here.

| Median absolute error at 20% | Released v5 | R3 | R5 and R6 |
|---|---:|---:|---:|
| 11 streetlights in one photo | 412 µm | 220 µm | 59 µm |
| Five frames of one bulb | 436 µm | 275 µm | 31 µm |
| Four further frames of the same setup | 436 µm | 263 µm | 60 µm |

The profile also matters. Starting at the observed green half-height and continuing 1 mm outward, median RMS error of normalized red minus green fell from 0.401 to 0.145 on the street, 0.369 to 0.077 on the bulb and 0.368 to 0.084 on the remaining frames. The test is labeled R5 in [halo_check.py](tungsten/halo_check.py) because R6 changes only grain.

Allowing each renderer to choose its own source from green gives 477 vs 42 µm on the street and 429 vs 117 µm on the first five bulb frames for v5 vs R6. Redirecting 5% of the flux through a broad 375 µm lens skirt gives 204 vs 52 µm and 292 vs 62 µm with a shared source. At **50%** height with that skirt, R6 does worse than v5 on the street. The results depend on the optics, scan, clipping, assumed geometry and threshold. Twenty lights across two setups cannot establish a universal gain.

#### R8 follows position and direction together

[CineStill describes](https://cinestillfilm.com/pages/frequently-asked-questions) light reflecting inside the film base or from the pressure plate back into the red-sensitive layer. R7 samples the outgoing direction, then applies a separate blur for the spread in the coating. But a ray that changes direction early has already traveled sideways by the time it reaches the base. [R8](tungsten/coupled.py) keeps that displacement with the ray. A specular reflection preserves lateral direction. A diffuse plate randomizes the direction of the return leg. Each path adds exposure **before** dye development. There is no highlight threshold or red tint in the print.

The derivation uses the small-angle diffusion model in [Osnabrugge et al., Eq. 8](https://ris.utwente.nl/ws/portalfiles/portal/29506151/generalized.pdf#page=3). For each fitted red spread σ and depth z, independent angular deflections give exit position X with variance σ², scattering slope variance a = 3σ²/z², and covariance za/2 per axis. A focused pupil contributes independent slope variance p² = (4 N n)⁻² for f-number N and index n. We approximate that pupil by a Gaussian of equal variance. Given total slope S, put q = a/(a + p²). The mean position is zqS/2 and the residual variance is σ²(1 − 3q/4). Apply that mean to the ray, then integrate the residual spread within each component. The red fit supplies the outgoing directions for all three records at the back of the coating.

The model allocates 89.69% of the 3200 K red response to direct exposure, 5.76% to internal reflection and 4.55% to the plate, exactly as in R7. These are modeled fractions of the normalized red response. The attenuation in the undeveloped layers, the plate reflectivity and the direction distribution have not been measured on 800T.

**Numerical check.** A separate [ray walk](tungsten/ray_check.py) takes 64 independent deflections per ray and tracks position, direction and wavelength through the returns. It uses the same optical assumptions without drawing from the renderer’s kernels. The table gives root-mean-square radius in µm for the red record under 3200 K, conditional on each path. The renderer samples a 10 µm grid. Less than 0.001% of weighted rays fall outside the 2.2 mm support.

| Return path | R7 | R8 | 1,048,576-ray walk |
|---|---:|---:|---:|
| Base | 243.52 | 257.64 | 257.49 |
| Plate | 126.08 | 128.96 | 128.64 |

**Where this could fail.** Only 3.84% of simulated rays meet the condition for total internal reflection, above 42.33°. They supply 49.6% of the base return and 83.4% of its second radial moment. This is precisely where extrapolating a small-angle approximation is least reliable. Agreement between the two calculations verifies the implementation under those assumptions. It cannot validate the physical film.

The ray check also shows why a sharpness chart alone cannot settle this question. Put more scattering near the entrance, spread it uniformly, or put more near the exit. Adjust the scattering power in each thought experiment to yield exactly the same two Gaussian spreads at the exit. The predicted fraction of directions above the critical angle is then 1.15%, 3.83% or 13.17% respectively. These examples demonstrate ambiguity within the model. They are neither physical measurements nor confidence limits. The renderer retains uniform scattering.

**Scan check.** Freeze each lamp estimate from the original R3, R5 and released v5 green comparison before introducing R8. R5 stands in for the R7 backing in this test with grain and projection disabled. The profile measure is the normalized red-minus-green RMS error defined above. Width is the absolute error in the red and green separation at 20%. Each cell shows a median and lower is closer.

| Source | R7 profile | R8 profile | R7 width | R8 width |
|---|---:|---:|---:|---:|
| 11 streetlights | 0.1446 | 0.1361 | 59.2 µm | 41.2 µm |
| Five bulb frames | 0.0769 | 0.0735 | 30.6 µm | 34.1 µm |
| Four further bulb frames | 0.0841 | 0.0781 | 59.9 µm | 59.9 µm |

With the same lamp, the profile error drops for seven streetlights and seven bulb frames. Pooled over all nine bulb frames, the width error rises from 49.6 to 57.1 µm. If each renderer fits its own lamp from green, only nine of the twenty profiles improve and the median bulb profile error rises from 0.1172 to 0.1286. A broad lens skirt also changes the ranking. The two setups leave too much uncertainty to replace a default. Color stays effectively tied with R7, at 7.39 ΔE00 on the eight night scenes and 23.11 across the thirteen charts for both versions.

#### A clipped light has unknown brightness

The CS-413 digital lamp series changes aperture and shutter in tandem, with all nine images reaching the RAW ceiling. A single clipped frame cannot reveal the true peak. The shared RAW decoder uses [LibRaw highlight blending](https://www.libraw.org/docs/API-datastruct-eng.html). R8 uses its output without adding exposure at saturated positions. The older [highlight study](tungsten/highlights.py) retains a separate hypothetical fourfold stress test for reproducibility. That diagnostic never enters R8.

The [source audit](tungsten/contributors.py) counts sites at or within 1/8192 of sensor white in each Bayer block. It separates the decoded positions into three groups according to whether zero, some or all four sites reach that limit. It propagates each group's light through the same return paths and checks that the sum reproduces the full returned red exposure. The report covers pixels up to 100, 100–300 and 300–500 µm outside near-ceiling sources. Demosaicing can mix neighboring values. The percentages describe the modeled light supplied by each group, without estimating how much brighter a clipped source really was.

### Negative and print grain

The negative test compares the **standard deviation of optical density** after averaging transmission through a 48 µm circular reader with the 5219 proxy. It uses two sample pitches, 3.086 and 5.984 µm. Across six exposures and three channels per pitch the mean absolute relative error is 87.0% for v5 under this reader, 3.37% for R1, 0.66% for R2 and 0.68% for R6. On another 90 R6 measurements at five intervening exposures with three new seeds, the mean is 0.66%, worst case 1.98% or less and absolute average density shift at most 0.0015 D. The reference and the calibration share a proxy. These percentages describe agreement with that reader alone.

R6 uses two sizes from [Stephenson and Saunders](https://diglib.eg.org/bitstream/handle/10.2312/LocalChapterEvents.TPCG.TPCG07.069-072/069-072.pdf?sequence=1#page=2), 6.5 and 15 µm. Increasing developed density recruits finer clusters, more slowly in the blue record. This follows the direction of Montméa’s observations for 500T. The shared fraction of variance at gray (about 91%) is the minimum that keeps average opponent-color variance at or below lightness variance in the modeled gray print. This is an explicit assumption. A single RMS measurement cannot determine grain size, color correlation or shape.

For a **positive** comparison we sampled 71 midtone windows from three CS-413 light-box scans and eight synthetic windows per model. Each window is 256 pixels square at an assumed 36 mm across 5456 pixels. We used 8-bit sRGB, L* from 42 to 66 and subtracted a 12-pixel Gaussian in Lab. Here are the medians.

| Positive | L* RMS | Chroma RMS / L* RMS | Neighbor correlation | Power at ≥0.25 cycles/pixel |
|---|---:|---:|---:|---:|
| Light-box scans | 3.49 | 1.22 | 0.63 | 23% |
| v5 | 6.26 | 1.04 | 0.59 | 31% |
| R3 | 3.85 | 1.84 | 0.37 | 52% |
| R4 | 2.70 | 1.90 | 0.55 | 34% |
| R6 | 3.84 | 1.16 | 0.43 | 45% |
| R7 | 2.75 | 1.32 | 0.60 | 28% |

R6 gets closer in strength and color. **Its texture is still finer than this scan.** V5 is closer than R6 on the last two measures. The R7 projection improves both measures again but reduces the strength too far. The scans contain scanner processing and scene texture. The prints have a different tone curve. Among eight additional photographs from Commons, two lacked usable midtones. In those with at least 16 qualifying areas, high-frequency power ranges from 1.5% to 44%. A universal scanner blur would be hard to justify.

A separate neutral scene checks whether texture changes with exposure. For 14 steps, [step_check.py](tungsten/step_check.py) compares five disjoint 128-pixel squares per step with uniformly filled bands using median color from the matching digital chart at the same film pitch. This excludes the digital camera’s noise. Both models disable film diffusion and backing return for this check. No fitted scan curve or scanner blur is used.

| Darkest four → brightest four steps | Positive scan | v5 | R6 | R7 |
|---|---:|---:|---:|---:|
| High-frequency power | 15 → 36% | 31 → 31% | 39 → 52% | 23 → 35% |
| Neighbor correlation | 0.72 → 0.51 | 0.59 → 0.59 | 0.51 → 0.37 | 0.65 → 0.55 |
| L* RMS | 6.06 → 0.47 | 3.02 → 3.23 | 2.13 → 2.20 | 1.55 → 1.54 |

Across steps, rank correlation between exposure order and fine-scale power is 0.97 in the scan, 0.25 in v5 and 0.97 in each of R6 and R7. Neither candidate explains how strongly the lab compresses noise toward white. The median lightness discrepancy is roughly 12 L* units. Differences in the tone curve confound this comparison.

### Color

The neutral graph cannot constrain how a strong exposure in one layer changes development in another. [design.py](tungsten/design.py) fits six nonnegative couplings to 306 analytic surfaces at 18% luminance under 3200 K. The optimizer limits single-layer to neutral gamma ratios at gray to 1.6. [Kodak’s C-41 examples](https://patents.google.com/patent/US6274299B1/en) give context for this guard. We do not know these ratios for 800T.

We tested the result on 18 different BabelColor chromatic reflectances normalized to equal brightness, 15 of them inside the fit’s feasibility limits. From R2 to R3, median ΔE00 between the print and the ideal scene fell from 10.17 to 5.27, and mean chroma ratio rose from 0.69 to 0.91. This is a **synthetic color reproduction check**. A film can deliberately depart from scene color.

#### Paired positive scans

The [CS-413 project](https://github.com/cs-413-cinestill/800t-emulation) links [a set of digital exposures and scans](https://drive.google.com/drive/folders/1o8s59JwpYBfTTskVF3c7DCLGVQAuGsFa?usp=drive_link). We used the Panasonic RAWs with the same daylight conversion, automatic input metering, 40% timing, 36 mm film gate, automatic assistance off and grain off in each arm. The reference is a finished 8-bit positive tagged Fujifilm Digital Link, treated as sRGB. Film exposure, scanner transfer, lab color decisions and any later processing can change the comparison. The reference images are used for evaluation only. We found no permissive redistribution license for the set.

The chart check uses an 1800-pixel RAW, 45 TE226 patches and 12 strips of 24 patches. The first five pairs were seen during R2. The remaining eight were held back until R3 was fixed. Later revisions are not blind to those results. The scores below are medians of individual patch ΔE00, with optical spread enabled. Lower is closer.

| Cases | v5 | R2 | R3 | R6 | R7 |
|---|---:|---:|---:|---:|---:|
| First five pairs, 141 patches | 20.66 | 22.72 | 21.20 | 21.28 | 21.26 |
| Further eight pairs, 192 patches | 24.67 | 26.90 | 23.57 | 23.69 | 23.70 |
| Pooled, 333 patches | 23.30 | 25.00 | 23.02 | 23.11 | 23.11 |

R6 and R7 each came closer than v5 on 181 patches and six of thirteen charts. Several patches share the same surface and lighting. Treating these as 333 independent votes would overstate the evidence. On TE226 alone, v5 is clearly closer (9.34 vs 12.26 for R6).

With optical spread disabled the pooled R6 and v5 medians are 23.10 and 23.17. On the 12 strips, the mean of per-chart medians is 24.39 for R6 and 24.49 for v5. Removing a single Lab offset estimated from 16 off-chart white margins in each pair reduces this to 11.28 and 12.77. That diagnostic uses scan information. Separately, assuming the **digital** margin represents 80% white adds 1.01–1.40 stops to both models and reverses the ranking (11.00 and 10.24). No offset or white-card correction is in the stock.

#### Night photographs

After the R6 negative was fixed we checked eight other CS-413 scans against 14 digital frames. We use SIFT landmarks and one robust projective transform per pair. Each has at least 117 accepted matches and median reprojection errors from 0.47 to 2.15 pixels at 1200 pixels wide. We sample 13 × 13 windows on a 24-pixel grid across the overlap and compare median linear RGB colors using ΔE00. We take the median per digital frame, then per scan, then across the eight scans. Each scan has the same weight.

| Region by scan lightness | Matched patches | v5 | R6 | R7 | Scans closer with R7 than v5 |
|---|---:|---:|---:|---:|---:|
| Whole overlap | 20,908 | 8.48 | 7.38 | 7.39 | 6/8 |
| Dark, L* below 20 | 11,561 | 5.32 | 4.91 | 4.90 | 5/8 |
| Middle, 20 to below 70 | 6,721 | 22.09 | 19.90 | 19.91 | 7/8 |
| Bright, 70 or higher | 2,626 | 16.50 | 15.60 | 15.66 | 3/8 |

The R3 whole-scene score was 7.77. Repeating at 48-pixel spacing puts R7 at 7.42 and v5 at 8.45. The exact paired bootstrap over eight scenes gives a 95% interval of −0.61 to +3.50 ΔE00 for improvement from v5 to R7. It includes zero. More than half the measured regions are dark. The middle and bright regions still show substantial mismatches. The optional local viewer shows all pairs and keeps geometry-only image registration separate from rendering.

#### Metering and printer balance

For a sensitivity check, apply each setting to **all 14** digital exposures. Use the R6 ideal projection to keep the optics fixed while varying color filtration and exposure. Here are the medians over the same eight scenes at 24-pixel spacing.

| Film exposure relative to the common meter | v5 standard | R6 standard | v5 fixed 3200 K | R6 fixed 3200 K |
|---|---:|---:|---:|---:|
| −1 EV | 10.89 | 10.33 | 9.81 | 9.36 |
| 0 EV | 8.48 | 7.38 | 7.59 | 6.56 |
| +1 EV | 11.14 | 9.55 | 7.98 | 7.18 |
| +2 EV | 18.52 | 17.09 | 14.87 | 15.08 |

A fixed light improves six scenes for each renderer at metered exposure. The ordering survives the coarser grid (7.60 vs 6.74). Full neutral correction at the enlarger gives 10.70 for R6. On the 333 chart patches without spatial effects, one-light gives 23.05 for v5 and 22.50 for R6. These are exploratory settings selected after viewing the main results. The renderer retains the same 40% default so the two negatives can be compared under the same standard conditions.

In the skyline pair, R6 at standard timing is about 21 L* units darker than the scan at the median location. Fixed printer balance alone barely changes this. Adding two stops at the film with standard timing moves the bias to +4.62 L* and brings ΔE00 from 21.18 to 16.26. The combined +2 EV and fixed printer version reaches 13.25 on this scene while making the overall score much worse. This separates some of the effects of metering, balance and missing highlight information. It gives no reliable way to infer the original film exposure for another photograph.

### What the camera can tell us

The input test uses 963 measured reflectances under 43 illuminants. For each surface, compare direct spectral exposure with a photo reduced to three RGB channels and then reconstructed, holding the print light fixed. We use the 24 BabelColor averages in Colour, 302 plants, 167 animals and 63 stones from [Gutiérrez et al.](https://doi.org/10.6084/m9.figshare.25705380.v4), 307 [Japanese materials](https://zenodo.org/records/5217752) and 100 [NIST skin spectra](https://www.nist.gov/publications/reference-data-set-human-skin-reflectance). The illumination bank has six standard or ideal lights, eight [LICA measurements](https://guaix.fis.ucm.es/lamps_spectra) and 29 [Brendel LED measurements](https://zenodo.org/records/4051012). We hold reflectances constant beyond the available wavelengths and assume zero energy for the last LED set above 700 nm.

With an ideal daylight receiver, specifying the correct lamp changes median print ΔE00 from 2.72 to 2.16 under tungsten, 2.85 to 2.86 under D65, 9.35 to 1.11 under FL11, 8.32 to 1.28 under the LICA street LED and 8.64 to 1.04 under high-pressure sodium. These results isolate information lost by RGB encoding. They do not compare a photo to real film.

The second test uses [estimated spectral sensitivities from Solomatov and Akkaynak](https://color-lab-eilat.github.io/Spectral-sensitivity-estimation-web/) and hypothetical daylight matrices constrained on analytic reflectances. Under the street LED the X2D estimate gives 7.47 with the standard input, 3.88 with the known lamp and 3.26 with an additional exact neutral sample. The Q1 estimate gives 8.16, 3.27 and 2.90. Some daylight and ceramic metal-halide combinations get worse. These curves are estimates of camera models. Neither they nor the hypothetical matrices are used to develop user RAWs.

The optional [sensor treatment](tungsten/sensor.py) estimates read and shot noise in the original Bayer values. It separates common and color variation at four scales and protects sensor sites above 97% of white. Only the in-memory RAW buffer changes. Real texture can be lost along with speckle. The [grain window](tungsten/grain_window.py) re-develops the same exposure with grain disabled to show the detail and noise already present. Its fine color measurement is RMS in the two Lab opponent channels after subtracting a 25 µm Gaussian local average.

## Reproduce the checks

For the extra measurements, download the pinned evaluation files only if you intend to use them. See [prepare.py](tungsten/prepare.py) for every source, URL and expected hash. These commands target the separate environment above.

```bash
"$py" -m research.tungsten.prepare --fetch --audit --scans
"$py" -m unittest discover -s tests -p test_tungsten.py
"$py" -m research.tungsten.plots
"$py" -m research.tungsten.design
"$py" -m research.tungsten.measure --clusters --grain --crossover --side 800
"$py" -m research.tungsten.light_check --sensors
"$py" -m research.tungsten.scans
"$py" -m research.tungsten.halo_check --coupled
"$py" -m research.tungsten.ray_check
```

The additional grain check credits [Arandomphotographer’s gate](https://commons.wikimedia.org/wiki/File:Paleis_Noordeinde_Gate.jpg) (CC BY 4.0), [incidencematrix’s market](https://commons.wikimedia.org/wiki/File:Intrigue_at_the_Terminal_Market_-_Flickr_-_incidencematrix.jpg) and Lisérgico’s [pair](https://commons.wikimedia.org/wiki/File:-i---i-_%2846770612764%29.jpg) and [Cobi](https://commons.wikimedia.org/wiki/File:Cobi_mascota_barcelona_92.jpg) (CC BY 2.0), and Tom Page’s [station](https://commons.wikimedia.org/wiki/File:Canary_Wharf_tube_station_2026-05-14.jpg), [Chance Street](https://commons.wikimedia.org/wiki/File:2-4_Chance_Street_2026-05-21.jpg), [Buxton](https://commons.wikimedia.org/wiki/File:The_Buxton_42_Osborn_Street_2026-05-21.jpg) and [St Leonard’s](https://commons.wikimedia.org/wiki/File:St_Leonard%27s_Church,_Shoreditch_2026-05-21.jpg) (CC BY-SA 4.0). These are analytic checks on locally downloaded images. Three supplementary digital scenes used for visual review were [LaurentFromSF’s cityscape](https://discuss.pixls.us/t/nightly-cityscape/61360), [thumper’s pizzeria](https://discuss.pixls.us/t/pizzeria-neon-sign/55901) and [Martin Cizmar’s Prague street](https://discuss.pixls.us/t/prague-street-at-night/40825). Their local film renderings and crops retain [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

For the CS-413 checks, use local originals from the linked dataset. In `.work/research`, name the TIFF whose suffix is `-08-9.TIF` as `film8.tif` and so on, indexing from zero. Name digital file `P1480492.RW2` as `raw23.rw2` (subtract 469 from the last three digits). The source hashes and exposure selections live in [paired.py](tungsten/paired.py), [locations.py](tungsten/locations.py), [step_check.py](tungsten/step_check.py) and [texture_check.py](tungsten/texture_check.py). In addition to the independent environment, the location study needs `scikit-image==0.26.0`. You can run these with the isolated interpreter by dropping `--released` and `--viewer`. For the released control use the normal Film Computer environment with its original profile data.

```bash
source env.sh
"$PY" -m research.tungsten.paired .work/research --released
"$PY" -m research.tungsten.paired .work/research --released --one-light
"$PY" -m research.tungsten.paired .work/research --released --optics
"$PY" -m research.tungsten.locations .work/research --released --viewer output/film-check
"$PY" -m research.tungsten.locations .work/research --released --brackets
"$PY" -m research.tungsten.halo_check --folder .work/research --released --coupled
"$PY" -m research.tungsten.halo_check --folder .work/research --released --coupled --veil .05
"$PY" -m research.tungsten.texture_check .work/research --released
"$PY" -m research.tungsten.step_check .work/research --released
```

### Local proof pages

To compare a personal RAW under the same conditions, render at native size. R7 reuses the archived R6 dyes. R8 develops a new negative from the same RAW. The viewer verifies the archive, input identity, lens comparison, finish settings, version and TIFF hashes. Keep the generated folders together. Each page works from disk.

```bash
raw=/path/to/photo.dng
"$PY" -m research.tungsten.released "$raw" output/control/base
"$py" -m research.tungsten develop "$raw" output/test/ideal --archive
"$py" -m research.tungsten print output/test/ideal.json output/test/print --enlarger 8x
"$py" -m research.tungsten develop "$raw" output/test/coupled --revision 8
"$py" -m research.tungsten print output/test/ideal.json output/test/one --timing 0
```

Choose a detail window in decoded image coordinates and save the following shape as a private `.work/views.json`. Each rectangle is x, y, width, height.

```json
[
  {
    "id": "night", "camera": "RAW", "name": "Night scene", "raw": "/path/to/photo.dng",
    "note": "Inspect the bright edge at 1:1.",
    "views": [["Light", [128, 128, 640, 480]]],
    "proofs": {"v5": "control/base", "r6": "test/ideal", "r7": "test/print", "r8": "test/coupled", "fixed": "test/one"}
  }
]
```

```bash
"$py" -m research.tungsten.gallery output/comparison .work/views.json --frames
"$py" -m research.tungsten.contributors "$raw" --revision 8 --box 128 128 640 480
```

Open `output/comparison/index.html`. The full frames are 2400-pixel JPEG previews. The native windows are lossless 16-bit PNGs. Choose **Film reflections** in a detail window to compare the R8 print with an R8 calculation that keeps the light local. Exposure, grain seed and print conditions stay fixed. The optional `raw` field supplies the matching source for this calculation. Its path stays out of the generated page. The source audit is a separate numerical check and never changes the print.

Earlier diagnostics are available separately. To reproduce the old R6 sensitivity test with hypothetical brighter lights, run `"$py" -m research.tungsten.highlights "$raw" output/glow/night --box 128 128 640 480`. Use a separate local captions file like `[{"id":"night","name":"Night scene","views":["Light"]}]` and run `"$py" -m research.tungsten.gallery output/glow .work/captions.json`. Pass `--earlier` with a neighboring R3 halo directory for the earlier backing. A separate sensor comparison uses the same frame schema with `v5`, `r6` and a `clean` proof made with `--sensor-noise`, plus a local `raw` path for the grain-free input comparison.

### Preservation

The research version hashes are separate from all released stock hashes. Before a future revision, save its inputs and predecessor, register the candidate, and append a new entry using `"$PY" -m research.tungsten.log --revision N --note "…"` in the configured [private visual log](../README.md#private-visual-log). This captures the pinned, camera-balanced image under the 4050 K fallback print light and compares it with the baseline, last accepted stock and earlier independent candidates. Never put private inputs or proofs in Git. To reproduce a previous candidate use its recorded revision and pinned source tree. Keep [photographic validation](Physical-validation.md) and Adaptive detail preservation under [Nice to have](../Film-Computer-Strategy.md#nice-to-have).
