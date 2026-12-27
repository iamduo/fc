// Structural checks for fc/slide-1. The RGB adapter solver checks node feasibility.
(function () {
  "use strict";
  const filters = "81C 81A 85B 82A 82B 80A 81B";
  const finite = Number.isFinite;
  const range = (x, lo, hi) => finite(x) && x >= lo && x <= hi;
  const positive = x => finite(x) && x > 0;
  const nonnegative = x => finite(x) && x >= 0;
  const uint = (x, min = 1) => Number.isInteger(x) && range(x, min, 0xffffffff);
  const density = x => range(x, 0, 16);
  const fraction = x => range(x, 0, 1);
  const identifier = x => typeof x === "string" && /^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(x);
  const label = x => typeof x === "string" && x.length > 0 && !/[\ud800-\udfff]/u.test(x);
  const sum = row => row.reduce((a, b) => a + b, 0);
  const normalized = row => Math.abs(sum(row) - 1) <= 1e-9;

  function vector(a, n, test = finite) {
    if (!Array.isArray(a) || a.length !== n || Object.keys(a).length !== n) return false;
    for (let i = 0; i < n; i++) if (!Object.hasOwn(a, i) || !test(a[i], i)) return false;
    return true;
  }

  function keys(x, list) {
    const names = list.split(" ");
    return x && typeof x === "object" && !Array.isArray(x) &&
      Object.keys(x).length === names.length && names.every(k => Object.hasOwn(x, k));
  }

  function validateSettings(s) {
    if (!keys(s, "gate_mm film_ev warmth tint filter diffusion halation grain seed") ||
        !range(s.gate_mm, 8, 200) || !range(s.film_ev, -3, 3) ||
        !range(s.warmth, -.60, .60) || !range(s.tint, -.45, .45) ||
        !(s.filter === null || filters.split(" ").includes(s.filter)) || !uint(s.seed, 0) ||
        ![s.diffusion, s.halation, s.grain].every(x => range(x, 0, 2)))
      throw new Error("Invalid slide settings");
    return s;
  }

  function checkProcess(p, stock) {
    if (!keys(p, "id revision stock stock_revision knots curves offsets correction strength") ||
        !identifier(p.id) || !uint(p.revision) || p.stock !== stock.id || p.stock_revision !== stock.revision)
      throw new Error("Invalid development process or stock binding");
    const k = p.knots?.length;
    if (!(k >= 3) || !vector(p.knots, k, (x, i) => finite(x) && (!i || x > p.knots[i - 1])) ||
        !vector(p.curves, 3, row => vector(row, k, (x, i) =>
          density(x) && (i ? x <= row[i - 1] : x > 0))))
      throw new Error("Invalid knots or reversal curves");
    if (!vector(p.offsets, 3) || !vector(p.correction, 3, row => vector(row, 2)) || !finite(p.strength))
      throw new Error("Invalid process calibration");
  }

  function checkOptic(o) {
    if (!keys(o, "scatter_um tail_um tail_fraction inhibition return_fraction return_um " +
                 "inhibition_um grain_um concentration_rms correlation") ||
        !vector(o.scatter_um, 3, positive) || !vector(o.tail_um, 3, positive) ||
        !vector(o.tail_fraction, 3, fraction) || !vector(o.inhibition, 3, fraction) ||
        !vector(o.return_fraction, 3, x => range(x, 0, .5)) ||
        !positive(o.return_um) || !positive(o.inhibition_um) || !positive(o.grain_um) ||
        !nonnegative(o.concentration_rms) || !fraction(o.correlation))
      throw new Error("Invalid spatial parameters");
  }

  function checkAdapter(a) {
    if (!keys(a, "d55 observer filters") || !vector(a.d55, 81, positive) || !normalized(a.d55) ||
        !vector(a.observer, 81, row => vector(row, 3) && positive(sum(row))) ||
        ![0, 1, 2].every(c => normalized(a.observer.map(row => row[c]))))
      throw new Error("Invalid D55 adapter");
    if (!keys(a.filters, filters) || !Object.values(a.filters).every(row => vector(row, 81, nonnegative)))
      throw new Error("Invalid filter tables");
  }

  function validateStock(s) {
    if (s?.model !== "fc/slide-1") throw new Error("Unsupported stock model");
    if (!keys(s, "model id revision name iso balance credit sensitivity process optic base dye views adapter") ||
        !identifier(s.id) || !uint(s.revision) || !positive(s.iso) || !label(s.name) || !label(s.balance) ||
        !label(s.credit) || !/[^ ]/.test(s.credit) || /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/.test(s.credit))
      throw new Error("Invalid stock metadata");
    if (!vector(s.sensitivity, 3, row => vector(row, 81, nonnegative) && row.some(positive)))
      throw new Error("Invalid layer sensitivity");
    const observer = rows => vector(rows, 81, row => vector(row, 3, x => range(x, -1, 1)));
    if (!vector(s.base, 81, density) || !vector(s.dye, 3, row => vector(row, 81, density)) ||
        !keys(s.views, "lightbox lab_scan") || !observer(s.views.lightbox) || !observer(s.views.lab_scan))
      throw new Error("Invalid slide optics");
    checkProcess(s.process, s);
    checkOptic(s.optic);
    checkAdapter(s.adapter);
    return s;
  }

  function parseStock(text) {
    if (typeof text !== "string") throw new TypeError("Expected stock JSON text");
    const s = validateStock(JSON.parse(text));
    // Only these six objects can appear. Count member separators outside strings.
    // Any extra member, even with an escaped name, was lost during JSON.parse.
    const objects = [s, s.process, s.optic, s.views, s.adapter, s.adapter.filters];
    const members = objects.reduce((n, o) => n + Object.keys(o).length, 0);
    const tokens = text.replace(/"(?:[^"\\]|\\.)*"/g, "");
    if (tokens.split(":").length - 1 !== members) throw new Error("Duplicate stock key");
    return s;
  }

  const api = {parseStock, validateStock, validateSettings};
  if (typeof module === "object" && module.exports) module.exports = api;
  else Object.assign(globalThis, api);
})();
