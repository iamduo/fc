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
process.stdout.write(JSON.stringify(results));
