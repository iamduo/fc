// fc/slide-1. Run as a classic script or require("./slide.js").
(function () {
  "use strict";
  const limit = 65536;
  const filters = [null, "81C", "81A", "85B", "82A", "82B", "80A", "81B"];
  const range = (x, lo, hi) => Number.isFinite(x) && x >= lo && x <= hi;
  const uint = (x, min = 1) => Number.isInteger(x) && range(x, min, 0xffffffff);
  const identifier = x => typeof x === "string" && /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(x);
  const density = x => range(x, 0, 16);
  const spectrum = row => vector(row, 81, density);
  const observer = rows => vector(rows, 81, row => vector(row, 3, x => range(x, -1, 1)));

  function vector(a, n, test) {
    if (!Array.isArray(a) || a.length !== n) return false;
    for (let i = 0; i < n; i++) if (!test(a[i])) return false;
    return true;
  }

  function keys(obj, list) {
    const names = list.split(" ");
    return obj && typeof obj === "object" && !Array.isArray(obj) &&
      Object.keys(obj).length === names.length && names.every(k => Object.hasOwn(obj, k));
  }

  function validate(h) {
    if (h?.model !== "fc/slide-1") throw new Error("Unsupported slide model");
    if (!keys(h, "model id revision process credit width height settings base dye views") ||
        !identifier(h.id) || !uint(h.revision) || !keys(h.process, "id revision") ||
        !identifier(h.process.id) || !uint(h.process.revision) ||
        typeof h.credit !== "string" || !/[^ ]/.test(h.credit) ||
        /[\u0000-\u001f\u007f-\u009f\u2028\u2029\ud800-\udfff]/u.test(h.credit))
      throw new Error("Invalid slide metadata");
    if (!uint(h.width) || !uint(h.height) || !Number.isSafeInteger(h.width * h.height * 12))
      throw new Error("Invalid slide dimensions");
    const s = h.settings;
    if (!keys(s, "gate_mm film_ev warmth tint filter diffusion halation grain seed") ||
        !range(s.gate_mm, 8, 200) || !range(s.film_ev, -3, 3) ||
        !range(s.warmth, -.60, .60) || !range(s.tint, -.45, .45) ||
        !filters.includes(s.filter) || !uint(s.seed, 0) ||
        ![s.diffusion, s.halation, s.grain].every(x => range(x, 0, 2)))
      throw new Error("Invalid slide settings");
    if (!spectrum(h.base) || !vector(h.dye, 3, spectrum) ||
        !keys(h.views, "lightbox lab_scan") || !observer(h.views.lightbox) || !observer(h.views.lab_scan))
      throw new Error("Invalid slide optics");
  }

  function parseHeader(bytes) {
    // Keep any BOM visible to JSON.parse, which rejects it.
    const line = new TextDecoder("utf-8", {fatal: true, ignoreBOM: true}).decode(bytes);
    if (line.includes("\r")) throw new Error("CR in slide header");
    const h = JSON.parse(line);
    validate(h);
    // The validated shape has exactly four objects. Every extra member in
    // the source, including an escaped duplicate, disappeared in JSON.parse.
    const members = [h, h.process, h.settings, h.views].reduce((n, o) => n + Object.keys(o).length, 0);
    const tokens = line.replace(/"(?:[^"\\]|\\.)*"/g, "");
    if (tokens.split(":").length - 1 !== members) throw new Error("Duplicate slide key");
    return h;
  }

  function encodeSlide(stock, width, height, settings, dyes) {
    const {model, id, revision, process, credit, base, dye, views} = stock;
    const h = {model, id, revision, process: {id: process.id, revision: process.revision},
               credit, width, height, settings, base, dye, views};
    validate(h);
    const line = new TextEncoder().encode(JSON.stringify(h));
    if (line.length > limit) throw new Error("Slide header too large");
    if ((!Array.isArray(dyes) && !ArrayBuffer.isView(dyes)) || dyes.length !== width * height * 3)
      throw new Error("Wrong dye count");
    const bytes = new Uint8Array(line.length + 1 + 4 * dyes.length);
    bytes.set(line);
    bytes[line.length] = 10;
    const pixels = new DataView(bytes.buffer, line.length + 1);
    for (let i = 0; i < dyes.length; i++) {
      const d = dyes[i];
      if (!density(d)) throw new Error("Invalid slide dye");
      pixels.setFloat32(i * 4, d, true);
    }
    return bytes;
  }

  function decodeSlide(buffer) {
    if (!(buffer instanceof ArrayBuffer)) throw new TypeError("Expected a slide ArrayBuffer");
    const start = new Uint8Array(buffer, 0, Math.min(buffer.byteLength, limit + 1));
    const lf = start.indexOf(10);
    if (lf < 1) throw new Error("Missing or oversized slide header");
    const h = parseHeader(start.subarray(0, lf));
    const pixels = new DataView(buffer, lf + 1);
    if (pixels.byteLength !== h.width * h.height * 12) throw new Error("Wrong slide payload size");
    const dyes = new Float32Array(pixels.byteLength / 4);
    for (let i = 0; i < dyes.length; i++) {
      const d = pixels.getFloat32(i * 4, true);
      if (!density(d)) throw new Error("Invalid slide dye");
      dyes[i] = d;
    }
    Object.freeze(h.settings);
    return {...h, dyes};
  }

  const api = {encodeSlide, decodeSlide};
  if (typeof module === "object" && module.exports) module.exports = api;
  else Object.assign(globalThis, api);
})();
