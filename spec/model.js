// E100 pointwise reference. Indices are offsets into interleaved triples.
function createModel(data) {
  "use strict";
  const { n, offsets, strength } = data;
  const mesh = new Float64Array(data.mesh);
  const stride = 3 * (n + 2);
  const knots = new Float64Array(data.knots);
  const curves = data.curves.map(rows => rows.map(row => new Float64Array(row)));

  // Interpolate the D55 mesh of spectra already integrated against each layer.
  function expose(r, g, b, out, i = 0) {
    r = Math.max(0, r);
    g = Math.max(0, g);
    b = Math.max(0, b);
    const power = r + g + b;
    const scale = n / Math.max(power, 1e-30);
    const u = r * scale, v = g * scale;
    const row = Math.floor(u), col = Math.floor(v);
    const x = u - row, y = v - col;
    const upper = Math.min(0, 1 - x - y);
    for (let c = 0; c < 3; c++) {
      const k = row * stride + col * 3 + c;
      const a = mesh[k], right = mesh[k + stride], up = mesh[k + 3];
      const opposite = mesh[k + stride + 3];
      out[i + c] = power * (a + (right - a) * x + (up - a) * y
                            - (opposite + a - up - right) * upper);
    }
  }

  // Clamp to the tabulated range and evaluate the local PCHIP polynomial.
  function density(channel, h, mean) {
    h += offsets[channel] + strength * 0.7 * Math.tanh((h - mean) / 0.7);
    let lo = 0, hi = knots.length - 1;
    h = Math.max(knots[lo], Math.min(knots[hi], h));
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1;
      if (knots[mid] <= h) lo = mid;
      else hi = mid;
    }
    const t = h - knots[lo], p = curves[channel];
    return ((p[0][lo] * t + p[1][lo]) * t + p[2][lo]) * t + p[3][lo];
  }

  function develop(exposure, i, ev, out) {
    const shift = ev * Math.log10(2);
    const r = Math.log10(Math.max(exposure[i] / 0.18, 1e-12)) + shift;
    const g = Math.log10(Math.max(exposure[i + 1] / 0.18, 1e-12)) + shift;
    const b = Math.log10(Math.max(exposure[i + 2] / 0.18, 1e-12)) + shift;
    const mean = (r + g + b) / 3;
    out[i] = density(0, r, mean);
    out[i + 1] = density(1, g, mean);
    out[i + 2] = density(2, b, mean);
  }

  return { expose, develop, ...createViewer(data) };
}

// A developed slide can be viewed without the exposure mesh or film curves.
function createViewer(data) {
  "use strict";
  const { luma } = data;
  const [cyan, magenta, yellow] = data.dye.map(row => new Float64Array(row));
  const base = new Float64Array(data.base);
  const lightbox = new Float64Array(data.views.lightbox.flat());
  const labScan = new Float64Array(data.views.lab_scan.flat());

  function transmission(dyes, i, band) {
    const d = dyes[i] * cyan[band] + dyes[i + 1] * magenta[band] + dyes[i + 2] * yellow[band];
    return Math.exp(-Math.LN10 * (base[band] + d));
  }

  const clip = x => Math.min(1, Math.max(0, x));
  function gamut(r, g, b, out, i) {
    const y = clip(r * luma[0] + g * luma[1] + b * luma[2]);
    r -= y;
    g -= y;
    b -= y;
    const edge = Math.max(Math.max(r, g, b) / Math.max(1 - y, 1e-12),
                         -Math.min(r, g, b) / Math.max(y, 1e-12));
    const excess = Math.max(0, edge - 0.85);
    const scale = 1 - excess * excess / Math.max((0.15 + excess) * edge, 1e-24);
    out[i] = clip(y + r * scale);
    out[i + 1] = clip(y + g * scale);
    out[i + 2] = clip(y + b * scale);
  }

  // Both D50 observers include base transmission. Only the dyes remain.
  function integrate(dyes, i, weights, out, scan) {
    const c = dyes[i], m = dyes[i + 1], y = dyes[i + 2];
    let r = 0, g = 0, b = 0, sr = 0, sg = 0, sb = 0;
    for (let j = 0; j < base.length; j++) {
      const t = Math.exp(-Math.LN10 * (c * cyan[j] + m * magenta[j] + y * yellow[j]));
      const k = j * 3;
      r += t * weights[k];
      g += t * weights[k + 1];
      b += t * weights[k + 2];
      if (scan) {
        sr += t * labScan[k];
        sg += t * labScan[k + 1];
        sb += t * labScan[k + 2];
      }
    }
    gamut(r, g, b, out, i);
    if (scan) gamut(sr, sg, sb, scan, i);
  }

  function view(dyes, i, mode, out) {
    if (mode !== "lightbox" && mode !== "lab_scan") throw new RangeError("Unknown slide view");
    integrate(dyes, i, mode === "lightbox" ? lightbox : labScan, out);
  }

  function viewPair(dyes, i, box, scan) {
    integrate(dyes, i, lightbox, box, scan);
  }

  return { transmission, view, viewPair };
}

// One UTF-8 JSON line, LF, then row-major triples of little-endian float32 dyes.
const slideHeaderLimit = 65536;
const slideCredit = "Optical data adapted from Spektrafilm 0.3.3 © 2026 Andrea Volpato, " +
  "https://github.com/andreavolpato/spektrafilm/tree/v0.3.3 — https://creativecommons.org/licenses/by-sa/4.0/";
// All E100 curves lie below 2.811. Reject damaged triples before exponentiation.
const opticalDensity = v => Number.isFinite(v) && v >= 0 && v <= 3;
function checkSlide(header) {
  const keys = (x, names) => x && typeof x === "object" && !Array.isArray(x) &&
    Object.keys(x).length === names.length && names.every(k => Object.hasOwn(x, k));
  const edge = n => Number.isInteger(n) && n > 0 && n <= 960;
  const array = (x, n, test = Number.isFinite) =>
    Array.isArray(x) && x.length === n && Array.from(x).every(test);
  const weights = x => array(x, 81, row => array(row, 3, v => Number.isFinite(v) && Math.abs(v) <= 1));
  if (!keys(header, ["model", "stock", "width", "height", "ev", "data", "credit"]) ||
      header.model !== "fc/slide-0.1" || header.stock !== "E100" || typeof header.credit !== "string" ||
      !edge(header.width) || !edge(header.height) || !Number.isFinite(header.ev) ||
      Math.abs(header.ev) > 2 || !Number.isInteger(header.ev * 10))
    throw new Error("Invalid E100 slide header");
  const d = header.data;
  if (!keys(d, ["wave_nm", "base", "dye", "luma", "views"]) ||
      !array(d.wave_nm, 81, (nm, i) => nm === 380 + 5 * i) ||
      !array(d.base, 81, opticalDensity) || !array(d.dye, 3, row => array(row, 81, opticalDensity)) ||
      !array(d.luma, 3, v => Number.isFinite(v) && v >= 0 && v <= 1) ||
      !keys(d.views, ["lightbox", "lab_scan"]) || !weights(d.views.lightbox) || !weights(d.views.lab_scan))
    throw new Error("Invalid E100 optical tables");
}

function encodeSlide(data, width, height, ev, dyes) {
  const { wave_nm, base, dye, luma, views: { lightbox, lab_scan } } = data;
  const header = { model: "fc/slide-0.1", stock: "E100", width, height, ev, credit: slideCredit,
                   data: { wave_nm, base, dye, luma, views: { lightbox, lab_scan } } };
  checkSlide(header);
  const line = new TextEncoder().encode(JSON.stringify(header) + "\n");
  if (line.length > slideHeaderLimit + 1 || dyes.length !== 3 * width * height)
    throw new Error("Invalid E100 slide length");
  const bytes = new Uint8Array(line.length + dyes.length * 4);
  bytes.set(line);
  const pixels = new DataView(bytes.buffer, line.length);
  for (let i = 0; i < dyes.length; i++) {
    if (!opticalDensity(dyes[i]))
      throw new Error("Invalid E100 dye value");
    pixels.setFloat32(i * 4, dyes[i], true);
  }
  return bytes;
}

function decodeSlide(buffer) {
  if (!(buffer instanceof ArrayBuffer)) throw new Error("Expected a slide buffer");
  const bytes = new Uint8Array(buffer, 0, Math.min(buffer.byteLength, slideHeaderLimit + 1));
  const lf = bytes.indexOf(10);
  if (lf < 1) throw new Error("Missing E100 slide header");
  let header;
  try {
    header = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes.subarray(0, lf)));
  } catch {
    throw new Error("Unreadable E100 slide header");
  }
  checkSlide(header);
  const { data, width, height, ev } = header;
  const pixels = new DataView(buffer, lf + 1);
  if (pixels.byteLength !== width * height * 12) throw new Error("Invalid E100 slide length");
  const dyes = new Float32Array(width * height * 3);
  for (let i = 0; i < dyes.length; i++) {
    dyes[i] = pixels.getFloat32(i * 4, true);
    if (!opticalDensity(dyes[i])) throw new Error("Invalid E100 dye value");
  }
  return { data, width, height, ev, dyes };
}

// Published vectors are independent of the compiled tables used to evaluate them.
function checkStock(stock) {
  const stimuli = [-2,-1,0,1,2].map(ev => [ev,.18,.18,.18]);
  stimuli.push([0,.42,.09,.04], [0,.07,.25,.45]);
  if (stock.id !== "E100" || stock.model !== "fc/slide-0.1" || stock.tolerance !== 1e-7 ||
      JSON.stringify(stock.probe_nm) !== "[450,550,650]" ||
      JSON.stringify(stock.checks.map(t => [t.ev, ...t.rgb])) !== JSON.stringify(stimuli))
    throw new Error("Expected all seven E100 reference patches and three transmission probes");
  const m = createModel(stock.data);
  const bands = stock.probe_nm.map(nm => stock.data.wave_nm.indexOf(nm));
  return stock.checks.map(test => {
    const exposure = [], dyes = [], lightbox = [], lab_scan = [];
    m.expose(...test.rgb, exposure);
    m.develop(exposure, 0, test.ev, dyes);
    m.viewPair(dyes, 0, lightbox, lab_scan);
    const transmission = bands.map(band => m.transmission(dyes, 0, band));
    let error = 0;
    for (const [key, values] of Object.entries({dyes, transmission, lightbox, lab_scan})) {
      for (let c = 0; c < 3; c++)
        error = Math.max(error, Math.abs(values[c] - test[key][c]));
    }
    return {error, passed: error <= stock.tolerance, lightbox, lab_scan};
  });
}

if (typeof module === "object" && module.exports && typeof require === "function") {
  module.exports = { createModel, createViewer, encodeSlide, decodeSlide, checkStock };
  if (require.main === module) {
    const stock = JSON.parse(require("node:fs").readFileSync(process.argv[2], "utf8"));
    const results = checkStock(stock);
    const passed = results.filter(x => x.passed).length;
    console.log(stock.id, passed + "/" + results.length, "max absolute error", Math.max(...results.map(x => x.error)));
    if (passed !== results.length) process.exitCode = 1;
  }
}
