const root = document.getElementById('fc-section');
const find = q => root.querySelector(q);
const field = find('.field'), layers = find('.layers'), studio = find('.studio');
const sample = find('.sample'), source = find('.sample img'), spot = find('.sample i');
const records = Array.from(root.querySelectorAll('.record'));
const ruler = find('.ruler canvas'), slider = find('input'), play = find('.play');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const optics = createOptics(model);
const clamp = (x, hi=1) => Math.max(0, Math.min(x, hi));
const nm = k => 380+5*k;
let running = !reduced.matches, band = running ? 40 : 80, sampleAt = null;
let x0, y0, scale, density, last = 0, handle = 0, dirty = true;
let analysis, probe, exposure, tile, pixels, sourceBytes, full;

// Each projected point is in the 104 × 52 coordinate system of the studio plate.
function project(frame, u, v) {
  const [a,b,c] = frame;
  return [x0+scale*(a[0]+(b[0]-a[0])*u+(c[0]-a[0])*v),
          y0+scale*(a[1]+(b[1]-a[1])*u+(c[1]-a[1])*v)];
}

function layout() {
  const w = root.clientWidth, h = root.clientHeight;
  if (!w || !h) return;
  const portrait = w/h<=1.2;
  const foot = find('footer').offsetTop, inset = find('header').offsetLeft;
  const above = portrait ? find('.original').offsetTop+find('.original').offsetHeight+8 : .025*h;
  const room = foot-above;
  scale = Math.min(room/48, w/(portrait ? 64 : 89));
  x0 = portrait ? Math.max(inset+22*scale,.39*w) : w*.5;
  y0 = above+room*.5;
  const start = x0+scale*20.9;
  const labelWidth = records[0].firstElementChild.offsetHeight*4.28;
  const left = Math.min(w-Math.max(8,inset*.55)-labelWidth,
                        Math.max(start+12,portrait ? w*.797 : w*.804));
  records.forEach((row,i) => {
    const [,y] = project(frames[i],1,.76);
    row.style.left = left+'px';
    row.style.top = y-row.firstElementChild.offsetHeight*.5+'px';
    row.style.setProperty('--reach', Math.max(0,left-start-row.firstElementChild.offsetHeight*.85)+'px');
  });

  density = Math.min(Math.max(1.5,devicePixelRatio),3,Math.sqrt(8600000/(w*h)));
  for (const canvas of [field,layers,ruler]) {
    canvas.width = Math.round(canvas.clientWidth*density);
    canvas.height = Math.round(canvas.clientHeight*density);
  }
  // Extend only the outside edge of the seamless studio sweep.
  const ctx = field.getContext('2d',{alpha:false});
  ctx.setTransform(density,0,0,density,0,0);
  const leftEdge = x0-scale*52, topEdge = y0-scale*26;
  const sw = studio.naturalWidth, sh = studio.naturalHeight;
  const xx = [[0,1,0,leftEdge],[0,sw,leftEdge,104*scale],[sw-1,1,x0+52*scale,w-x0-52*scale]];
  const yy = [[0,1,0,topEdge],[0,sh,topEdge,52*scale],[sh-1,1,y0+26*scale,h-y0-26*scale]];
  // Overlap the stretched border by a device pixel to avoid a dark seam
  // from fractional coverage. Keep the central projection exact.
  const bleed = 1/density;
  for (const [sx,dx,x,width] of xx) for (const [sy,dy,y,height] of yy) {
    if (width<=0 || height<=0 || (dx===sw && dy===sh)) continue;
    ctx.drawImage(studio,sx,sy,dx,dy,x-bleed,y-bleed,width+2*bleed,height+2*bleed);
  }
  ctx.drawImage(studio,leftEdge,topEdge,104*scale,52*scale);
  dirty = true;
  request();
}

// All three records use the same photographic scale. The slight toning and
// the opacity of the overlay are display conventions for a latent image.
const tone = [[.99,.96,.91],[.935,.98,.96],[.918,.96,1]];
const gray = Float32Array.from({length:16384},(_,j) => 1+267*(j/(j+.29*2048))**.74);
function prepare() {
  const image = document.createElement('canvas');
  image.width = Math.min(960,source.naturalWidth);
  image.height = Math.round(image.width*2/3);
  tile = image.getContext('2d',{willReadFrequently:true});
  tile.imageSmoothingQuality = 'high';
  tile.drawImage(source,0,0,image.width,image.height);
  pixels = tile.getImageData(0,0,image.width,image.height);
  sourceBytes = pixels.data.slice();
  analysis = optics.integrate(sourceBytes);
  exposure = new Float32Array(image.width*image.height);
  full = [0,1,2].map(c => analysis.at(c,80,new Float32Array(exposure.length)));
  updateProbe();
}

function expose(ctx,frame,c,k) {
  const [r,g,b] = tone[c], dst = pixels.data, total = full[c];
  const mean = analysis.fraction(c,k);
  analysis.at(c,k,exposure);
  for (let i=0,j=0;i<total.length;i++,j+=4) {
    const h = exposure[i], value = gray[Math.min(16383,(h*2048)|0)];
    const t = total[i] ? h/total[i] : mean;
    dst[j] = r*value;
    dst[j+1] = g*value;
    dst[j+2] = b*value;
    dst[j+3] = 240*Math.sqrt(t);
  }
  tile.putImageData(pixels,0,0);
  const [a,b1,c1] = frame, sx = scale/pixels.width, sy = scale/pixels.height;
  ctx.transform((b1[0]-a[0])*sx,(b1[1]-a[1])*sx,(c1[0]-a[0])*sy,(c1[1]-a[1])*sy,
                x0+a[0]*scale,y0+a[1]*scale);
  ctx.drawImage(tile.canvas,0,0);
}

function drawLayers(k) {
  const ctx = layers.getContext('2d');
  ctx.setTransform(density,0,0,density,0,0);
  ctx.clearRect(0,0,root.clientWidth,root.clientHeight);
  ctx.imageSmoothingQuality = 'medium';
  frames.forEach((frame,i) => {
    ctx.save();
    expose(ctx,frame,2-i,k);
    ctx.restore();
  });
  if (!sampleAt) return;
  const points = frames.map(frame => project(frame,...sampleAt));
  const [x,y] = points[0];
  ctx.strokeStyle = 'rgba(26,25,22,.6)';
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(x,y-2.6*scale);
  ctx.lineTo(x,points[2][1]);
  ctx.stroke();
  ctx.lineWidth = 1;
  ctx.strokeStyle = '#fffcf4';
  ctx.stroke();
  for (const [u,v] of points) {
    ctx.beginPath();
    ctx.arc(u,v,4,0,Math.PI*2);
    ctx.fillStyle = '#232220';
    ctx.fill();
    ctx.stroke();
  }
}

// Chromaticity from the existing observer, clipped to the screen gamut.
// The ticks indicate samples, not an estimate of their radiant power.
const colors = model.d55.map((_,i) => {
  const rgb = model.d50View.map(row => row[i]);
  const peak = Math.max(...rgb,1e-15);
  return rgb.map(x => Math.round(34+160*clamp(x/peak)**.45));
});
function graduation(k) {
  const ctx = ruler.getContext('2d'), w = ruler.clientWidth, h = ruler.clientHeight;
  ctx.setTransform(density,0,0,density,0,0);
  ctx.clearRect(0,0,w,h);
  const unit = (w-16)/80, pitch = w>500 ? 10 : w>270 ? 20 : 40;
  const y = Math.max(20,h*.40), size = clamp(w*.013,18);
  ctx.font = Math.max(11,size)+'px ui-monospace,Menlo,monospace';
  ctx.textAlign = 'center';
  ctx.textBaseline = 'middle';
  for (let i=0;i<=80;i++) {
    const x = 8+unit*i, long = (i-4)%pitch===0;
    const [r,g,b] = colors[i];
    if (i<k) {
      ctx.fillStyle = 'rgb('+r+','+g+','+b+')';
      ctx.fillRect(x,y,unit*Math.min(k-i,1)+.24,2.5);
    } else {
      ctx.fillStyle = '#26252142';
      ctx.fillRect(x,y,i===80?0:unit+.24,1);
    }
    if (unit>=4 || i%2===0) {
      ctx.fillStyle = long ? '#393933' : '#26252177';
      ctx.fillRect(x,y-(long ? 10 : (i%2 ? 3 : 5))-3,1,long ? 10 : (i%2 ? 3 : 5));
    }
    if (long && x>10 && x<w-10) {
      ctx.fillStyle = '#41413b';
      ctx.fillText(nm(i),x,y+h*.34);
    }
  }
  const x = 8+unit*k;
  ctx.fillStyle = '#161614';
  ctx.fillRect(x-1,y-16,2,21);
  ctx.beginPath();
  ctx.moveTo(x-4,y-19);
  ctx.lineTo(x+4,y-19);
  ctx.lineTo(x,y-13);
  ctx.fill();
}

function updateProbe() {
  if (!analysis) return;
  if (dwell>3) dwell = 0;
  probe = null;
  find('.records').setAttribute('aria-label',sampleAt ? 'Stops relative to 18% gray' : 'Share of each record’s full-spectrum exposure');
  spot.hidden = !sampleAt;
  sample.setAttribute('aria-pressed', String(!!sampleAt));
  find('.legend span').textContent = sampleAt ? 'Spot' : 'Source';
  if (sampleAt) {
    const [u,v] = sampleAt;
    spot.style.left = u*100+'%';
    spot.style.top = v*100+'%';
    const i = Math.min(pixels.width-1, Math.floor(u*pixels.width));
    const j = Math.min(pixels.height-1, Math.floor(v*pixels.height));
    const start = (i+j*pixels.width)*4;
    probe = optics.trace(sourceBytes.subarray(start,start+3));
  }
  dirty = true;
  request();
}

// For a spot, report its exposure in stops against the model's 0.18
// reference. This preserves differences even at the end of the sweep.
function reading(c,k) {
  if (!probe) return (analysis.fraction(c,k)*100).toFixed(1)+'%';
  const bands = probe.contributions[c], j = Math.floor(k);
  let sum = (k-j)*(bands[j+1] || 0);
  for (let i=0;i<=j;i++) sum += bands[i];
  if (sum<=0) return '−∞ EV';
  const stops = Math.round(10*Math.log2(sum/.18))/10;
  return (stops>0 ? '+' : stops<0 ? '−' : '')+Math.abs(stops).toFixed(1)+' EV';
}

function readout(k,announce) {
  const values = records.map((row,i) => {
    const value = reading(2-i,k);
    row.lastElementChild.textContent = value;
    return row.firstElementChild.textContent+' '+value;
  });
  const limit = Math.round(nm(k));
  find('footer strong').textContent = limit;
  slider.value = nm(Math.round(k));
  slider.setAttribute('aria-valuetext','380 through '+limit+' nanometres');
  play.setAttribute('aria-label',running ? 'Pause' : 'Play');
  if (announce && !drag) find('.status').textContent = (sampleAt?'Sample':'Whole frame')+
    ', through '+limit+' nanometres, '+values.join(', ');
  graduation(k);
}

let dwell = 0;
function paint(now) {
  handle = 0;
  if (!analysis || !scale || document.hidden) return;
  if (running && !dirty && now-last<1000/30-1) { request(); return; }
  const elapsed = last ? clamp((now-last)/1000,.12) : 0;
  last = now;
  if (running && !dirty) {
    if (band<80) {
      const speed = band<8 || band>61 ? 11 : 3.6;
      band = Math.min(80,band+elapsed*speed);
    } else {
      dwell += elapsed;
      if (dwell<3) { request(); return; }
      layers.style.opacity = clamp(1-(dwell-3)/1.3);
      if (dwell<4.3) { request(); return; }
      band = dwell = 0;
    }
  }
  layers.style.opacity = 1;
  drawLayers(band);
  readout(band,dirty);
  if (dirty) root.classList.add('ready');
  dirty = false;
  if (running) request();
}
function request() {
  if (!handle && !document.hidden) handle = requestAnimationFrame(paint);
}
function change() {
  dirty = true;
  dwell = last = 0;
  request();
}

play.addEventListener('click',() => {
  running = !running;
  if (running && band>=80) band = 0;
  change();
});
slider.addEventListener('input',() => {
  running = false;
  band = (slider.valueAsNumber-380)/5;
  change();
});
let drag;
function coordinates(event) {
  const rect = sample.getBoundingClientRect();
  return [clamp((event.clientX-rect.left)/rect.width),clamp((event.clientY-rect.top)/rect.height)];
}
sample.addEventListener('pointerdown',event => {
  if (!event.isPrimary || event.button!==0) return;
  sample.setPointerCapture(event.pointerId);
  const next = coordinates(event);
  const near = sampleAt && Math.hypot((next[0]-sampleAt[0])*sample.clientWidth,
                                      (next[1]-sampleAt[1])*sample.clientHeight)<12;
  drag = {id:event.pointerId,near,x:event.clientX,y:event.clientY};
  if (!near) { sampleAt = next; updateProbe(); }
});
sample.addEventListener('pointermove',event => {
  if (!drag || event.pointerId!==drag.id || Math.hypot(event.clientX-drag.x,event.clientY-drag.y)<3) return;
  drag.near = false;
  sampleAt = coordinates(event);
  updateProbe();
});
sample.addEventListener('pointerup',event => {
  if (!drag || event.pointerId!==drag.id) return;
  if (drag.near) sampleAt = null;
  drag = null;
  updateProbe();
});
sample.addEventListener('lostpointercapture',() => { drag = null; });
sample.addEventListener('click',event => {
  if (event.detail) return;
  sampleAt = sampleAt ? null : [.56,.69];
  updateProbe();
});
root.addEventListener('keydown',event => {
  if (event.key==='Escape' && sampleAt) {
    sampleAt = null;
    updateProbe();
  } else if (event.target===sample && event.key.startsWith('Arrow')) {
    event.preventDefault();
    const [u,v] = sampleAt || [.56,.69];
    const step = event.shiftKey ? .1 : .01;
    sampleAt = [clamp(u+step*((event.key==='ArrowRight')-(event.key==='ArrowLeft'))),
                clamp(v+step*((event.key==='ArrowDown')-(event.key==='ArrowUp')))];
    updateProbe();
  }
});
document.addEventListener('visibilitychange',() => { last = 0; request(); });
reduced.addEventListener('change',event => {
  if (event.matches) { running = false; change(); }
});
Promise.all([studio.decode(),source.decode()]).then(() => {
  prepare();
  new ResizeObserver(layout).observe(root);
  layout();
}).catch(error => {
  const message = find('[role=alert]');
  message.hidden = false;
  message.textContent = 'Unable to load the film study. '+error.message;
});
