const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const sharp = require('sharp');
const {measure, resolve, grade, study, render} = require('../research/reference_looks.cjs');

const amber = measure([13, 8, 12, 145, 85, 50, 216, 184, 145]);
const blue = measure([2, 4, 16, 45, 100, 136, 134, 172, 200]);
const plan = {weights:[100, 0], depth:.65, color:.75};

test('reference order and weights affect palette, zero weight has no influence', () => {
  const a = resolve([amber, blue], plan);
  assert.deepEqual(a, resolve([amber, amber], plan));
  const b = resolve([blue, amber], plan);
  assert.ok(a.cast[1][0] > 0 && b.cast[1][0] < 0);
  assert.ok(a.floor[0] > a.floor[1] && b.floor[0] < b.floor[1]);
});

test('reject incomplete, nonfinite, negative or over-budget proposals', () => {
  assert.throws(() => resolve([amber, {...blue, dark:-1}], plan));
  for (const wrong of [{weights:[100]}, {weights:[99,0]}, {weights:[101,-1]},
    {weights:[.5,99.5]}, {depth:NaN}, {depth:1.01}, {color:-.1}, {color:"1"}])
    assert.throws(() => resolve([amber, blue], {...plan, ...wrong}));
});

test('identity, deterministic rendering and fine tonal steps', () => {
  const src = Uint16Array.from({length:4096*3}, (_, i) => Math.floor(i/3)*16);
  const look = resolve([amber, blue], plan);
  const image = grade(src, 4096, 1, look);
  assert.deepEqual(grade(src, 4096, 1, look), image);
  assert.deepEqual(grade(src, 4096, 1, {...look, color:0, depth:0}), src);
  assert.ok(new Set(image).size > 4096);
  assert.ok(image[0] > 0 && image[1] > 0);
});

test('frozen study can render without the references and rejects a different target', async t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'fc-looks-'));
  t.after(() => fs.rmSync(dir, {recursive:true, force:true}));
  const file = name => path.join(dir, name);
  const raw = {width:128, height:32, channels:3};
  const src = Uint16Array.from({length:128*32*3}, (_, i) => Math.floor(i/3)*16);
  await sharp(src, {raw}).toColourspace('rgb16').tiff({compression:'lzw'}).toFile(file('base.tif'));
  await sharp({create:{...raw, background:'#de953b'}}).png().toFile(file('ref.png'));
  await study(file('base.tif'), file('study'), [file('ref.png')]);
  fs.unlinkSync(file('ref.png'));
  fs.writeFileSync(file('plan.json'), JSON.stringify({looks:[
    {...plan, weights:[100]}, {weights:[100], depth:0, color:0}
  ]}));
  const run = (base, dest) => render(file(base), file(dest), file('study/study.json'), file('plan.json'), false);
  await assert.rejects(run('study/board.png', 'mismatch'), /mismatch/);
  await run('base.tif', 'output');
  await assert.rejects(run('base.tif', 'output'), /EEXIST/);
  assert.deepEqual(fs.readFileSync(file('output/look-2.tif')), fs.readFileSync(file('base.tif')));
  const result = sharp(file('output/look-1.tif'));
  const m = await result.metadata();
  assert.deepEqual([m.width, m.height, m.depth, m.hasProfile], [128,32,'ushort',true]);
  const pixels = await result.toColourspace('rgb16').raw({depth:'ushort'}).toBuffer();
  assert.ok(new Set(new Uint16Array(pixels.buffer, pixels.byteOffset, pixels.length/2)).size > 1024);
});
