// A fresh reader gets only the slide. It must recover both views and the same transmission.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {createModel, createViewer, encodeSlide, decodeSlide, checkStock} = require("./model.js");
const stock = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
const published = require("./e100.reference.json");
const {data, ...manifest} = stock;
assert.deepEqual(manifest, published);
assert.equal(stock.checks.length, 7);
const m = createModel(data);
for (const test of stock.checks) {
  const exposure = [], dyes = [];
  m.expose(...test.rgb, exposure);
  m.develop(exposure, 0, test.ev, dyes);
  const bytes = encodeSlide(data, 1, 1, test.ev, dyes);
  const slide = decodeSlide(bytes.buffer);
  assert.deepEqual(slide.dyes, Float32Array.from(dyes));
  assert.equal(slide.ev, test.ev);
  assert.deepEqual(Object.keys(slide.data).sort(), ["base", "dye", "luma", "views", "wave_nm"]);
  const viewer = createViewer(slide.data);
  for (const mode of ["lightbox", "lab_scan"]) {
    const out = [];
    viewer.view(slide.dyes, 0, mode, out);
    out.forEach((v, j) => assert.ok(Math.abs(v - test[mode][j]) <= stock.tolerance));
  }
  for (let j = 0; j < 81; j++)
    assert.ok(Math.abs(viewer.transmission(slide.dyes, 0, j) - m.transmission(dyes, 0, j)) < stock.tolerance);
  assert.throws(() => decodeSlide(bytes.slice(0, -1).buffer));
  for (const bad of [NaN, -1, 4]) {
    new DataView(bytes.buffer).setFloat32(bytes.byteLength - 4, bad, true);
    assert.throws(() => decodeSlide(bytes.buffer));
    assert.throws(() => encodeSlide(data, 1, 1, test.ev, [bad, 0, 0]));
  }
}
assert.throws(() => encodeSlide(data, 1, 1, 3, [1, 2, 3]));
assert.throws(() => checkStock({...stock, checks: stock.checks.slice(0, 1)}));
stock.data.offsets[0] += .01;
assert.ok(checkStock(stock).some(t => !t.passed), "Changed calibration must fail the published check");
console.log("Slide replay, damaged files and calibration mismatch checked");
