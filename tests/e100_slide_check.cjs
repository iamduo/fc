// Decode an actual independent slide using the project's external Slide 1 reader.
// Sample both D50 views without loading any stock file, then emit local JSON to stdout.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const spec = path.resolve(process.argv[2]);
const {decodeSlide} = require(path.join(spec, "slide.js"));
const {createViewer} = require(path.join(spec, "model.js"));
const bytes = fs.readFileSync(process.argv[3]);
const buffer = bytes.length === bytes.buffer.byteLength ? bytes.buffer :
  bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length);
const data = decodeSlide(buffer);
assert.equal(data.id, "E100-independent");
assert.equal(data.revision, Number(process.argv[4]));
if (process.argv[3].endsWith("-reader.fcslide")) {
  assert.ok(Math.max(data.width, data.height) <= 960);
}
const viewer = createViewer(data);
const sample = new Float32Array(3), box = new Float64Array(3), scan = new Float64Array(3);
const results = [];
for (let j=0; j<=56; j++) for (let i=0; i<=80; i++) {
  const x = Math.round((data.width-1)*i/80);
  const y = Math.round((data.height-1)*j/56);
  const pos = (y*data.width+x)*3;
  sample.set(data.dyes.subarray(pos, pos+3));
  viewer.viewPair(sample, 0, box, scan);
  assert.ok([...box,...scan].every(v => Number.isFinite(v) && v>=0 && v<=1));
  results.push([x,y,...box,...scan]);
}
process.stdout.write(JSON.stringify({width:data.width,height:data.height,results}));
