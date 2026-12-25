"use strict";
const assert = require("node:assert/strict");
const {createModel, developFrame, defaults} = require("./model.js");
const {spatialExposure} = require("./spatial.js");
const {checkStock} = require("./check.js");
const stock = require("./E100.json");
const vectors = require("./vectors.json");
const original = structuredClone({stock, vectors});
const model = createModel(stock);

// Isolate the four-box blur. A unit impulse spreads one pixel farther for
// each wide box, so the support independently reveals the tie decision.
for (const [low, tie, wide] of [[13,0.5,0], [13,1.5,2], [11,2.5,2], [13,3.5,4]]) {
  const sigma = Math.sqrt((low * low + tie * (low + 1) - 1) / 3);
  const size = Math.sqrt(3 * sigma * sigma + 1);
  assert.equal((size * size - low * low) / (low + 1), tie);
  const width = 125, center = 62, pitch = 64;
  const field = new Float32Array(3 * width);
  field[3 * center] = 1;
  const optic = {...stock.optic, scatter_um: Array(3).fill(sigma * pitch), tail_fraction: [0,0,0]};
  spatialExposure(field, width, 1, optic, {...defaults, gate_mm:8, halation:0});
  const radius = 2 * (low - 1) + wide;
  for (let x = 0; x < width; x++) {
    assert.equal(field[3 * x] > 0, Math.abs(x - center) <= radius, "box count at tie " + tie);
  }
  assert.ok(Math.abs(field.reduce((a,b) => a + b) - 1) <= 1e-7);
}

// Both inputs are relative to D55. A filter scales the single-band
// exposure without changing the unfiltered normalization.
function spectrum(input, filter, expected) {
  const before = input.slice(), out = new Float64Array(6).fill(-1);
  model.exposeSpectrum(input, filter, out, 3);
  assert.deepEqual(input, before);
  assert.deepEqual([...out.slice(0,3)], [-1,-1,-1]);
  expected.forEach((v,c) => assert.ok(Math.abs(out[c+3] - v) <= 1e-7));
}
const flat = new Float64Array(81).fill(0.18);
const red = new Float64Array(81);
red[54] = 1;
const at650 = [0.135920796403, 0.000001094000, 0.000008903486];
spectrum(flat, null, [0.18,0.18,0.18]);
spectrum(red, null, at650);
for (const [name, gains] of Object.entries(stock.adapter.filters)) {
  spectrum(red, name, at650.map(v => v * gains[54]));
}

for (const n of [0,80,82]) assert.throws(() => model.exposeSpectrum(new Float64Array(n), null, []));
for (const v of [NaN, Infinity, -Infinity, "0.1", null, undefined]) {
  const bad = [...flat];
  bad[80] = v;
  assert.throws(() => model.exposeSpectrum(bad, null, []));
  assert.throws(() => model.expose(0, v, 1, []));
}
assert.throws(() => model.exposeSpectrum(new Float64Array(81).fill(-1), null, []));
for (const filter of ["unknown", "81c", "__proto__", "constructor", ["81C"], 0]) {
  assert.throws(() => model.exposeSpectrum(flat, filter, []));
  assert.throws(() => model.expose(0, 0, 1, [], 0, filter));
}
assert.throws(() => model.processFrame([0,0,NaN], 1, 1, defaults));
assert.throws(() => model.processFrame([0,0,1], 2, 1, defaults));
assert.throws(() => model.view([0,0,0], 0, "unknown", []));

const rgb = new Float64Array([0.18,0.18,0.18, -0.1,0.25,0.5]);
const before = rgb.slice(), H = new Float64Array(6);
model.expose(0.18, 0.18, 0.18, H);
model.expose(0, 0.25, 0.5, H, 3);
const incident = H.slice();
const dyes = model.processFrame(H, 2, 1, defaults);
assert.deepEqual(H, incident);
assert.deepEqual(developFrame(stock, rgb, 2, 1), dyes);
assert.deepEqual(rgb, before);
const saved = dyes.slice();
model.viewPair(dyes, 3, [], []);
model.transmission(dyes, 3, 54);
assert.deepEqual(dyes, saved);

// A wrong numerical answer must fail its own case. Missing fields or samples
// invalidate the suite even if the remaining answers are correct.
const results = checkStock(stock, vectors);
assert.equal(results.length, vectors.cases.length);
assert.ok(results.every(r => r.passed));
for (const stage of ["exposure","scattered","dyes","transmission","lightbox","lab_scan"]) {
  const changed = structuredClone(vectors);
  const test = changed.cases.at(-1), probe = test.probes.at(-1);
  probe[stage][2] += 0.01;
  const failed = checkStock(stock, changed).filter(r => !r.passed);
  assert.deepEqual(failed.map(r => r.name), [test.name], stage);
  probe[stage][2] = NaN;
  assert.throws(() => checkStock(stock, changed));
  delete probe[stage];
  assert.throws(() => checkStock(stock, changed));
}
for (const omit of [v => v.cases.pop(), v => v.cases.at(-1).probes.pop()]) {
  const partial = structuredClone(vectors);
  omit(partial);
  assert.throws(() => checkStock(stock, partial));
}
assert.deepEqual({stock, vectors}, original);
console.log("Slide 1 blur, spectral inputs, immutability and stage checks passed");
