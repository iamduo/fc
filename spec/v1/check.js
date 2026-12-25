// Run with Node or load after validate.js, spatial.js, model.js and slide.js.
(function () {
  "use strict";
  const node = typeof module === "object" && module.exports;
  const {parseStock, validateSettings} = node ? require("./validate.js") : globalThis;
  const {createModel, createViewer} = node ? require("./model.js") : globalThis;
  const {encodeSlide, decodeSlide} = node ? require("./slide.js") : globalThis;
  const points = ["Gray -2", "Gray -1", "Gray 0", "Gray 1", "Gray 2", "Red", "Blue",
    "Black", "Shoulder", "Toe", "R", "G", "B", "Inset", "Upper", "Lower",
    "81C", "81A", "85B", "82A", "82B", "80A", "81B"];
  const charts = [["Diffusion",73,19], ["Return",149,5], ["Grain",37,53],
    ["Together",257,9], ["Fine",2049,3], ["Large",4097,1]];
  const suite = points.map(name => [name,1,1]).concat(charts);
  const fields = "exposure scattered dyes transmission lightbox lab_scan";
  const fileLimit = 3e-6;

  function ensure(test, message) {
    if (!test) throw new Error(message);
  }

  function keys(obj, names) {
    const list = names.split(" ");
    return obj && typeof obj === "object" && !Array.isArray(obj) &&
      Object.keys(obj).length === list.length && list.every(k => Object.hasOwn(obj, k));
  }

  function triple(v) {
    return Array.isArray(v) && v.length === 3 && [0,1,2].every(i => Number.isFinite(v[i]));
  }

  function validate(stock, vectors) {
    const hash = s => typeof s === "string" && /^[a-f0-9]{64}$/.test(s);
    ensure(keys(vectors, "model stock revision reference profile_sha256 renderers cases") &&
      vectors.model === stock.model && vectors.stock === stock.id && stock.id === "E100" &&
      vectors.revision === stock.revision && stock.revision === 1 &&
      stock.process.id === "E-6" && stock.process.revision === 1 &&
      typeof vectors.reference === "string" && vectors.reference.length && hash(vectors.profile_sha256) &&
      keys(vectors.renderers, "lightbox lab_scan") && Object.values(vectors.renderers).every(hash) &&
      Array.isArray(vectors.cases) && vectors.cases.length === suite.length, "Expected the E100 v1 suite");
    suite.forEach(([name,w,h], i) => {
      const t = vectors.cases[i], point = w === 1;
      ensure(keys(t, "name width height input settings probes") && t.name === name &&
        t.width === w && t.height === h && (point ? triple(t.input) : t.input === "chart"),
        "Invalid case " + name);
      validateSettings(t.settings);
      const x = Math.floor(w/2), y = Math.floor(h/2);
      const positions = point ? [[0,0]] : [[0,0],[1,0],[x-1,y],[x,y],[x+1,y],[x+5,y],[w-1,h-1]];
      ensure(Array.isArray(t.probes) && t.probes.length === positions.length, "Missing or extra probes in " + name);
      positions.forEach(([px,py], j) => {
        const p = t.probes[j];
        ensure(keys(p, "x y " + fields) && p.x === px && p.y === py &&
          fields.split(" ").every(k => triple(p[k])), "Invalid probe in " + name);
      });
    });
  }

  function expose(model, {width, height, input, settings}) {
    const H = new Float64Array(3 * width * height).fill(NaN);
    const cx = Math.floor(width/2), cy = Math.floor(height/2);
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      let rgb = input;
      if (input === "chart") {
        const gain = x >= cx ? 0.125 : 1;
        rgb = [x%17/32*gain, y%13/16*gain, (x+y)%11/16*gain];
        if (x === cx && y === cy) rgb = [32,9,2];
        if (x === 0 && y === 0) rgb = [4,1,0.2];
      }
      model.expose(...rgb, H, 3 * (y * width + x), settings.filter);
    }
    return H;
  }

  function distance(actual, expected) {
    ensure(actual.length === 3 && [0,1,2].every(i => Number.isFinite(actual[i])), "Invalid result triple");
    return Math.max(...expected.map((x, i) => Math.abs(x - actual[i])));
  }

  function observe(viewer, dyes, probe) {
    const transmission = [14,34,54].map(k => viewer.transmission(dyes, 0, k));
    const box = [], scan = [], lightbox = [], lab = [];
    viewer.viewPair(dyes, 0, box, scan);
    viewer.view(dyes, 0, "lightbox", lightbox);
    viewer.view(dyes, 0, "lab_scan", lab);
    return Math.max(distance(transmission, probe.transmission),
      distance(box, probe.lightbox), distance(scan, probe.lab_scan),
      distance(lightbox, probe.lightbox), distance(lab, probe.lab_scan));
  }

  function same(a, b) {
    if (a === b) return true;
    return a && b && typeof a === "object" && typeof b === "object" &&
      Array.isArray(a) === Array.isArray(b) && Object.keys(a).length === Object.keys(b).length &&
      Object.keys(a).every(k => Object.hasOwn(b, k) && same(a[k], b[k]));
  }

  function rejectDamaged(bytes) {
    const wrongModel = bytes.slice(), badPixel = bytes.slice();
    const end = bytes.indexOf(10);
    const line = new TextDecoder().decode(bytes.subarray(0, end));
    wrongModel.set(new TextEncoder().encode(line.replace("fc/slide-1", "fc/slide-0")));
    new DataView(badPixel.buffer).setFloat32(end + 1, NaN, true);
    for (const bad of [bytes.slice(0, -1), wrongModel, badPixel]) {
      try { decodeSlide(bad.buffer); }
      catch { continue; }
      throw new Error("Accepted an invalid slide");
    }
  }

  function exchange(stock, test, dyes) {
    const {width, height, settings, probes, name} = test;
    const bytes = encodeSlide(stock, width, height, settings, dyes);
    const original = bytes.slice();
    if (name === points[0]) rejectDamaged(bytes);
    const slide = decodeSlide(bytes.buffer);
    const {dyes: pixels, ...header} = slide;
    const {model, id, revision, process, credit, base, dye, views} = stock;
    ensure(same(header, {model, id, revision, process: {id: process.id, revision: process.revision},
      credit, width, height, settings, base, dye, views}), name + " header changed");
    const exact = () => pixels.length === dyes.length &&
      pixels.every((d,i) => Object.is(d, Math.fround(dyes[i])));
    ensure(exact(), name + " slide pixels changed");
    const viewer = createViewer(slide);
    let error = 0;
    for (const p of probes) {
      const i = 3 * (p.y * width + p.x);
      error = Math.max(error, observe(viewer, pixels.subarray(i, i + 3), p));
    }
    ensure(exact() && original.every((v,i) => v === bytes[i]), name + " viewing modified the slide");
    return error;
  }

  function run(stock, vectors, report) {
    const model = createModel(stock);
    validate(stock, vectors);
    const spectrum = new Float64Array(81).fill(.18), H = [];
    model.exposeSpectrum(spectrum, null, H);
    ensure(distance(H,[.18,.18,.18]) <= 1e-7, "Flat spectral exposure failed");
    spectrum.fill(0);
    spectrum[54] = 1;
    model.exposeSpectrum(spectrum, null, H);
    ensure(distance(H,[.135920796403,.000001094000,.000008903486]) <= 1e-7,
      "650 nm spectral exposure failed");
    return vectors.cases.map(test => {
      const {name, width, height, settings, probes} = test;
      const chart = test.input === "chart", limit = chart ? 3e-6 : 1e-7;
      const H = expose(model, test), trace = {};
      const dyes = model.processFrame(H, width, height, settings, trace);
      const repeat = model.processFrame(H, width, height, settings);
      ensure([H, trace.scattered, dyes, repeat].every(a =>
        a.length === width * height * 3 && a.every(Number.isFinite)), name + " invalid field");
      ensure(dyes.every((v,i) => Object.is(v, repeat[i])), name + " development changed on repeat");
      let error = 0;
      for (const p of probes) {
        const i = 3 * (p.y * width + p.x);
        const at = field => field.subarray(i, i + 3);
        error = Math.max(error, distance(at(H), p.exposure), distance(at(trace.scattered), p.scattered),
          distance(at(dyes), p.dyes), observe(model, at(dyes), p));
      }
      const reopened = exchange(stock, test, dyes);
      if (report) report(chart, error, reopened);
      return {name, error, limit, passed: error <= limit && reopened <= fileLimit};
    });
  }

  function checkStock(stock, vectors) {
    return run(stock, vectors);
  }

  if (!node) {
    globalThis.checkStock = checkStock;
    return;
  }
  module.exports = {checkStock};
  if (require.main === module) {
    try {
      const decoder = new TextDecoder("utf-8", {fatal: true, ignoreBOM: true});
      const read = file => decoder.decode(require("node:fs").readFileSync(__dirname + "/" + file));
      const stock = parseStock(read("E100.json"));
      const maxima = [0,0,0];
      const results = run(stock, JSON.parse(read("vectors.json")), (chart, error, reopened) => {
        const group = chart ? 1 : 0;
        maxima[group] = Math.max(maxima[group], error);
        maxima[2] = Math.max(maxima[2], reopened);
      });
      const failed = results.filter(r => !r.passed);
      const [point, chart, file] = maxima.map(x => x.toExponential(3));
      console.log(`E100 v1  ${results.length - failed.length}/${results.length} passed`);
      console.log(`Max absolute error  points ${point}  charts ${chart}  reopened ${file}`);
      for (const r of failed) console.error(r.name, "failed");
      if (failed.length) process.exitCode = 1;
    } catch (error) {
      console.error(error.message);
      process.exitCode = 1;
    }
  }
})();
