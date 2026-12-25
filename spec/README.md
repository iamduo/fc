# Film Computer · Slide 1

**[Read the E100 specification →](v1/)**

One stock, one fixed E-6 process and two ways to view the same transparency. The four short chapters, [stock](v1/E100.json) and [test vectors](v1/vectors.json) stand on their own. Film Computer supplies the reference answers. All source code here is optional for implementers.

### Run the examples

Use Node 20 or later, or Python 3.10 or later. Both run offline using their standard libraries. From the repository root run either check.

```sh
node spec/v1/check.js
python3 spec/v1/independent.py
```

The [Python implementation](v1/independent.py) was written from the four chapters and two data files in isolation. The [JavaScript implementation](v1/model.js) also includes a two-pixel file exchange example. Choose a new filename for the first command. The second command runs without E100.json.

```sh
node spec/v1/example.cjs develop sample.fcslide
node spec/v1/example.cjs view sample.fcslide
```

Use `node spec/v1/validate.test.cjs`, `node spec/v1/model.test.cjs` and `node spec/v1/slide.test.cjs` for additional validation, spectral and file handling tests.

### Publish an offline copy

Run `node spec/v1/publish.cjs` with Node 22.12+, the `marked` module, `cwebp` and `zip` available. The output in `output/Slide-1/` includes a standalone reader and a small specification archive. The page embeds the [synthetic sample](../experiments/light-path/README.md#sample-artwork) and runs without a server. Photo decoding and resizing are preview conveniences.

### Verify the reference

Only maintainers regenerating the data need the [Film Computer lab](../README.md#installation-boundary). The [producer](v1/reference.py) checks the E100 source hash and both renderer identities, captures stage values and cross-checks both outputs against the normal render path. Run in Bash from the project root.

```bash
source env.sh
"$PY" spec/v1/reference.py
```

Use `--write` to write candidates under `.work/slide1/` for inspection. Preserve published editions. See the [adaptation notes](v1/CHANGELOG.txt) for source and licensing.

The color-only [Slide 0.1 draft](Draft-0.1.md) and its earlier [reader](model.js) remain available for existing draft files.
