// Offline reference study. The input is a finished Film Computer sRGB TIFF.
// Vision models only propose numbers. A human reviews the contact sheet and plan.
const fs = require('node:fs');
const path = require('node:path');
const {createHash} = require('node:crypto');
const sharp = require('sharp');

const version = 1;
const clamp = x => Math.max(0, Math.min(1, x));
const luma = (r, g, b) => .2126*r + .7152*g + .0722*b;
const save = (file, data) => fs.writeFileSync(file, JSON.stringify(data, null, 2) + '\n', {flag: 'wx'});
const read = file => JSON.parse(fs.readFileSync(file, 'utf8'));

// Measure display colours in the same brightness bands across different scenes.
// Use the bottom 1% only to estimate a black point. Never transfer a whole histogram.
function measure(rgb) {
  const bins = Array.from({length: 256}, () => [0, 0, 0, 0]);
  const colors = Array.from({length: 256}, () => [0, 0, 0, 0]);
  for (let i = 0; i < rgb.length; i += 3) {
    const r = rgb[i], g = rgb[i+1], b = rgb[i+2];
    const key = Math.round(luma(r, g, b));
    // Give coloured accents some influence even against a large neutral background.
    const w = 1 + (Math.min(100, Math.max(r,g,b)-Math.min(r,g,b))/45)**2;
    bins[key][3]++;
    colors[key][3] += w;
    for (let c = 0; c < 3; c++) {
      bins[key][c] += rgb[i+c];
      colors[key][c] += w*rgb[i+c];
    }
  }
  const floor = [0, 0, 0];
  const count = rgb.length / 3;
  let left = count * .01;
  for (const bin of bins) {
    if (!bin[3]) continue;
    const n = Math.min(bin[3], left);
    for (let c = 0; c < 3; c++) floor[c] += bin[c] / bin[3] * n / (count * .01);
    left -= n;
    if (left <= 0) break;
  }
  // Triangular windows. Scarce samples shrink toward neutral.
  const cast = [36, 99, 180].map((center, j) => {
    const sums = [0, 0, 0];
    let mass = count * .0003;
    colors.forEach((bin, i) => {
      const w = Math.max(0, 1 - Math.abs(i-center)/[27, 54, 63][j]);
      const y = luma(...bin);
      mass += bin[3] * w;
      for (let c = 0; c < 3; c++) sums[c] += (bin[c] - y) * w;
    });
    return sums.map(x => x / mass);
  });
  return {floor, cast, dark: bins.slice(0, 50).reduce((n, b) => n + b[3], 0) / count};
}

function resolve(refs, plan) {
  const {weights, depth, color} = plan;
  const unit = x => Number.isFinite(x) && x >= 0 && x <= 1;
  const triple = a => Array.isArray(a) && a.length === 3 && a.every(Number.isFinite);
  if (!Array.isArray(refs) || !refs.length || refs.length > 6 ||
      !refs.every(r => triple(r.floor) && unit(r.dark) && Array.isArray(r.cast) &&
        r.cast.length === 3 && r.cast.every(triple)))
    throw Error('Invalid reference measurements');
  if (!Array.isArray(weights) || weights.length !== refs.length ||
      !weights.every(x => Number.isInteger(x) && x >= 0) ||
      weights.reduce((a, b) => a + b, 0) !== 100 || !unit(depth) || !unit(color))
    throw Error('Expected one nonnegative integer weight per reference totaling 100, depth and color in [0, 1]');
  const avg = f => refs.reduce((s, ref, i) => s + weights[i] * f(ref) / 100, 0);
  const floor = [0, 1, 2].map(c => avg(r => r.floor[c]));
  const black = luma(...floor);
  const cast = [0, 1, 2].map(j => [0, 1, 2].map(c => avg(r => r.cast[j][c])));
  return {
    floor: floor.map(v => v / Math.max(255, black * 14)),
    cast: cast.map(triple => {
      const scale = Math.max(255, ...triple.map(x => Math.abs(x)*4));
      return triple.map(x => x/scale);
    }),
    dark: avg(r => r.dark), depth, color, weights,
  };
}

// Build a continuous tone curve and three chroma offsets in sRGB code space.
// These are creative print adjustments, independent of film calibration.
function curve({floor, cast, dark, depth, color}) {
  const table = new Float64Array(65536 * 5);
  const black = luma(...floor);
  for (let i = 0; i < 65536; i++) {
    const x = i / 65535;
    const y = x ** (1 + depth * (.48 + .42*dark));
    const t = y / (y + (1-x)**(1 + depth*.22) * (1 + depth**3*.92));
    const a = clamp((x-.17)/.29), b = clamp((x-.46)/.26);
    const amount = color * clamp(x/.32) * clamp((1-x)/.21);
    for (let c = 0; c < 3; c++) {
      const toe = Math.min(1, 1.55*depth) * (black + Math.min(1, 2*color)*(floor[c]-black));
      const tint = cast[0][c]*(1-a) + cast[1][c]*(a-b) + cast[2][c]*b;
      table[i*5+c] = toe*(1-t) + t + tint*amount;
    }
    table[i*5+3] = (1-.14*color) * ((t+.06)/(x+.06))**.47;
    table[i*5+4] = t + Math.min(1, 1.55*depth)*black*(1-t);
  }
  return table;
}

function grade(src, width, height, look) {
  if (!look.depth && !look.color) return src.slice();
  const table = curve(look);
  const dst = new Uint16Array(src.length);
  for (let y = 0, i = 0; y < height; y++) {
    const v = ((2*y+1)/height-1)**2;
    for (let x = 0; x < width; x++, i+=3) {
      const u = ((2*x+1)/width-1)**2;
      const burn = 1 - .065*look.depth*(u+v)**2;
      const level = luma(src[i], src[i+1], src[i+2]);
      const p = 5 * Math.round(level * burn);
      const sat = table[p+3] * burn / 65535;
      // Reduce the cast when the grade would cancel existing warm/cool contrast.
      const opposition = Math.max(0, (table[p]-table[p+2])*(src[i+2]-src[i])/730);
      const keep = opposition / Math.sqrt(1 + opposition**2) * (1 - .86*look.color);
      const anchor = table[p+4]*keep;
      const r = anchor + table[p]*(1-keep) + sat*(src[i]-level);
      const g = anchor + table[p+1]*(1-keep) + sat*(src[i+1]-level);
      const b = anchor + table[p+2]*(1-keep) + sat*(src[i+2]-level);
      // Scale excess chroma together to the gamut boundary.
      const lo = Math.min(r, g, b), hi = Math.max(r, g, b);
      const mid = luma(r, g, b);
      const k = Math.min(lo < 0 ? mid/(mid-lo) : 1, hi > 1 ? (1-mid)/(hi-mid) : 1);
      dst[i] = Math.round(65535 * clamp(mid + k*(r-mid)));
      dst[i+1] = Math.round(65535 * clamp(mid + k*(g-mid)));
      dst[i+2] = Math.round(65535 * clamp(mid + k*(b-mid)));
    }
  }
  return dst;
}

async function study(base, output, files) {
  if (!files.length || files.length > 6) throw Error('Supply 1 to 6 ordered reference images');
  const layers = [], refs = [];
  for (const [i, file] of [base, ...files].entries()) {
    const proxy = await sharp(file).autoOrient().resize(640, 640, {fit: 'inside'})
      .removeAlpha().toColourspace('srgb').png().toBuffer();
    if (i) refs.push(measure(await sharp(proxy).raw().toBuffer()));
    const left = i ? ((i-1)%3)*360 : 0, top = i ? 590+Math.floor((i-1)/3)*450 : 0;
    const w = i ? 360 : 1080, h = i ? 390 : 530;
    const label = i ? 'REF '+i : 'TARGET';
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="58">
      <text x="${w/2}" y="41" font-family="Helvetica" font-size="38" font-weight="bold"
       text-anchor="middle" fill="white">${label}</text></svg>`;
    layers.push({input: Buffer.from(svg), left, top});
    const input = await sharp(proxy).resize(w-14, h, {fit:'contain', background:'#212121'}).png().toBuffer();
    layers.push({input, left:left+7, top:top+58});
  }
  fs.mkdirSync(output, {mode:0o700});
  const create = {width:1080, height:590+450*Math.ceil(files.length/3), channels:3, background:'#212121'};
  await sharp({create}).composite(layers).png().toFile(path.join(output, 'board.png'));
  save(path.join(output, 'study.json'), {version, sha256: await digest(base), refs});
}

async function digest(file) {
  const hash = createHash('sha256');
  for await (const chunk of fs.createReadStream(file)) hash.update(chunk);
  return hash.digest('hex');
}

async function render(base, output, studyFile, planFile, preview) {
  const {version: format, sha256, refs} = read(studyFile);
  if (format !== version || sha256 !== await digest(base)) throw Error('Study version or target mismatch');
  const plans = read(planFile).looks;
  if (!Array.isArray(plans) || !plans.length || plans.length > 3) throw Error('Expected 1 to 3 reviewed looks');
  const looks = plans.map(p => resolve(refs, p));
  const input = sharp(base).pipelineColourspace('rgb16').toColourspace('rgb16');
  const m = await input.metadata();
  if (m.format !== 'tiff' || m.depth !== 'ushort' || m.channels !== 3 || m.space !== 'rgb16')
    throw Error('Use a 16-bit RGB Film Computer TIFF as target');
  if (preview) input.resize(1280, 1280, {fit:'inside', withoutEnlargement:true});
  const {data, info} = await input.raw({depth:'ushort'}).toBuffer({resolveWithObject:true});
  const src = new Uint16Array(data.buffer, data.byteOffset, data.byteLength/2);
  fs.mkdirSync(output, {mode:0o700});
  for (const [i, look] of looks.entries()) {
    const file = path.join(output, 'look-'+(i+1));
    if (!preview && !look.depth && !look.color) {
      fs.copyFileSync(base, file+'.tif', fs.constants.COPYFILE_EXCL);
      continue;
    }
    const dst = grade(src, info.width, info.height, look);
    const proof = sharp(dst, {raw:info}).pipelineColourspace('rgb16').toColourspace('rgb16');
    if (preview) await proof.png().toFile(file + '.png');
    else await proof.withIccProfile('srgb').tiff({compression:'lzw', predictor:'horizontal'}).toFile(file+'.tif');
  }
  save(path.join(output, 'resolved.json'), {version, sha256, preview, looks});
}

async function main([command, base, output, ...args]) {
  if (command === 'study') return study(base, output, args);
  if (['preview','render'].includes(command) && args.length === 2)
    return render(base, output, args[0], args[1], command === 'preview');
  throw Error('Use study BASE NEW_FOLDER REF... or preview|render BASE NEW_FOLDER STUDY_JSON PLAN_JSON');
}

if (require.main === module) main(process.argv.slice(2)).catch(e => {
  console.error(e.message);
  process.exitCode = 1;
});
module.exports = {measure, resolve, grade, study, render};
