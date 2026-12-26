const assert = require('node:assert/strict');
const { params, probes } = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
const optics = require('./optics.js')(params);

const rgba = new Uint8ClampedArray(probes.flatMap(rgb => [...rgb, 255]));
const results = params.meshes.map((mesh, variant) => {
  const frames = optics.render(rgba, variant);
  return probes.map((rgb, i) => {
    const trace = optics.trace(rgb, variant);
    assert.deepEqual(trace.input, rgb);
    for (let k = 0; k < 81; k++) {
      assert.equal(optics.band(rgb, variant, k), trace.power[k]);
    }
    for (const key of ['negative', 'print']) {
      const pixel = frames[key].slice(4*i, 4*i+4);
      assert.deepEqual(Array.from(pixel), [...trace[key], 255]);
    }
    const {input, contributions, transmitted, transmission, ...output} = trace;
    for (const [c, row] of contributions.entries()) {
      assert.equal(row.reduce((sum, x) => sum+x, 0), trace.exposure[c]);
      const paper = transmitted.reduce((sum, x, k) => sum+x*optics.paperSensitivity[c][k], 0);
      assert.equal(paper, trace.paperExposure[c]);
    }
    return {...output, transmission:Array.from(transmission)};
  });
});

// The exposure viewer only ships the first prior. Test inclusive band sums,
// fractional sweeps, and the aggregate ratio independently of the fast path.
const viewer = require('./optics.js')({...params, meshes:params.meshes.slice(0,1)});
const frame = viewer.integrate(rgba);
const black = viewer.integrate(new Uint8ClampedArray([0,0,0,255]));
const traces = probes.map(rgb => optics.trace(rgb));
const output = new Float32Array(probes.length);
for (let c=0;c<3;c++) {
  const full = traces.reduce((sum,tr) => sum+tr.exposure[c],0);
  const running = new Float64Array(probes.length);
  for (let k=0;k<81;k++) {
    traces.forEach((tr,i) => { running[i] += tr.contributions[c][k]; });
    for (const t of k===80 ? [0] : [0,.375]) {
      frame.at(c,k+t,output);
      let sum = 0;
      for (let i=0;i<traces.length;i++) {
        const expected = running[i]+t*(traces[i].contributions[c][k+1] ?? 0);
        assert.ok(Math.abs(output[i]-expected) <= 2e-7*expected + 1e-12,
                  `exposure for pixel ${i}, channel ${c}, band ${k+t}`);
        sum += expected;
      }
      assert.ok(Math.abs(frame.fraction(c,k+t)-sum/full) < 1e-12);
    }
  }
  assert.equal(black.fraction(c,80),0);
  black.at(c,80,output);
  assert.equal(output[0],0);
}
process.stdout.write(JSON.stringify(results));
