# Film Computer · Request for a second architecture review

Could you revisit your original proposal with one scope correction and a higher bar for the result?

**The Film Computer develops existing still photographs.** Someone opens a photo, chooses a stock and gets a finished image they can refine, reopen and export. Please remove live capture, viewfinder timing and sensor control from the design. Keep the goal of state-of-the-art photographic rendering and one-tap development.

**Our proposed test of success** is whether photographers prefer the finished photographs in blind comparisons, keep more of them without corrective edits, and recognize the same stock across difficult lighting. We want both a strong default and the freedom to make a deliberate exposure or color decision.

**What would you build today if final image quality came first?** Start with that design before optimizing it for interactive editing. Propose one photographic capability that would be hard to reproduce with existing tools. Describe the image that would show it best, the mechanism behind it and where it could fail. Please challenge our assumptions, including the separation of scene analysis and film rendering.

## Changes we propose

1. **Analyze the original once.** Combine scene understanding with exposure and clipping statistics, the input profile and available metadata. Save the estimated illuminant, exposure recommendation and confidence separately from the reusable stock recipe and manual edits. Let the assistant abstain. Consider whether it should evaluate a few small trial prints through the chosen stock before recommending a balance. Compare this with a single global correction shared by all stocks. Preserve manual choices in either case.
2. **Define the finished photograph.** If the emulsion produces negative dye densities, specify how printing or scan inversion produces a positive image. For an original digital stock, a calibrated positive response is also viable. Identify where contrast, highlight roll-off, gamut mapping and display encoding happen. Explain what changes when we add one stop of film exposure and then restore midgray with print brightness.
3. **Reopen the rendering decision.** Compare direct spectral processing, a calibrated RGB and density model, and a spectral reference compiled into a faster approximation. A full-resolution still can take longer than an interactive preview. Pick the best approach on measured image quality, control and cost. Keep inference size, shader count, numeric precision and LUT use open to evidence.
4. **Make preview and export agree.** Reuse the resolved edit for both. Verify color, halation radius, grain and detail at matched sizes and at 100% zoom. Explain how you would handle RAW/DNG and, if supported, already-rendered JPEG or HEIC inputs.

## What would establish leadership?

[SpektraLab](https://spektralab.app/user_guide/) already documents per-photo metering and film and paper processing. [vkdt](https://jo.dreggn.org/vkdt/src/pipe/modules/filmsim/readme.html) implements spectral film simulation. [Lightroom Auto](https://helpx.adobe.com/lightroom/desktop/edit-photos/edit-photos.html) provides an assisted-editing comparison. Please identify any stronger current alternatives and challenge the following tests.

| Question | Proposed comparison |
|---|---|
| Does the film model improve the image? | Hold balance and output target fixed. Compare with a spectral renderer and a carefully fitted log-shaper 3D LUT given the same spatial effects. Repeat at matched brightness and across exposure sweeps. |
| Does semantic analysis earn its place? | Hold the stock fixed. Compare as-shot settings, robust statistical metering and semantic balance. Record preference, correction time and severe failures, including cases where leaving the photo alone is best. |
| Does the complete product win? | Randomize blind comparisons of finished defaults on unseen shoots. Include shaded eyes, varied skin tones, warm interiors, mixed LEDs, silhouettes and bright textured whites. Report results by scene type, uncertainty, repeatability, edit latency, export time and peak memory. |

For a named stock, evaluate fidelity against a documented film, development and finish reference. For an original digital stock, evaluate preference and consistency. Keep those conclusions separate.

## Requested response

Please mark each change **accept, revise or reject**, with your reasoning. Return a revised pipeline, the strongest competing design, and the smallest experiment that could make you reverse your recommendation. Specify the baseline, pass criteria and unacceptable regressions before testing. Distinguish demonstrated results from predictions, and identify what evidence would justify calling the result state of the art.
