# Film Computer · Phase 0A

**The blind study is ready for human review.** There are no participant results yet. The first question is whether a photographer can find a print they still prefer to the unchanged default in a later comparison.

## Running the review

1. Open [Review/index.html](Review/index.html) in a current desktop browser. If the study moves to another machine, keep the entire `Review` folder together, including its images. It is about 1.6 GB. Only that folder is for participants.
2. Give each experienced reviewer a separate browser profile or device. Keep display settings and room light consistent between sittings. Review at a comfortable size on a color-managed display. Start with **Start print study**. Use **Start separate slide study** in a different session.
3. Before seeing the candidates, record what should survive the edit. Enter “open” for no specific intent. Compare the letters using the thumbnails, arrow keys or A–E. Click a detail to magnify it. Switching versions preserves the area. Choose a version, mark a tie, or reject the whole set. A print pick opens three brightness choices.
4. Download a response file after the first pass. In a later sitting, resume from the home screen or open that JSON file. Recheck the shuffled pairs and download the completed response. A first pass with zero picks finishes immediately.
5. Keep one final `*-done.json` per reviewer per study. Store the files privately. They include free-text notes, timestamps and a random session code. The page has no upload service. Browser storage can be unavailable or cleared, especially for local files. Save a copy before closing.

Reviewers should work independently. Keep the organizer notes, results and `private/` directory out of sight until the reviews are complete. The page hides settings and randomizes presentation. It does not protect the blind against inspection of the study files. The Guide gives the full source links, photographer credits, modifications and [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) attribution for the pictures.

## Organizer scoring

From this directory, run the following command with the completed files. The scorer uses only the Python standard library.

```sh
python3 score.py /path/to/responses/*-done.json
```

**Primary descriptive measure.** Count a success when a reviewer chooses a changed version and then prefers it to the default in the blind recheck. Divide by all 12 photographs per completed session. Keep first-pass ties and rejects in that denominator. A default pick creates an identical pair. A forced preference in that pair is a consistency warning and earns no win. A missing, duplicate, partial or incompatible record stops scoring.

The report separates print and slide sessions, shows results by reviewer and scene, and distinguishes trim alone, a compensated exposure change alone and their combination. Verify participant independence and the delay between passes using the study log. A fresh session identifier alone cannot establish either.

**How to interpret a result.** Look for repeatable wins across reviewers and photographs. A win after changing both controls leaves their individual contributions uncertain. If gains concentrate in trim-only choices, compare the combined controls against a brightness-only search before investing in a solver. If the choices rarely survive recheck, inspect the material, finish, viewing conditions and tested range. The pilot has no statistical pass threshold. It cannot establish physical accuracy or a state-of-the-art claim.

## Frozen rendering conditions

The source set consists of 12 previously registered PIXLS.US Play Raw files from 12 credited contributors. Local SHA-256 checks matched the source manifests. The set spans backlight, night reflections, shaded faces, mixed light, texture in whites, fog, saturated subjects and deep shadows. Original intent and shoot independence have not been verified. Each reviewer supplies a personal interpretation. Reserve these images for development and exclude them from independent validation.

| Component | Setting |
|---|---|
| RAW preparation | LibRaw 0.22.2 via rawpy 0.28.0, camera WB, highlight blend, no auto brightness, linear Rec.2020 at 16-bit integer precision. Lanczos3 resize into a float32 proxy with a 1,440-pixel long edge. The decoder can limit headroom. |
| Baseline | One fixed center-weighted meter reading per photo, sampled every fourth pixel on both axes. Exposure offsets are relative to that reading. |
| Experimental renderer | External Spektrafilm 0.3.3, Hanatos 2025 input model, pointwise color development. Spatial diffusion, halation, grain and glare disabled. This local pilot uses the existing research installation outside the app. |
| Print | Kodak Portra 400 → TH-KG3 enlarger with stock neutral filtration → Kodak Professional Portra Endura, D50 viewing model. |
| Slide | Kodak Ektachrome 100, the simulator’s direct film scan under its D50 viewing model. No print stage or brightness trim. This is a proxy for reversal viewing. |
| Output | 16-bit sRGB PNG proofs. Actual display precision depends on the browser, OS and monitor. Camera previews appear only when recording intent and on the cover. |
| Study volume | 60 matched print candidates, 120 additional brightness choices, 60 slides, 12 camera references. The unchanged default is one of the five candidates per scene. |

The meter is held fixed while film exposure varies. For the print series a scalar root solve holds the rendered luminance of a separate 18% neutral patch at **Y = 0.1740098313** in linear sRGB. This holds one point constant. Shadow and highlight differences, film color crossover and changes to the frame average are allowed. Any later trim deliberately changes the patch luminance.

| Film offset, stops | Paper exposure compensation, stops |
|---:|---:|
| −1.0 | −0.545377 |
| −0.5 | −0.275324 |
| 0 | 0 |
| +0.5 | +0.279373 |
| +1.0 | +0.565802 |

Each print has a further paper exposure choice of −0.25, 0 or +0.25 stops. More paper exposure darkens this modeled print. The first-pass trim choices are shuffled. The full key stores the unrounded settings.

## Verification and limits

- [Verification record](private/verification.json) covers all 240 unique proofs, 12 references, 12 source digests, three material profiles and every hidden reference. Maximum pre-encoding gray error was 1.10 × 10⁻¹² in linear Y. All 60 brightness triplets were correctly ordered by sampled median luminance.
- Across 125,120 pixel positions including strip boundaries, a separate evaluation of the same model differed from the saved files by at most 0.507 of one 16-bit channel code. This checks numerical consistency only.
- [Within-sheet measurements](private/differences.json) compare untrimmed prints to the default. Across the 24 half-stop comparisons, the median of the per-image median ΔE₀₀ values was 0.653. Across the 24 one-stop comparisons it was 1.077. These measurements describe differences in the files. They do not measure visibility or preference.
- Simulated sessions passed navigation, random pairing, import, export and scoring tests using event stubs. Browser access to local files was blocked during preparation. Live layout, display rendering and browser downloads remain unverified. Before enrolling reviewers, check one throwaway session on the intended computer and exclude it from the study.

## Reproducibility

The review runs offline without the rendering environment. The scripts below use the existing local research checkout. Paths are set in `env.sh` and `clean.cjs`. The current edition is `060f6375cefc0a`. Keep its key and public study files together in the organizer archive.

```sh
node test-review.cjs
bash -c 'source env.sh && "$PY" verify.py && "$PY" differences.py'
```

For a new edition, copy just the scripts, HTML and CSS into a fresh directory. Set `LAB_ROOT` to the local Pocketlab checkout containing the registered RAW library, source manifests and Spektrafilm environment. Then run the sequence below. Each new key gives the proofs new identifiers. Keep earlier results with their original key.

```sh
bash decode.sh && bash render.sh && bash package.sh
```

Recorded dependencies include Python 3.13, NumPy 2.4.6, SciPy 1.18.1, OpenImageIO 3.2.2.0, colour-science 0.4.7, Numba 0.68.1, Pillow 13.0.0, Node 24 and Sharp 0.35.6. The physical comparison, permanent FP32 reference and subsequent ablations remain in the [Phase 0 protocol](../Film-Computer-Phase-0.md).
