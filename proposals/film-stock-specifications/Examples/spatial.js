// Film Computer E100 v1. The two passes surround pointwise development.
function spatialExposure(field, width, height, optic, settings) {
  const { gate_mm, diffusion, halation } = settings;
  if (!diffusion && !halation) return;
  const pitch = 1000 * gate_mm / Math.max(width, height);
  const blur = spatialBlur(width, height);
  const f = Math.fround;
  function mix(c, sigma, weight) {
    if (!weight || sigma <= 0.001) return;
    const plane = blur(field, c, sigma);
    const a = f(1 - weight), b = f(weight);
    for (let j = 0, i = c; j < plane.length; j++, i += 3) {
      field[i] = f(field[i] * a) + f(plane[j] * b);
    }
  }
  for (let c = 0; c < 3; c++) {
    const energy = optic.return_fraction[c] * halation;
    mix(c, optic.scatter_um[c] * Math.sqrt(diffusion) / pitch, 1);
    mix(c, optic.tail_um[c] * Math.sqrt(diffusion) / pitch, optic.tail_fraction[c]);
    mix(c, optic.return_um / pitch, 0.76 * energy);
    mix(c, optic.return_um * 2.6 / pitch, 0.24 * energy / (1 - 0.76 * energy));
  }
}

function spatialDyes(field, width, height, optic, settings, maximum) {
  const { gate_mm, diffusion, grain, seed } = settings;
  const pitch = 1000 * gate_mm / Math.max(width, height);
  const f = Math.fround;
  if (diffusion) {
    const blur = spatialBlur(width, height);
    for (let c = 0; c < 3; c++) {
      const plane = blur(field, c, optic.inhibition_um / pitch);
      const gain = f(optic.inhibition[c] * diffusion * 0.08);
      for (let j = 0, i = c; j < plane.length; j++, i += 3) {
        const delta = f(f(field[i] - plane[j]) / f(0.08));
        field[i] += f(gain * f(Math.tanh(delta)));
      }
    }
  }
  if (grain) {
    const taps = areaTaps(optic.grain_um / pitch);
    const noise = philoxPlanes(seed, width * height);
    const tmp = new Float32Array(width * height);
    for (const plane of noise) {
      spatialPass(plane, tmp, width, height, taps, true);
      spatialPass(tmp, plane, width, height, taps, false);
    }
    const common = f(Math.sqrt(optic.correlation)), own = f(Math.sqrt(1 - optic.correlation));
    const amplitude = grain * optic.concentration_rms;
    for (let j = 0; j < width * height; j++) {
      const shared = f(common * noise[3][j]);
      for (let c = 0; c < 3; c++) {
        const i = 3 * j + c;
        const p = Math.min(1, Math.max(0, field[i] / maximum[c]));
        const value = f(shared + f(own * noise[c][j]));
        field[i] += amplitude * Math.sqrt(4 * p * (1 - p)) * value;
      }
    }
  }
  for (let i = 0; i < field.length; i++) {
    field[i] = Math.min(maximum[i % 3], Math.max(0, field[i]));
  }
}

// Reflect through the outer faces of pixels, even on axes shorter than a tap radius.
function spatialPass(src, dst, width, height, taps, vertical, boxWidth = 0) {
  const length = vertical ? height : width;
  const stride = vertical ? width : 1;
  const radius = boxWidth ? (boxWidth - 1) / 2 : taps.length - 1;
  const offset = new Int32Array(length + 2 * radius);
  for (let i = 0; i < offset.length; i++) {
    const j = ((i - radius) % (2 * length) + 2 * length) % (2 * length);
    offset[i] = stride * (j < length ? j : 2 * length - 1 - j);
  }
  const lines = vertical ? width : height;
  for (let line = 0; line < lines; line++) {
    const base = vertical ? line : line * width;
    if (boxWidth) {
      let sum = 0;
      for (let k = 0; k < boxWidth; k++) sum += src[base + offset[k]];
      dst[base] = sum / boxWidth;
      for (let x = 1; x < length; x++) {
        sum += src[base + offset[x + boxWidth - 1]] - src[base + offset[x - 1]];
        dst[base + x * stride] = sum / boxWidth;
      }
      continue;
    }
    for (let x = 0; x < length; x++) {
      const i = base + x * stride, mid = x + radius;
      let sum = src[i] * taps[0];
      for (let k = 1; k <= radius; k++) {
        sum += (src[base + offset[mid - k]] + src[base + offset[mid + k]]) * taps[k];
      }
      dst[i] = sum;
    }
  }
}

function spatialBlur(width, height) {
  const plane = new Float32Array(width * height), tmp = new Float32Array(plane.length);
  function both(taps, verticalFirst = false) {
    spatialPass(plane, tmp, width, height, taps, verticalFirst);
    spatialPass(tmp, plane, width, height, taps, !verticalFirst);
  }
  return function blur(field, c, sigma) {
    for (let j = 0; j < plane.length; j++) plane[j] = field[3 * j + c];
    if (sigma < 0.65) {
      both([1 - sigma * sigma, 0.5 * sigma * sigma]);
    } else if (sigma <= 6) {
      const radius = Math.floor(4 * sigma + 0.5);
      const taps = Array.from({length: radius + 1}, (_, i) => Math.exp(-0.5 * i * i / (sigma * sigma)));
      const sum = taps.slice(1).reduce((a, b) => a + 2 * b, 1);
      both(taps.map(t => t / sum), true);
    } else {
      const size = Math.sqrt(3 * sigma * sigma + 1);
      const lo = 2 * Math.floor((size - 1) / 2) + 1;
      const q = (size * size - lo * lo) / (lo + 1);
      const count = q % 1 === 0.5 ? 2 * Math.round(q / 2) : Math.round(q);
      for (let k = 0; k < 4; k++) {
        const w = lo + (k < count ? 2 : 0);
        spatialPass(plane, tmp, width, height, null, false, w);
        spatialPass(tmp, plane, width, height, null, true, w);
      }
    }
    return plane;
  };
}

// erf power series near zero, Laplace continued fraction for the upper tail.
function spatialErfc(x) {
  const scale = Math.exp(-x * x) / Math.sqrt(Math.PI);
  if (x < 1.5) {
    let sum = 1, term = 1;
    for (let k = 1; term > 1e-17; k++) {
      term *= x * x / (k + 0.5);
      sum += term;
    }
    return 1 - 2 * x * scale * sum;
  }
  let tail = 0;
  for (let k = 128; k > 0; k--) tail = 0.5 * k / (x + tail);
  return scale / (x + tail);
}

// Factor the pixel-area covariance with a real, even DFT. Store the nonnegative half.
function areaTaps(r) {
  const extent = Math.max(12, Math.ceil(10 * r) + 2), n = 8 * extent;
  const t = 0.5 / r, rootPi = Math.sqrt(Math.PI);
  const rms = rootPi / t * (1 - spatialErfc(t)) + Math.expm1(-t * t) / (t * t);
  const primitive = Array.from({length: extent + 2}, (_, k) => {
    const x = k * t;
    return 2 * r * r * (Math.exp(-x * x) - rootPi * x * spatialErfc(x));
  });
  const spectrum = Array.from({length: n / 2 + 1}, (_, i) => {
    let sum = rms;
    for (let k = 1; k <= extent; k++) {
      const cov = primitive[k + 1] - 2 * primitive[k] + primitive[k - 1];
      sum += 2 * cov * Math.cos(2 * Math.PI * i * k / n);
    }
    return Math.sqrt(Math.max(0, sum));
  });
  const taps = Array.from({length: 2 * extent + 1}, (_, i) => {
    let sum = spectrum[0] + (i % 2 ? -1 : 1) * spectrum[n / 2];
    for (let k = 1; k < n / 2; k++) sum += 2 * spectrum[k] * Math.cos(2 * Math.PI * i * k / n);
    return sum / n;
  });
  while (taps.length > 2 && Math.abs(taps[taps.length - 1]) <= taps[0] * 1e-7) taps.pop();
  const norm = taps.reduce((s, v, i) => s + (i ? 2 : 1) * v * v, 0);
  return taps.map(v => v * Math.sqrt(rms / norm));
}

// NumPy SeedSequence for one unsigned 32-bit seed.
function spatialKeys(seed) {
  let key = 0x43b0d7e5;
  function scramble(x, multiplier) {
    x ^= key;
    key = Math.imul(key, multiplier);
    const y = Math.imul(x, key);
    return y ^ (y >>> 16);
  }
  const pool = [seed, 0, 0, 0].map(x => scramble(x, 0x931e8875));
  for (let i = 0; i < 4; i++) {
    for (let j = 0; j < 4; j++) {
      if (i === j) continue;
      const x = Math.imul(0xca01f9dd, pool[j]) - Math.imul(0x4973f715, scramble(pool[i], 0x931e8875));
      pool[j] = x ^ (x >>> 16);
    }
  }
  key = 0x8b51f9dd;
  const words = pool.map(x => BigInt(scramble(x, 0x58f38ded) >>> 0));
  return [words[0] | words[1] << 32n, words[2] | words[3] << 32n];
}

function philoxPlanes(seed, count) {
  const planes = Array.from({length: 4}, () => new Float32Array(count));
  const [key0, key1] = spatialKeys(seed);
  const mask = 0xffffffffffffffffn, f = Math.fround;
  const unit = x => f(Number(x >> 40n) + 0.5) / 16777216;
  function pair(j, k, u, v) {
    const radius = f(Math.sqrt(-2 * f(Math.log(unit(u)))));
    const angle = f(f(2 * Math.PI) * unit(v));
    planes[k][j] = radius * f(Math.cos(angle));
    planes[k + 1][j] = radius * f(Math.sin(angle));
  }
  for (let j = 0; j < count; j++) {
    let a = BigInt(j + 1), b = 0n, c = 0n, d = 0n, k0 = key0, k1 = key1;
    for (let round = 0; round < 10; round++) {
      const p = a * 0xd2e7470ee14c6c93n, q = c * 0xca5a826395121157n;
      a = (q >> 64n) ^ b ^ k0;
      c = (p >> 64n) ^ d ^ k1;
      b = q & mask;
      d = p & mask;
      k0 = (k0 + 0x9e3779b97f4a7c15n) & mask;
      k1 = (k1 + 0xbb67ae8584caa73bn) & mask;
    }
    pair(j, 0, a, b);
    pair(j, 2, c, d);
  }
  return planes;
}

if (typeof module === "object" && module.exports) {
  module.exports = { spatialExposure, spatialDyes };
}
