# Film Computer design standard 01

**Put the choice on the photograph. Leave a mark when you keep it.**

Open [the illustrated standard](standard.html) locally in a browser. It works from a checkout with its `plates` folder and prints as a nine-page guide. Follow the steps below to enable the interactive study. This is a design proposal for Mac and iPad. The native apps, film calibrations and saved edits are unchanged.

| Library | Develop |
| --- | --- |
| [![Contact sheet](plates/library.jpg)](plates/library.jpg) | [![Five exposure proofs](plates/preview.jpg)](plates/preview.jpg) |
| Film stock | Output |
| [![Matched enlargements](plates/stock.jpg)](plates/stock.jpg) | [![Four prints](plates/outputs.jpg)](plates/outputs.jpg) |
| Finish | Loupe |
| [![Digital finish comparison](plates/sunset.jpg)](plates/sunset.jpg) | [![Loupe and position control](plates/inspect.jpg)](plates/inspect.jpg) |
| Proofs | Export |
| [![Saved proofs](plates/history.jpg)](plates/history.jpg) | [![Print with record](plates/export.jpg)](plates/export.jpg) |

## What to try

1. In Library, tap a number to circle a pick. Open frame 05. Its number stays with the photograph through export.
2. In Develop, hold on the photograph and slide across the five bands. Release to see the strip. Switch to Full frame to compare the same patch of sky across exposures. The white line follows a preview. The pencil circle stays with the saved setting.
3. Keep a change. Open the stock name and compare the same enlargement on three films. Try the four Output processes. Finish has a split for digital exposure. Loupe compares the trial with the last kept print, or a kept print with its source.
4. Restore an older version in Proofs. Keep a new variation and check that all prints remain in the log. Each frame keeps its own undo and redo history in browser storage when available.
5. Use Export to save a JPEG, its matching `.film.json` recipe and the original PNG. Open the PNG in Film Computer and load the recipe to reproduce the print.

Use numbers or the left and right arrows to preview. Return keeps the change and Escape cancels it. Press **P** to pick, **L** for the loupe and **?** for help and the standard.

## Design review

Cover the name and logo. Ask a photographer which exposure is saved, how to compare another one and how to recover the print. Repeat with a pointer and by touch. If someone has to guess, revisit the controls. The guide also considers Stock Lab, Lab Tech and Crop as future screens.

## Rebuild the interactive study

Use macOS with Xcode, XcodeGen and the [project's external data and Python environment](../../README.md#installation-boundary). Run these commands from the repository root. The renderer expects an empty `.work/render` for a fresh run. Reuse a full set with `bash experiments/proof-standard/renderer/render.sh --check-only`.

```sh
bash native/iPad/prepare.sh
bash native/build-mac-core.sh
bash experiments/proof-standard/renderer/render.sh
python3 experiments/proof-standard/pack.py
open "output/Film Computer/index.html"
```

Keep the entire `output/Film Computer` folder together. The offline study loads just the requested proofs. After changing the interface, run `python3 experiments/proof-standard/pack.py --interface-only`. A local web server is optional.

Frame 05 uses the [existing coastal illustration](../light-path/coast.webp) at 1200 × 800. The other nine 498 × 332 images come from [a generated sample roll](artwork.md). These examples are for choosing a design. They carry no calibration evidence.

The native Mac engine renders 10 frames × 3 films × 5 film exposures × 4 outputs × 3 Finish exposures. It writes a JPEG and a recipe for each of the 1,800 combinations. The renderer checks one replay per frame for byte equality and the packer verifies both file hashes for every recipe. The interactive study is limited to these samples and settings. All rendered files and builds stay local.

## Check interaction and export

With Node.js, Playwright and Chrome installed, run `node experiments/proof-standard/check.cjs`. The test opens the packed files with fresh profiles, checks pointer and simulated touch in landscape and portrait, verifies downloads against the native files and exercises history, inspection and the guide links. Screenshots go to `.work/proof-qa`. A physical iPad remains to be checked for reach and color judgement.
