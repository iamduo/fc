# Film Computer

**Master product and research strategy** · Edition 1.1 · 15 December 2026

Give photographers a finished interpretation of an existing still in one step. Preserve the chosen film's character and the light they remember. Make every automatic decision visible, reversible and easy to refine.

| Negative on paper | Direct reversal | Original positive |
|---|---|---|
| ![Lamplit portrait](results/study/p02/D.jpg) | ![Rain at night](results/study/p05/reversal.jpg) | ![Perito Moreno](results/study/p27/original.jpg) |

*Development proofs from [DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178), [ilia3101](https://discuss.pixls.us/t/colourful-night-shot-with-reflections/27416) and [Cristian Marquezi](https://discuss.pixls.us/t/patagonia-argentina-perito-moreno/59181). Film Computer renders, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).*

### Our goal is to set the state of the art in all three pillars

| Pillar | What we aim to lead | Evidence that would convince us |
|---|---|---|
| [Material science](#material-science) | Characterize real materials and invent distinctive new ones. | Predict unseen physical samples better than strong alternatives. Demonstrate repeatable preference and identity for original materials. |
| [Film rendering](#film-rendering) | Make light, color and texture respond convincingly to photographic controls at interactive speed. | Win controlled visual comparisons across settings while preserving detail, preview fidelity and replay. |
| [Photographic intelligence](#photographic-intelligence) | Deliver more first-pass keepers while protecting deliberate choices. | Improve acceptance and delivery time on unseen shoots, with fewer costly mistakes at comparable automation. |

**Decision for the next cycle.** Advance all three in parallel. Prioritize an independently characterized material, reliable previews under difficult light and a better decision about when to leave a photograph alone. Keep the reference renderer and the human review open throughout.

**Status.** We have a working Mac research darkroom. Leadership remains unproven in all three pillars. Each must earn its claim independently.

[Product](#the-photograph-we-want) · [Architecture](#how-the-parts-work-together) · [Validation](#how-we-will-judge-leadership) · [Rights](#production-rights-and-trust) · [Roadmap](#parallel-roadmap) · [Stock priorities](#film-stock-priorities) · [Rollback](#stock-changes-and-rollback) · [Decisions](#decision-record)

## The photograph we want

A photographer opens a backlit portrait. A warm lamp lights the room, the eyes sit in shade and a white shirt catches the window light. The photographer wants to see the eyes, keep the weave of the shirt and remember the warmth of the room.

### What the photographer can do

Choose a negative and paper, a directly viewed slide or an original film. See a first interpretation, switch the Lab Tech off, compare alternatives and lock the balance. When the scene could be a silhouette, a deliberate choice to leave it dark must survive every stock change and export.

![Three exposure choices for a summer portrait and a backlit wedding](results/Test-strips.jpg)

*Manual trials made from [fwolny's summer portrait](https://discuss.pixls.us/t/summer-portrait/14077) and [Paolo Benvenuto's wedding photograph](https://discuss.pixls.us/t/wedding-group-with-a-light-background/43789). Film Computer renders, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).*

On the summer portrait, two extra stops reveal the face while pushing [20.1% of the preview near display white](results/desktop.json). That percentage describes a rendered image. It says nothing certain about lost sensor detail. Offer the choice before risking the sky.

**Product priority.** Start with still photographers who want a strong first print and control over the finish. Extend the same decisions across a shoot once individual edits are dependable. Live capture, camera controls, video and generative replacement of scene content stay outside scope.

## How the parts work together

Material science supplies a versioned description of a film and its finish. Rendering predicts the picture those materials will make. Intelligence tries a small set of edits through that renderer. The photographer has the final say.

### One photograph from import to replay

| Step | What passes to the next step |
|---|---|
| 1 · Scene | Decode the original, record its identity, color treatment, starting exposure and available latitude. Cache scene evidence separately from any stock. |
| 2 · Material | Select a film, process, viewing condition and applicable controls. A reusable material contains no subject mask or preferred exposure for this photo. |
| 3 · Trial prints | Keep the scene evidence fixed. Evaluate the chosen material with intent constraints and locked values. Return a proposed adjustment, decision and reason. |
| 4 · Resolved edit | Combine accepted adjustments with manual offsets. A lock pins the current total. A paper offset stays dormant on slides and returns when switching back. |
| 5 · Proof and export | Render a fast draft, then a full-size proof. Export from the original. Save the decision, settings, material and renderer identity, output size and grain seed beside the file. |

**Replay rule.** Reopening a saved edit must use its frozen decision. If required versions are unavailable, explain the incompatibility and offer a separate migration. An update must never silently reinterpret an old photograph. Test this with assistance on, off and abstaining.

### Three references answer different questions

- **Physical reference.** Measured negatives, prints and slides establish fidelity under a documented process. For original films, use an approved creative brief and reference set.
- **Computational reference.** The high-precision renderer defines what our equations predict and stays available permanently. Physical evidence can invalidate those equations.
- **Production renderer.** The fast implementation must reproduce the approved model across edits, sizes and hardware. Its agreement with the model is an engineering result.

[Current recipe implementation](filmcomputer/darkroom.py) · [Saved portrait recipe](results/sample/Portrait.png.film.json) · [Application guide](README.md)

## Material science

**Research question.** Can we predict how a particular film and finish will respond to a scene the model has never seen, including light sources that look identical to a digital camera?

### Where we stand

The negative path pairs Portra 400 with Portra Endura. Ektachrome 100, Provia 100F, Velvia 100 and Kodachrome 64 share D50 viewing and provisional spatial effects. Their individual [Spektrafilm profiles](https://github.com/andreavolpato/spektrafilm/blob/v0.3.3/README.md#introduction) include fitted quantities. [Kodak's Portra sheet](https://kodakprofessional.com/sites/default/files/2025-07/e4050.pdf#page=4) gives combined densities. Several combinations of dyes could explain them. Label inferred, measured and authored values separately.

### Build an independent characterization process

| Work | Deliverable and test |
|---|---|
| Define the reference | Record stock, batch, storage, exposure, chemistry, processing conditions, paper, lamp, filtration and viewing light. Give a scan its own scanner and inversion specification. |
| Measure repeatability | Make repeated neutral wedges, single-color and mixed-color exposures, uniform patches, bright edges and textured scenes. Measure spectral transmission or reflection, density, edge response and noise. Reserve an entire batch and lab run. |
| Fit the layers | Start with cleared sensitivity and density data. Estimate base absorption, dye spectra and characteristic curves. Add masking, interlayer inhibition and sublayers only when they reduce unseen error. Retain alternative fits and their uncertainty. |
| Separate the errors | Predict layer and print responses first from measured spectra, then from matched camera RGB. Compare the two to distinguish material error from light reconstruction and camera error. Measure the viewing or scan step separately. |

**First acquisition.** Confirm the exact paper, chemistry and viewing equipment are obtainable before naming a physical target. If Endura cannot be sourced reliably, document a new film and paper pair and keep the old simulation as a comparison. Never silently substitute a finish.

Every material version should carry its source measurements, units, fitting procedure, parameter bounds, uncertainty, rights record and valid exposure range. A new fit receives a new version so earlier prints remain reproducible.

[Matched negative and print study](https://library.imaging.org/admin/apis/public/api/ist/website/downloadArticle/archiving/22/1/33) · [Material measurements](research/Materials.md) · [Numerical checks](research/material-checks.json)

## Material fidelity and original films

**Two different claims require two different experiments.** A faithful stock must predict measurements. An original material must have a recognizable character that photographers choose to use again.

### Named materials

The current chart checks found red, green and blue density errors of **0.019, 0.049 and 0.052** on the negative and **0.018, 0.017 and 0.015** on paper, expressed as root mean square error. These are [comparisons with digitized plots](research/Materials.md), potentially from the same underlying charts. They do not establish fidelity to an independently developed roll.

Measure neutral and color patches across a proposed ±3 stop bracket under daylight, tungsten, mixed and narrow-band sources. Compare a simple fit to cleared curves, our new model and the current research profiles through the same renderer. Use [Jan Lohse's model](https://github.com/JanLohse/spectral_film_lut) as a further reference where stock and finish match. Hold back batches, illuminants and subjects during fitting.

**Advance a named material** when the lower confidence bound on its reduction in held-out print or slide color error exceeds a practical margin set from measurement repeatability. Require no material regression in spectral density, exposure response, edge contrast, grain statistics or hard lighting. If the measurements cannot distinguish fits, keep the simpler fit and narrow the claim.

### Original materials

[Original 01](filmcomputer/material.py) is an authored positive with cool shadows, warmer highlights and a broad shoulder. It runs independently of the external stock profiles. Its appearance is an initial creative hypothesis.

Give a designer controls for shadow separation, highlight color, crossover, texture and format. Translate them into smooth, constrained sensitivities and dye responses. Stress every candidate across exposure and light spectra. Reject hue breaks, unintended reversals of neutral brightness and unstable behavior when the input barely changes.

**Advance an original film** when photographers can recognize it on unseen scenes above chance and prefer it again in a delayed blind comparison against a tuned digital look and a strong commercial alternative. Test matched middle gray and native defaults separately. Archive the brief, intended exceptions, approved examples and rejected cases with each version.

## Film rendering

**Research question.** Can a photographer change film exposure, printing light or format and get a convincing, predictable result from the first preview to the final print?

### What the current renderer does

| Stage | Implementation and next test |
|---|---|
| Input | Decode RAW to linear Rec.2020 with camera white balance and one exposure anchor. The 16-bit decoder can constrain highlights. Measure clipping, noise and white balance by camera. Test rendered JPEG and HEIC separately with limited latitude. |
| Exposure | Estimate plausible spectra at 81 wavelengths from 380 to 780 nm. Precompute layer responses across chromaticity for efficient evaluation. RGB cannot uniquely recover a spectrum. Test calibrated camera sensitivities against the current observer model. |
| Development | Scatter and halation act before density formation. Curves map exposure into layer densities. Spatial inhibition and seeded granularity act before viewing or printing. Scale effects to the virtual film gate in millimeters and the layer structure in micrometers. |
| Finish | For the negative, transmit a filtered 3,200 K enlarger light through dye densities, expose and develop the paper, then view it under D50. View slides and original positives directly. The neutral control has its own display shoulder. |
| Delivery | Compress out-of-gamut color and encode once for 16-bit sRGB desktop output. Add P3 and HDR only with explicit viewing targets, gain-map handling and independent proof tests. Linearizing a finished SDR file cannot restore clipped highlights. |

### Keep photographic controls meaningful

Changing film exposure moves tones along nonlinear curves. Increasing paper exposure darkens the print. Even when paper exposure restores middle gray, shadow and highlight separation can change. Compare compensated brackets and uncompensated prints. Do not assume every increase in film exposure brightens the finished face.

Keep a float32 or higher reference with double-precision spectral sums. The [accelerated path](filmcomputer/fast.py) uses a 33³ grid for negative-to-paper exposure and a 49³ grid for viewing. Filtration updates the printing table. Exposure, development, texture and the finish stay separately adjustable. A future GPU implementation must pass the same tests.

[Reference equations](filmcomputer/material.py) · [Spatial model](filmcomputer/optics.py) · [Reconstruction limits](https://openaccess.thecvf.com/content_CVPRW_2020/papers/w31/Lin_Physically_Plausible_Spectral_Reconstruction_From_RGB_Images_CVPRW_2020_paper.pdf#page=3)

## Rendering benchmarks

The clearest technical opportunity is difficult light. In the [24-patch simulation](research/Materials.md), the negative print's 95th-percentile color error rose from **4.38** under D55 to **16.47** under one synthetic stress light when RGB reconstruction replaced known spectra. This isolates ambiguity within the model. Improving interpolation alone cannot solve it.

### What the prototype has demonstrated

| Test on the development Mac | Observation | Decision |
|---|---|---|
| [48 same-size comparisons](research/fast-checks.json) | Worst image p95 ΔE00 was 0.076 across four materials. | Retain the compiled path. Expand to native size, saturated edges, control extremes and multiple devices. |
| [26 MP portrait](results/parity.json) | Draft p95 ΔE00 was 4.25 against a resized export. Settled proof was 0.019. A native crop matched exactly. | Label drafts. Judge color and texture after the full-resolution refresh. Verify the actual displayed result. |
| [45.75 MP negative](research/fast-native.json) | Warm rendering took 0.95 s accelerated and 36.54 s reference. | Include decode and writing in delivery time. The [fresh RAW to TIFF](results/desktop.json) took 3.98 s. |
| [11 slider changes](results/desktop.json) | Median worker response was 23.5 ms. Window drawing was excluded. | Measure touch or pointer to visible result, cold open, memory and sustained export separately. |

ΔE00 is CIEDE2000 color difference. A p95 value covers 95% of sampled pixels or patches. Inspect spatial defects separately because a small face or a bright edge can disappear in a frame-wide statistic.

### Proposed engineering targets

On named hardware, require p95 visible slider latency at or below 100 ms, a settled preview within 1 s with the original in memory and a 45 MP fast TIFF within 2 s including decode and writing. Require settled p95 ΔE00 below 1 per image in SDR, no visible seams or grain-scale shifts, and exact same-backend reference crops and replay under pinned conditions. Record peak memory and repeat under load.

**Leadership test.** On the same inputs and controls, compare the complete reference, accelerated model, a fitted log-shaped 3D LUT and a calibrated positive renderer with matched optics. Include exposure and filtration sweeps. Keep extra complexity only for demonstrated fidelity, visual preference or control at a competitive cost.

## Photographic intelligence

**Research question.** Can the computer select a better finished print while recognizing when the lighting, color or darkness is intentional?

### How the Lab Tech works today

1. **Read the scene once.** Cache exposure percentiles, texture, bright and dark regions, possible subjects, neutral areas and disagreement between color estimates. An explicit subject takes precedence. With contradictory lighting evidence, freeze color correction.
2. **Protect intent before solving.** Preserve and Silhouette hold all automatic controls. Low key and High key restrict movement. Locks take priority. Underexposure and a deliberate silhouette can produce similar statistics.
3. **Try the selected material.** Include the unchanged print. Search a coarse grid, then refine the strongest candidate with bounded numerical optimization. Score subject visibility and separation, highlight and shadow detail, partial color balance and adjustment size. Avoid a universal skin brightness target.
4. **Challenge the recommendation.** Re-evaluate eligible film edits under two alternative spectra. When they change the recommended controls substantially, try a safer solution or abstain. Test whether printing alone achieves the same placement. Preserve bold colors in the final pixels.
5. **Explain the result.** Apply a sufficiently helpful edit, hold a satisfactory or protected result, or abstain when evidence is weak. Hold and abstention both contribute zero automatic adjustment. Manual changes remain available in all three cases.

### Current authority

| Material | Maximum automatic film adjustment | Paper adjustment |
|---|---|---|
| Negative on paper | ±1.00 EV | ±0.46 EV |
| Reversal | ±0.72 EV | Unavailable |
| Neutral or original | ±1.00 EV | Unavailable |

Warmth and tint have ceilings of ±0.12 and ±0.09 equivalent stops when color evidence supports a correction. Rendered sources have tighter limits. The assistant cannot alter material curves, grain, sharpening or individual pixels. A marked subject influences the global decision.

**Current limitation.** This is a deterministic solver with scene analysis and face detection. It has no proprietary model trained on expert decisions. Its confidence indicators need calibration against actual mistakes.

[Decision logic](filmcomputer/assistant.py) · [Scene evidence](filmcomputer/scene.py) · [Bounds and diagnostics](research/Intelligence.md)

## Learning from photographers

**Start with the mistakes that matter.** A missed subject, an altered silhouette and an unnecessary cooling of warm light require different remedies. Record which failed before changing the model.

### What we learned from 60 RAWs

In the [development study](results/Results.md), the negative assistant changed **27** images, held **12** and abstained on **21**. Its median search took 14.2 ms after analysis. Relative to the full system, shared metering changed 29 decisions, removing face evidence changed 18 and a single spectral assumption changed six. No photographer has rated those changes in this study.

Grid-only and gradient-only searches changed 27 and five decisions respectively. The gradient-only alternative took 8.4 ms and intervened on the same number of frames. Keep it as a serious lower-cost challenger. In [24 exposure perturbations of ±0.10 EV](results/stability.json), one intervention switched status. The largest film-setting change was 0.047 EV.

### Sequence the research

| Question | Next experiment | Condition for adoption |
|---|---|---|
| Can we locate the right subject? | Annotate varied complexions, poses, scales, occlusions and scenes with no faces. Compare automatic, user-marked and scene-only decisions across proxy sizes. | Fewer severe misses and false lifts across groups. Measure both detection error and harm to the final print. |
| Can we learn intent? | With permission, collect before and after settings, explicit no-change choices and reasons for rejection. Compare a learned candidate ranker with the fixed objective. | Improve delayed acceptance at matched intervention rates. Keep all bounds, locks and the unchanged candidate. |
| Can one shoot feel coherent? | Group by lighting. Share a tentative balance, preserve per-frame exceptions and detect scene changes. Test repeated subjects within a lighting group. | Reduce unwanted variation and total review time while preserving genuine lighting changes. |
| Can we learn personal taste? | Offer optional preferences learned from corrections. Compare a fresh profile and a personalized profile on separate shoots. | Improve that photographer's results. Provide inspection, reset, deletion and an unchanged default. |

**Later experiment.** If expert prints repeatedly outperform all global alternatives, test explicit, editable local dodging and burning. Compare against user-selected test strips and inspect halos, skin and texture. It requires a separate product decision before gaining automatic authority.

## A fair comparison

Hold the source, crop, output, applicable manual settings and starting exposure fixed. Separate what the material contributes from what the assistant contributes. The four views below use the same development RAW.

| A · Neutral | B · Negative and paper |
|---|---|
| ![Neutral manual](results/study/p02/A.jpg) | ![Film manual](results/study/p02/B.jpg) |
| **C · Assisted neutral** | **D · Assisted negative and paper** |
| ![Neutral assisted](results/study/p02/C.jpg) | ![Film assisted](results/study/p02/D.jpg) |

*Lamplit portrait by [DanielLikesDT](https://discuss.pixls.us/t/playing-with-different-light-colors/48178). Film Computer study renders, [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).*

**B against A** isolates the film with assistance off. **C against A** tests editing on neutral. **D against B** tests editing through film. Compare those last two gains to learn whether assistance helps more with the material active. Test stock awareness separately by applying a shared recommendation through the same negative.

**Regression case.** The [960-pixel study](results/diagnostics.json) localized a face in this portrait. The [saved 1,440-pixel analysis](results/sample/Portrait.png.film.json) fell back to scene evidence. The resulting edits differ. Freeze the detector and analysis size in each experiment. Verify replay separately from rerunning analysis.

## What we must beat

Select the strongest comparable alternative in each category on a development set. Freeze versions, settings, tuning budgets and primary challengers before opening the independent test set. Recheck the field before every major evaluation. These are proposed comparisons. No head-to-head win is recorded.

| Claim under test | Challengers | Fair comparison |
|---|---|---|
| Material fidelity | Measured samples, a direct fit to datasheets, [Spektrafilm](https://github.com/andreavolpato/spektrafilm/blob/v0.3.3/README.md) profiles and independently fitted alternatives. | Same material, process, paper or slide viewing condition. Compare only supported combinations. Raw published curves can serve as a lower baseline. |
| Rendering quality | Our fitted LUT and positive model, [darktable](https://docs.darktable.org/usermanual/5.8/en/module-reference/processing-modules/spektrafilm/), [vkdt](https://jo.dreggn.org/vkdt/src/pipe/modules/filmsim/readme.html), [SpektraLab](https://spektralab.app/user_guide/) and [Dehancer Photo](https://www.dehancer.com/shop/pslr/film). | One input transform and common finish where possible. Match 18% gray for the controlled test. Test native defaults separately. Include [Filmbox Pro](https://videovillage.com/filmbox/technical_faq) for compatible color and texture comparisons. |
| Automatic development | As shot, protected statistical metering, stock-blind corrections, [Lightroom Auto](https://helpx.adobe.com/ca/lightroom/desktop/edit-photos/edit-photos.html) and an expert operator. | Within our engine, hold the stock fixed. Compare products at final output when their controls differ. Record default and expert-tuned runs separately. |
| Personal and shoot editing | Single-frame decisions, lighting-group statistics, [Imagen](https://support.imagen-ai.com/hc/en-us/articles/6069711141009-What-is-a-Personal-AI-Profile) and [Aftershoot](https://aftershoot.com/blog/maintain-editing-consistency/). | Compare whole galleries from unseen shoots. Match access to prior edits and setup time. Score unfamiliar photographers separately from returning users. |

### Research challengers

Test whether a model predicting editable controls, as explored in [ATune](https://arxiv.org/abs/2611.16236), can improve candidate selection. Compare local photometric approaches such as [InstantRetouch](https://openimaginglab.github.io/InstantRetouch/) only when studying local editing. Record inaccessible or incompatible tools as untested.

**Full product question.** After seeing a whole shoot and returning later, which delivered set would the photographer keep, how much work did it require and which moments lost their intended character?

## How we will judge leadership

A claim must name the task, material, input types, output target, hardware, competitors, date and uncertainty. Each pillar earns its own conclusion. An overall claim also requires a win for the complete workflow.

### Evidence in order

- **Explore.** Keep the [12-photo Phase 0A study](phase0a/README.md) frozen. It uses an external simulator and tests whether people repeatedly prefer a changed print. Ballots remain outstanding. Its 12 cases overlap the 60 development RAWs. The entire set stays out of independent validation.
- **Validate.** Use pilot measurements of variation between reviewers and shoots to estimate sample size for the smallest worthwhile improvement. Budget provisionally for 300 to 500 new photos. Let power and the number of independent shoots determine the final design. Reserve separate lab batches.
- **Confirm.** Freeze the chosen system and repeat with fresh shoots, reviewers and material samples. Record intent before showing renders. Blind the labels, randomize order, allow ties and rejection, and recheck later. Counterbalance timed editing sessions to reduce memory effects.

### Proposed decision thresholds

| Outcome | Proposed rule before a leadership claim |
|---|---|
| Physical accuracy | Reduce median held-out patch ΔE00 against the best matched model beyond the margin set by repeat measurements. Check tail error, density curves and spatial fidelity independently. |
| Photographic preference | For rendering, original material and finished workflow separately, target at least 60% wins among decisive paired choices. Require a 95% lower bound above 50%, report all ties and rejects and verify the result on recheck. |
| Usable edits | Aim for 15 percentage points more frames delivered without corrective edits and 30% less median active editing time per delivered frame across shoots. Show positive gains with uncertainty bounds on both. Count holds and abstentions in the full denominator. |
| Harm | Require a 95% upper bound below 5% for severe failures across eligible frames and no excess versus the strongest baseline at matched intervention rates. Any silent override loss or changed original blocks release. |

These are research targets for preregistration. No 60-photo pass rule applies. If a comparison lacks power, report it as inconclusive. If an approach loses, retain the stronger alternative and record the failure.

## What counts as a trustworthy result

### Define outcomes before looking at results

**First-pass acceptance** is the fraction of eligible frames the photographer would deliver without exposure, color, tone or local correction after reviewing the set. Count a rejected frame as a failure. Record deliberate crop and composition changes separately.

**Effort** includes checking unchanged images, comparing recommendations, correcting mistakes and recovering from failed edits. Record total time per shoot, delivery rate and elapsed processing time as well as active time. A system cannot improve its score by discarding hard frames.

**Severe failure** includes destroying a deliberate silhouette, losing important fabric texture, imposing an implausible skin cast or introducing conspicuous artifacts. Record the protected detail before review. Use blinded independent adjudication for contested cases. Review every severe miss.

### Protect the comparison

| Risk | Required check |
|---|---|
| Data leakage | Split on photographer, shoot and near-duplicate group. For personalization, hold out entire future shoots from the same photographer. Keep development controls and evaluation files separate. |
| A misleading average | Report by camera, file type, complexion where consented, pose, lighting, format and output. Include LED, neon, night, fog, snow, deep shadow, mixed daylight and tungsten, bright textiles and changing-light sequences. Flag underpowered groups. |
| Too many easy abstentions | Plot [risk against coverage](https://proceedings.neurips.cc/paper/2017/hash/4a8423d5e91fda00bb7e46540e2b0cf1-Abstract.html). Report harm among adjusted frames and all eligible frames. Compare at matched coverage and at each product's default. |
| False statistical confidence | Estimate paired effects with reviewer and shoot clustering, and batch clustering for materials. Predeclare primary outcomes, multiple-comparison handling, tie rules, exclusions and stopping conditions. Report 95% intervals and the number of independent units. |

**Evidence package.** Archive versions, hashes, allowed inputs, settings, test code, output profiles, viewing conditions, anonymized ratings where permitted, failures and timing traces. Publish a reproducible summary without exposing private photographs.

## Production rights and trust

**Production direction.** Use independently created material profiles and implementation code. Default to permissive third-party licenses such as MIT, BSD, ISC and Apache 2.0. Keep other research resources isolated. Review platform terms separately. This is a sourcing policy and release checklist. Legal clearance remains open.

| Resource | Current use and production action |
|---|---|
| Named stock data | Both renderers read three external [Spektrafilm profiles](https://github.com/andreavolpato/spektrafilm/blob/v0.3.3/SPEKTRAFILM_LICENSE.txt) by Andrea Volpato under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Commercial use is permitted with conditions. Keep these files and tables encoding them in research. Measure independent replacements or obtain separately approved rights. |
| Simulation code | [Phase 0A](phase0a/render.py) imports the GPLv3 reference. The main renderer reads profile data and uses local equations. Review code provenance and any upstream licensing ambiguity before distribution. Keep research scripts out of release packages. |
| Calibration and color | Trace [Jan Lohse's MIT project](https://github.com/JanLohse/spectral_film_lut), [OwlMightyCh's CC BY data](https://github.com/OwlMightyCh/film-scan-calibration) and [Colour](https://github.com/colour-science/colour/blob/v0.4.7/LICENSE) down to each dataset. Check source measurements, standards and third-party exceptions separately. Retain notices and modification history. |
| RAW and platform | [rawpy](https://github.com/letmaik/rawpy) uses [LibRaw](https://www.libraw.org/about), available under LGPL 2.1 or CDDL 1.0. Evaluate a platform decoder or a cleared alternative against the same photos. Audit codecs, binaries, detection models and all transitive dependencies. |
| Photographs and learning | Preserve [individual photo credits](results/credits.json). Use separately cleared examples for distribution. Require specific rights and consent for learning from corrections, model training, transfers to third parties and public demonstrations. |

### What must survive packaging

Keep personal originals local by default. Separate research enrollment from normal use. Provide deletion and export for retained preferences. Maintain a per-asset register with source, version, hash, license, changes, permitted uses, attribution and review status.

Build on a clean machine without the sibling research environment. Remove restricted inputs and prove every shipping stock still renders, edits, reopens and exports. Quarantine any artifact with uncertain provenance. Requalify replacements for color and editing behavior before release.

## Parallel roadmap

Run the three workstreams together. The first shared milestone is a reproducible print with known material provenance, trustworthy previews and an explicable edit. Phase 0A voting can continue independently.

| Milestone | Material science | Film rendering | Photographic intelligence |
|---|---|---|---|
| 0 · Current evidence | Versioned external profiles, Original 01, chart and stress tests. Physical match open. | Reference and CPU approximation run locally. Native zoom and pan passed an offscreen window test. | 540 exploratory decisions on 60 RAWs. Independent acceptance and human ceiling open. |
| 1 · Establish baselines | Create the rights register. Freeze one obtainable negative and paper, one slide and one original brief. Measure repeats. | Freeze a common input, calibrated positive and fitted LUT baselines. Test the warm portrait, wedding and LED cases at native size. | Freeze the decision baseline. Compare subject detection by resolution. Collect consented intent, corrections and deliberate no-change examples. |
| 2 · Build challengers | Fit independent profiles and a constrained original. Hold out batches and lights. | Compare revised reconstruction, grain and spatial models. Profile decode, the displayed window and export. | Compare stock-specific edits, region evidence, solver, uncertainty and expert choices separately. Recheck finalists on native crops. |
| 3 · Independent study | Predict reserved samples. Test identity and delayed preference for original films. | Run blinded render comparisons and measure the quality versus time tradeoff on target machines. | Measure first-pass acceptance, severe harm, time and consistency across fresh shoots. Include the complete product. |
| 4 · Release decision | Ship only cleared, versioned materials with supported claims. | Pass packaging, color, detail, performance and replay checks. | Enable only decisions that improve real work safely. Retain manual control and abstention. |

### How to spend the next research cycle

**First priority.** Obtain the matched physical samples and independent judgments that software alone cannot supply. While those are pending, use the existing 60 cases to build challengers and detect regressions. Do not tune on the independent study.

**Defer** library expansion, additional display targets, learned personal styles and local edits until the relevant baseline survives its comparison. A useful manual workflow can ship independently of any leadership claim.

## Film stock priorities

**Decision · 15 December 2026.** Keep the current stocks at revision 1. Establish their character before expanding the library. The six priorities below guide the materials and rendering work within the three parallel research programs.

| Priority | What we will do |
|---|---|
| 1 · Stock character | Compare today's matched gray with an independently calibrated exposure and color balance for each stock. Keep matched comparisons available. Test how much character the shared gray anchor hides. |
| 2 · Physical validation | Start with Ektachrome E100. Record format, batch, processing and viewing conditions. Use separate measurements for 135 and 120 when making format-specific claims. Validate throughout the work. |
| 3 · Grain, diffusion and halation | Measure flat patches, edge contrast and bright edges separately. Fit scattering and chemical edge effects together to avoid counting the same sharpening twice. Preserve a fixed seed for comparisons. |
| 4 · Sensitivity and development | Distinguish the stock's rated speed, the photographer's exposure index and the lab's processing. Test exposure changes separately from measured push or pull curves. |
| 5 · Spectral filters | Check the current 81C transmission and exposure compensation first. Expand only with documented curves. Verify the assistant preserves intentional filtration. |
| 6 · Native detail | Preserve the option to render the film's color and tone with no added spatial effects. Today, set Grain, Diffusion and Halation to zero. Keep a calibrated physical rendering as the comparison. |

### Nice to have

**TODO · ADAPTIVE DETAIL PRESERVATION — DEFERRED**

Leave automatic estimates of source sharpness and camera-dependent diffusion out of the current cycle. Revisit only after we have reliable stock measurements and repeatable native and physical comparisons. Then test whether adapting to the lens, sensor and prior processing improves real prints without halos or invented detail.

[What stays when texture is off](#what-stays-when-texture-is-off) · [Stock changes and rollback](#stock-changes-and-rollback)

## What stays when texture is off

Consider a blue boat, its painted lettering in shade and a sunlit white sail. Turn off the Lab Tech, the 81C filter and all three spatial effects. Set the manual controls to zero. The slide still changes the relationship between the blue paint, the shadows and the sail.

| Stage or effect | What the photographer sees |
|---|---|
| Spectral sensitivity | The stock weights different wavelengths differently. The renderer estimates plausible light from RGB, so the same blue paint can change on a different stock. The original spectrum is unknown. |
| Layer exposure | Three overlapping records receive different amounts of that light. A stop more exposure doubles the input to each record before development. Each can be on a different part of its curve. |
| Density curves | On a slide, more exposure generally leaves less dye density, which transmits more light. The slope determines how strongly the lettering separates from the hull at a particular exposure. |
| Shadows and highlights | Dense shadows can merge toward black. A bright sail approaches clear film, leaving less separation between folds. No curve can restore a clipped fold in the source. |
| Dye absorption | The dyes absorb overlapping bands. Their combined density determines which light comes through. This shapes the hue and richness of a blue or a warm reflection. |
| Color with exposure | As exposure moves the records along their curves, the proportions of the dyes change. The paint can shift in hue or saturation as well as brightness. |
| Viewing the slide | The renderer sends simulated D50 light through the developed positive, adapts the clear support to display white and fits the result to sRGB. A color negative instead goes through an enlarger and paper. |

**Grain is independent.** With only Diffusion and Halation at zero, grain can still vary dye density from pixel to pixel. Diffusion at zero also disables our chemical edge effect. With all three off, each pixel depends only on its input color and the resolved edit. Film format then has no effect.

[Reference implementation](filmcomputer/material.py) · [Current measurements and limitations](research/Materials.md) · [Kodak E100 curves](https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=3)

## Stock changes and rollback

**Default decision.** Leave the existing revision in place if the evidence is inconclusive. A new model may be explored privately without changing the look of a saved photograph.

### Preserve the starting point

The [stock register](filmcomputer/stock_versions.json) identifies each revision and its evidence. New recipes record the revision alongside the reference hash. A separate export hash identifies the implementation. The private snapshot holds the renderer and external profiles. Preserve the Python environment alongside it. Keep original study records tied to the code that produced them.

### Earn a change

1. **State one hypothesis.** Name the stock, finish, predecessor, proposed change, expected visible effect and known uncertainty. Keep experimental renders separate from the default.
2. **Set the test first.** Define a practical margin from repeat measurements. Reserve a separate batch or lab run. Use matched exposures, viewing conditions and one processing variable at a time.
3. **Look for harm.** Compare the candidate with its predecessor on held-out references, skin, difficult light, highlights and fine edges. Check manual controls, recommendations, preview agreement and replay. For an authored film, use repeat blind preference and a written brief.
4. **Decide.** Promote a named stock when the gain clears the agreed margin with the confidence specified in [material fidelity](#material-fidelity-and-original-films) and the regression checks pass. Record a hold or rejection as well as a win.
5. **Publish reversibly.** Append a revision with the date, changes, evidence, limitations and file hashes. Verify the previous snapshot before switching defaults. Save the new snapshot. Revert a failed promotion in a new commit and retain both histories.

### First comparison

Start with E100 and Provia 100F. Compare fixed input, fixed exposure and the same viewer against the current gray match. Use independently measured reference exposures for the candidate. Keep grain, scatter, filter and automation off. Recheck the preferred result with the Lab Tech on before changing a default.

[Rollback instructions](README.md) · [Snapshot tool](research/stock_versions.py) · [Research plan](#first-research-cycle)

## First research cycle

Run three experiments against the same versioned set of photographs. Start with difficult portraits, deliberate silhouettes, textured whites and mixed sources. Keep the independent assessment sealed. Each experiment changes one part of the system.

### 1 · Can we predict a real print?

The material team documents one obtainable negative and paper combination. Make repeated exposure wedges, photograph a color target and a real scene, then measure both negatives and prints. Reserve an independent processing run. Fit the basic model and one candidate with additional dye or layer interactions.

**Deliver** a rights-cleared measurement register, a versioned profile and residuals by exposure, wavelength and patch. If repeatability is worse than the difference between models, fix measurement or processing variability first. If only combined densities are identifiable, publish the uncertainty and keep the simpler representation.

### 2 · Where is the visible rendering error?

The rendering team holds the material and edit fixed. Compare the current RGB reconstruction with a camera-calibrated candidate under measured light. Separately compare the reference, compiled path and simpler fitted baseline at native size. Include saturated gradients, grain spectra, bright-edge profiles and tiled crops.

**Deliver** matching proofs, error maps and a latency breakdown from file open to final write. If the fast path reproduces the reference but both miss the print, investigate material or input calibration. If the mismatch appears only in the preview, address downsampling, color management or spatial scaling.

### 3 · Can the assistant choose the better print?

The editing team gives experts the unchanged photo and identical candidate controls, including a paper-only adjustment. Compare their rechecked choices with the solver under scene-only, automatically detected and manually marked subjects. Keep the finish and grain seed fixed. Record both rejected edits and missed opportunities.

**Deliver** anonymized choices, correction times and a failure log. If experts repeatedly improve the result within the current controls, improve selection. If even the experts need a new control, test that capability separately. If no meaningful improvement survives recheck, favor holding the image.

## Decision record

This document governs product direction, research priorities and the evidence required for claims. The application guide describes what runs. Research notes explain the methods. Earlier proposals preserve the reasoning behind decisions.

### Decisions carried forward

| Decision | What would change it |
|---|---|
| Develop existing stills. Work on all three pillars in parallel. | A deliberate change of product scope. A request for faster editing alone does not introduce a camera requirement. |
| Keep one material interface, distinct physical finishes and a permanent reference. | If a simpler positive model wins for a given creative brief, use it for that material. Preserve the measured reference for evaluation. |
| Reuse scene evidence and meter through each stock. Preserve manual choices. | Default to shared or manual metering where it matches or beats the stock-specific proposal. Repeat the test when profiles change. |
| Keep the automatic edit bounded and inspectable. | Expand authority only after a separate controlled study shows a worthwhile gain without added harm. Every new control must remain editable. |
| Keep the production supply chain independently reviewable. | Document any approved licensing exception and its impact on distribution, updates and old recipes. |

### Where to verify the work

- **Intent and history.** [Design review](Film-Computer-Design-Review.md) and [second review request](Film-Computer-Author-Review-Request.md). The first prototype recommendations are historical.
- **Study design.** [Phase 0 protocol](Film-Computer-Phase-0.md), [frozen reviewer study](phase0a/README.md) and [development results](results/Results.md).
- **Implementation.** [Materials and rendering](research/Materials.md), [intelligent development](research/Intelligence.md), [operating guide and reproduction commands](README.md) and [integrity checks](research/verify.py).
- **Photographic evidence.** [Materials](results/Materials.jpg), [four-way comparisons](results/Prints.jpg), [test strips](results/Test-strips.jpg) and [full-size sample](results/sample/Portrait.png).

**Maintenance.** Edit the Markdown master first. When a milestone changes, record the date, decision, evidence, remaining uncertainty and next test. Regenerate the PDF reading copy. Keep frozen protocols and historical results intact.

*Edition 1.1 records the six stock priorities, the decision to defer Adaptive, the revision 1 baseline and the evidence required to change it. The next review will compare matched and independently calibrated slides.*
