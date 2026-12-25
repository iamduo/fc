# Run Slide 1

Both examples work offline. From this directory use either Node 20+ or Python 3.10+.

```sh
node check.js
python3 independent.py
```

Each develops the same 29 scenes, checks two direct spectra and reopens its own slides. Python uses just the two JSON files. JavaScript splits the work between validation, exposure and development, spatial processing and the slide codec.

### Send a slide to another reader

```sh
node example.cjs develop sample.fcslide
node example.cjs view sample.fcslide
```

The example writes the two pixels described in Slide 1. Pick a new name if the file exists. Copy the slide to a folder with the JavaScript files and `example.cjs` alone. The second command still works because the viewing data travels with the dyes.

### Develop your own image

```js
const {developFrame, defaults, createViewer} = require("./model.js");
const stock = require("./E100.json");
const rgb = new Float64Array([0.18,0.18,0.18, 0.42,0.09,0.04]);
const dyes = developFrame(stock, rgb, 2, 1, defaults);
const viewer = createViewer(stock);
const lightbox = [], scan = [];
for (let i=0; i<dyes.length; i+=3) viewer.viewPair(dyes, i, lightbox, scan);
console.log(lightbox, scan);
```

Supply row-major, scene-linear Rec.2020 triples with the width and height of your image. Both output arrays contain linear sRGB. This example enables spatial effects. The file example disables them to match the point tests.

See CHANGELOG.txt and the accompanying notices for E100 data credits.
