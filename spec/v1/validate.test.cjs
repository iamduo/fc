"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const {parseStock, validateStock, validateSettings} = require("./validate.js");
const input = fs.readFileSync(require.resolve("./E100.json"), "utf8");
const reference = parseStock(input);
assert.equal(validateStock(reference), reference);
for (const {settings} of require("./vectors.json").cases) assert.equal(validateSettings(settings), settings);

const browser = {};
vm.runInNewContext(fs.readFileSync(require.resolve("./validate.js"), "utf8"), browser);
assert.equal(browser.parseStock(input).id, reference.id);
assert.equal(browser.validateStock(reference), reference);

const custom = JSON.parse(input);
Object.assign(custom, {id:"Study_01", revision:2, name:'A "study": 🌿', credit:"An author: © 2026"});
Object.assign(custom.process, {id:"Reversal", revision:3, stock:custom.id, stock_revision:2,
                              knots:[-1,0,1], curves:[[1,1,0],[16,3,.1],[.4,.2,.2]]});
custom.optic.return_fraction = [0,.1,.5];
assert.deepEqual(parseStock(JSON.stringify(custom)), custom);
const json = JSON.stringify(reference);
assert.throws(() => parseStock("\ufeff" + json));
assert.throws(() => parseStock(reference));
assert.throws(() => parseStock(json.replace('"id"', '"id":"duplicate","id"')), /Duplicate/);
assert.throws(() => parseStock(json.replace('"81C"', '"\\u00381C":null,"81C"')), /Duplicate/);
assert.throws(() => parseStock(json.replace('"iso":100', '"iso":1e999')));

for (const mutate of [
  s => s.model = "fc/slide-0.1", s => delete s.credit, s => s.hidden = 1,
  s => s.name = "", s => s.balance = "\ud800", s => s.id = "a/b", s => s.credit = "\n",
  s => s.iso = "100", s => s.iso = 0, s => s.revision = 2**32,
  s => s.sensitivity[0].fill(0), s => s.sensitivity[1][10] = -.001, s => s.sensitivity.pop(),
  s => delete s.base[5], s => s.dye[0][1] = 17, s => s.dye[0].push(1),
  s => s.views.scan = [], s => s.views.lab_scan[0][0] = Infinity, s => s.views.lightbox[0].pop(),
  s => s.process.stock = "Other", s => s.process.stock_revision++, s => s.process.revision = 1.5,
  s => s.process.knots[1] = s.process.knots[0], s => s.process.knots[2] = Infinity,
  s => s.process.curves[0].pop(), s => s.process.curves[1][50] = 15,
  s => s.process.curves[2].fill(0), s => s.process.curves[1][255] = -.1,
  s => s.process.offsets[1] = null, s => s.process.correction[1].pop(), s => s.process.strength = NaN,
  s => s.optic.return_fraction[0] = .51, s => s.optic.tail_fraction[1] = 1.2,
  s => s.optic.inhibition[0] = -1, s => s.optic.correlation = 1.01, s => s.optic.grain_um = 0,
  s => s.optic.scatter_um[1] = 0, s => s.optic.tail_um = 1, s => s.optic.concentration_rms = -1,
  s => s.adapter.observer[0][0] += .01, s => s.adapter.observer[2].fill(0),
  s => s.adapter.d55[0] += .01, s => s.adapter.filters["81C"][0] = -1,
  s => delete s.adapter.filters["82B"], s => s.adapter.filters.unknown = []
]) {
  const s = JSON.parse(input);
  mutate(s);
  assert.throws(() => validateStock(s), Error, String(mutate));
}

const min = {gate_mm:8, film_ev:-3, warmth:-.6, tint:-.45, filter:null,
             diffusion:0, halation:0, grain:0, seed:0};
assert.equal(browser.validateSettings(min), min);
for (const invalid of [
  {unknown:false}, {gate_mm:201}, {film_ev:3.1}, {warmth:.61}, {tint:-.46},
  {grain:2.1}, {diffusion:NaN}, {halation:-.1}, {filter:"81c"}, {seed:2**32}, {seed:1.5}
]) assert.throws(() => validateSettings({...min, ...invalid}));
for (const key of Object.keys(min)) {
  const missing = {...min};
  delete missing[key];
  assert.throws(() => validateSettings(missing));
}
console.log("Slide 1 stock and settings validation passed in CommonJS and classic script");
