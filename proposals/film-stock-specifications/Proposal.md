# Film Computer · A portable film stock

**Architecture proposal for independent review · 27 December 2026 · Draft 01**

First material · Ektachrome E100 · Color reversal · Daylight · ISO 100 · Fixed E-6 response

**Can someone develop a photograph with our stock using an engine they wrote themselves? Can a second person view the resulting slide years later with neither that stock nor that engine?**

We propose publishing the rules, the material and the test results together. Film Computer supplies reference values for synthetic inputs. Later, authors could program how a material responds to light. Every developed photograph must remain readable without executing its maker’s code.

**Recommendation.** Keep Slide 1 stable. Try a small manifest around the existing files. Test programmability and Blood separately before committing to either. Review these five choices independently.

## One pixel explains the boundary

Give E100 a neutral 18% gray pixel at 0 EV compensation. Use no filter, color correction or spatial effects. Develop once. Close the source and remove the stock. Reopen the transparency.

| Measurement | Result from the saved pixel |
| --- | --- |
| Stored cyan, magenta and yellow amounts | 0.573169 · 0.592679 · 0.587401 |
| Transmission at 550 nm | 11.54% |
| Lightbox, bare D50 lamp as white | 14.20% relative luminance |
| Lab Scan, clear film as white | 18.00% relative luminance |

Changing white changes the image on screen. Every stored dye value stays fixed. The [two-pixel example](Gray-Red.fcslide) adds a red patch to catch errors a neutral pixel can hide.

## 1 · Keep the rules independent of the implementation

**Existing baseline.** [Slide 1](https://github.com/iamduo/fc/tree/a8a73c9a8d013ab73e378c97603ba48e6d578fc0/spec/v1) is four chapters and two JSON files. It defines one family of three-dye transparencies. The first stock is an adaptation of Andrea Volpato’s Spektrafilm 0.3.3 E100 profile. The [adaptation notes](Slide-1/CHANGELOG.txt) and original license notices travel with the data. Physical validation remains deferred.

| Owner | What it determines |
| --- | --- |
| Host application | Decode the source, choose white balance and metering, resolve manual controls, supply the whole frame or equivalent tiles. |
| Stock and process | Supply layer sensitivities, spatial constants, base and dye spectra. Bind the E-6 response curves and layer interactions to this stock revision. |
| Published model | Specify input units, exposure integration, interpolation, scattering, halation, development, seeded grain, numerical precision and viewing rules. |
| Engine | Execute the model. Choose CPU, GPU, lookup tables or another implementation. Measure each path against the same tests. |
| Developed slide and viewer | Preserve the dye field and optical data. A viewer calculates transmission and the chosen rendering without exposing or developing again. |

The host supplies metered scene-linear Rec.2020 or 81 relative spectral exposure samples from 380 to 780 nm. The RGB path fixes a D55 reconstruction because several spectra can produce the same RGB. Both paths meet at three layer exposures. D50 viewing is a separate step. The stock file bundles the input adapter and two viewing tables so an implementation needs no external color library.

**Proposal.** Keep Film Computer at a pinned revision as the reference. The published rules and named data govern an edition. When code and prose disagree, publish the smallest failing input, resolve the discrepancy in an explicit correction, and retain the old fixture and renderer for replay. A moving application default must never redefine a published stock.

## 2 · Give the stock, recipe and slide separate identities

| Artifact | What a recipient can do |
| --- | --- |
| `E100.json` | Develop new inputs using the named model and bound process. |
| `.film.json` | Replay an existing Film Computer edit with its original source, resolved settings and compatible rendering resources. |
| `.fcslide` | Read the finished transparency with its embedded base, dye spectra, two observer tables and three binary32 values per pixel. |
| Proposed `.film` | Distribute one stock release with its identifiers, exact data, attribution and tests. The filename is open for review. |

**Proposal.** Start with a plain directory and the [example manifest](Manifest.example.json). Its paths refer only to files within the package. Treat every member as data. Keep existing Slide 1 files byte-for-byte intact. Decide whether a dedicated archive adds enough value to warrant a new extension.

Bind each package release to a publisher, model, stock and process. Check the digests of the distributed stock and test bytes. Require the embedded IDs and revisions to agree with the manifest. Reject mismatches and unsupported models before development. A digest identifies bytes. Publisher trust is a separate decision.

- Repacking the same material changes only the package release.
- A formulation or default process change requires a new stock revision. A separately selected process carries its own identity and binds to that stock revision.
- Incompatible model rules require a new model ID. Recipes also pin the resolved renderer, actual controls, input interpretation and seed.

**Failure case.** Two [R17 app revisions](https://github.com/iamduo/fc/commit/528f0f800d882dd03b77b909f6a6dd0e95978dc0) share a label and research parent. Their bare-lens results agree. Through an 81C filter the correction matters. A legacy recipe must select its recorded behavior or report the missing version. A saved slide must still open using its embedded optics. Never select by label alone.

## 3 · Define what a developed slide preserves

For each sampled wavelength, a Slide 1 viewer can reconstruct

```text
density = base + cyan × dyeC + magenta × dyeM + yellow × dyeY
transmission = 10^(−density)
```

**Proposal.** Require the declared optical representation to survive exchange. Distinguish a native slide from an explicitly approximate viewing copy. The [R3–R9 research exporter](https://github.com/iamduo/fc/blob/dc9a2951d1058f6cfff4fab0e1f59cf9717a4590/research/e100/portable.py#L1-L68) fits 401-band masters into three dyes at 81 bands under D50. Two matching views can hide spectral differences. Keep the master, identify the conversion and disclose its residuals. If no faithful representation or explicitly accepted conversion exists, refuse the export.

**A conflict to resolve.** Slide 1 uses one model ID in both the stock and the file. A new development rule could still produce exactly three conventional dyes. We propose separating the development model ID from the optical file version in a future edition. Until then, reject unsupported IDs and keep the existing header closed. A fourth independent dye would require a richer representation. Negatives, print materials and adjustable chemistry are separate future decisions.

## 4 · Test programmable behavior with one small rule

**Experiment only.** A portable E100 executable would run the fixed model. A programmable stock would let its author introduce a new photographic rule. Stock Lab could eventually expose the same rule visually.

Try a fictional reversal stock whose cyan response depends on the difference between the green and blue layer exposures. In [Model §3](Slide-1/Model.md), let `h` be the three log exposures and `u` the corrected curve inputs. Immediately before interpolation apply

```text
u_red ← u_red + 0.10 × clamp(h_green − h_blue, 0, 1)
```

For `h = (0, 0.5, −0.5)` the red curve input shifts by +0.10 log units. Swap green and blue and it shifts by zero. Both inputs have the same red exposure and mean, so the current fixed interaction gives the same red input before this rule. Gray stays unchanged. This is an invented behavior, outside E100 revision 1.

**Proposed limit.** Begin with a bounded expression over three inputs, with fixed operations, order, units and precision. The engine retains spatial sampling, randomness, output checks and the file writer. A new rule needs a distinct model identity and its own tests. Missing support must stop development. The rule never runs when viewing the slide. If time or temperature matters, the author must declare its units and missing-input policy and the recipe must retain the value.

One new built-in term with a tunable coefficient could implement this rule. Compare that option with a small expression language and a general executable module. Require a second useful behavior that defeats the simpler design before standardizing a language.

## 5 · Evaluate Blood as an optional implementation

**Proposed experiment.** Start with the two direct spectra and 23 point cases in [Anomaly’s Blood](https://github.com/anomalyco/blood). Compile to WebAssembly for an offline host and compare with JavaScript. If that passes, add spatial processing. Full conformance also requires the six spatial charts and file exchange. Test native Apple libraries separately. Blood documents [these targets](https://github.com/anomalyco/blood/blob/dev/docs/targets.md) and [foreign interfaces](https://github.com/anomalyco/blood/blob/dev/docs/guide/ffi.md). The language is pre-alpha. Pin the compiler, source and build settings. No Blood port or performance result is claimed here.

Compare a shared engine loading many JSON stocks with one self-contained module per stock. Measure total download for one and ten stocks, cold start, peak memory, render time and error. Keep the plain stock readable in either distribution. The first trial uses a trusted local build. For a runnable distribution, bind the module digest and interface version to the stock revision and require identical test results within tolerance. Defer third-party execution until the team specifies allowed inputs, memory and work limits, cancellation, isolation, module identity and failure handling. Opening a package for inspection must execute nothing.

## Acceptance and stopping conditions

- **Reference agreement.** Match two direct spectra and all 29 cases. Maximum absolute error per component is 10⁻⁷ for points and 3 × 10⁻⁶ for charts and for transmission and both views after reopening. Compare all six stages. Reject extra, missing or nonfinite answers.
- **Exchange.** Repeat development with the same seed, compare every stored dye to its once-rounded binary32 value, reopen without the stock, switch views and verify the saved bytes are unchanged. Reject malformed or unsupported files.
- **Independence.** Give an independent implementer only the rules and data. Test their engine on additional undisclosed inputs. Report its worst error. A passing suite establishes agreement only on the tested cases.
- **Product adoption.** Require Mac and iPad parity for editing, full-size export, earlier recipes and missing versions. Keep v3 Lightbox as the current app default. Leave the experiment outside the apps if it changes old edits or cannot show a benefit over the simpler implementation.

## Return an independent decision

For each numbered choice give **accept, revise or reject**, cite the specific rule or example, and propose the smallest correction. Identify one ambiguity that lets two careful developers produce different slides, one test that exposes it, and the strongest simpler architecture. Finish with what to freeze now, what to prototype next and what evidence would change your mind.

[Evidence, file provenance and reproduction steps](Evidence.md) · [Review instructions](START-HERE.md)
