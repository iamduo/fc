// Standalone wire checks with authored tables. No profiles, app or source photo.
"use strict";
const assert = require("node:assert/strict");
const {encodeSlide, decodeSlide} = require("./slide.js");
const spectrum = n => Array(81).fill(n);
const weights = n => Array.from({length:81}, () => [n, -n, 0]);
const stock = {
  model:"fc/slide-1", id:"Test.1", revision:2, process:{id:"E-6", revision:1, private:"omit"},
  credit:'Test: "光" 🌱 \\ sample', base:spectrum(.1), dye:[spectrum(.3), spectrum(.4), spectrum(.5)],
  views:{lightbox:weights(.01), lab_scan:weights(.02)}, mesh:"omit"
};
const settings = {gate_mm:36, film_ev:-1.25, warmth:.1, tint:-.2, filter:null,
                  diffusion:1, halation:1, grain:1, seed:137};
const values = [1, .5, 0, 2, 3, 4, 16, .3, .2, .1, .005, 1e-30];
const bytes = encodeSlide(stock, 2, 2, settings, values);
const lf = bytes.indexOf(10);
const line = new TextDecoder().decode(bytes.subarray(0, lf));
const payload = bytes.slice(lf + 1);
assert.equal(payload.length, 48);
assert.deepEqual([...payload.slice(0,12)], [0,0,128,63, 0,0,0,63, 0,0,0,0]);
const frame = decodeSlide(bytes.buffer);
assert.deepEqual(frame.dyes, Float32Array.from(values));
assert.deepEqual(frame.settings, settings);
assert.ok(Object.isFrozen(frame.settings));
assert.deepEqual(frame.process, {id:"E-6", revision:1});
assert.equal(frame.credit, stock.credit);
assert.equal(frame.mesh, undefined);
assert.deepEqual(encodeSlide(frame, 2, 2, frame.settings, frame.dyes), bytes);

const file = (header, body = payload) => {
  const text = new TextEncoder().encode(header + "\n");
  const all = new Uint8Array(text.length + body.length);
  all.set(text);
  all.set(body, text.length);
  return all.buffer;
};
const reject = edit => {
  const h = JSON.parse(line);
  edit(h);
  assert.throws(() => decodeSlide(file(JSON.stringify(h))));
};
for (const edit of [
  h => h.model = "fc/slide-0.1", h => delete h.id, h => h.process.extra = 1,
  h => h.id = "a/b", h => h.revision = 0, h => h.process.revision = 1.5,
  h => h.credit = "\ud800", h => h.credit = "two\nlines", h => h.credit = " ",
  h => h.width = -1, h => h.height = 1.2, h => h.width = h.height = 0xffffffff,
  h => h.settings.filter = "red", h => h.settings.tint = .451, h => h.settings.warmth = -.61,
  h => h.settings.gate_mm = 7, h => h.settings.seed = 2**32, h => h.settings.seed = -1,
  h => h.settings.grain = 2.001, h => h.settings.film_ev = "1", h => delete h.settings.halation,
  h => h.base.pop(), h => h.dye[0][3] = -.1, h => h.views.lab_scan[0][1] = 2,
  h => h.views.lightbox.push([0,0,0]), h => h.views.lab_scan[80].pop()
]) reject(edit);
for (const bad of [
  "\ufeff" + line, line + "\r", line + "x", line + " ".repeat(65536),
  line.replace('"id"', '"id":"X","id"'),
  line.replace('"seed":137', '"seed":0,"\\u0073eed":137'),
  line.replace('"seed":137', '"seed":1e999')
]) assert.throws(() => decodeSlide(file(bad)));
const limitLine = line + " ".repeat(65536 - lf);
assert.deepEqual(decodeSlide(file(limitLine)).dyes, frame.dyes);
assert.throws(() => decodeSlide(file(limitLine + " ")));
const corrupt = bytes.slice();
corrupt[2] = 255;
assert.throws(() => decodeSlide(corrupt.buffer));
assert.throws(() => decodeSlide(bytes.slice(0, lf).buffer));
assert.throws(() => decodeSlide(bytes.slice(0, -1).buffer));
assert.throws(() => decodeSlide(file(line, new Uint8Array(49))));
for (const d of [NaN, Infinity, -Infinity, -.01, 17]) {
  const bad = payload.slice();
  new DataView(bad.buffer).setFloat32(44, d, true);
  assert.throws(() => decodeSlide(file(line, bad)));
  assert.throws(() => encodeSlide(stock, 1, 1, settings, [0, 0, d]));
}
assert.throws(() => encodeSlide(stock, 1, 1, settings, values));
assert.throws(() => encodeSlide(stock, 1, 1, {...settings, filter:NaN}, [1,1,1]));
for (const filter of ["81C","81A","85B","82A","82B","80A","81B"]) {
  const max = {gate_mm:200, film_ev:3, warmth:.60, tint:.45, filter,
               diffusion:2, halation:2, grain:2, seed:0xffffffff};
  const wide = encodeSlide(stock, 4096, 1, max, new Float32Array(4096 * 3));
  assert.deepEqual(decodeSlide(wide.buffer).settings, max);
}
console.log("fc/slide-1 passed metadata, binary32 replay, full-width and damaged-file checks");
