"use strict";
const byId = id => document.getElementById(id);
const text = (id, value) => { byId(id).textContent = value; };
const stock = parseStock(byId("stock").textContent);
const vectors = JSON.parse(byId("vectors").textContent);
const model = createModel(stock);
const wave = Array.from({length:81}, (_,k) => 380 + 5*k);
const canvas = byId("picture");
const ctx = canvas.getContext("2d", {willReadFrequently: true});
const ev = byId("ev");
const samplePoint = [0, 0, 0];

let frame, selected, result, original = false, mode = "lightbox";
let loading = 0, job = 0, delay;
const fmt = x => (x > 0 ? "+" : "") + x.toFixed(1) + " EV";
const percent = x => (100 * x).toFixed(2) + "%";
const labels = {lightbox: "Lightbox", lab_scan: "Lab Scan"};
const luminance = rgb => luma.reduce((s, y, i) => s + y * rgb[i], 0);
const encode = x => Math.round(255 * (x <= .0031308 ? 12.92*x : 1.055*x**(1/2.4) - .055));
const decode = Array.from({length: 256}, (_, b) => {
  const v = b / 255;
  return v <= .04045 ? v / 12.92 : ((v+.055)/1.055)**2.4;
});

// Browser images are display-referred. Match the SDR expansion in photo._rendered.
function photoFrame(image) {
  const scale = Math.min(1, 960 / Math.max(image.naturalWidth, image.naturalHeight));
  const width = Math.max(1, Math.round(image.naturalWidth * scale));
  const height = Math.max(1, Math.round(image.naturalHeight * scale));
  const buffer = document.createElement("canvas");
  buffer.width = width;
  buffer.height = height;
  const c = buffer.getContext("2d");
  c.fillStyle = "white";
  c.fillRect(0, 0, width, height);
  c.drawImage(image, 0, 0, width, height);
  const source = c.getImageData(0, 0, width, height);
  const rgb = new Float64Array(width * height * 3);
  for (let i = 0, k = 0; i < rgb.length; i += 3, k += 4) {
    const r = decode[source.data[k]], g = decode[source.data[k+1]], b = decode[source.data[k+2]];
    const y = .2126*r + .7152*g + .0722*b;
    const a = y <= .18 ? 1 : (.18 + (y-.18)*.82 / Math.max(1-y,.14)) / y;
    rgb[i]   = (.6274039*r + .3292830*g + .0433131*b)*a;
    rgb[i+1] = (.0690973*r + .9195404*g + .0113623*b)*a;
    rgb[i+2] = (.0163914*r + .0880133*g + .8955953*b)*a;
  }
  return {width, height, source, rgb, reader:model, settings:{...defaults}};
}

const fields = Object.keys(defaults).filter(key => key !== "film_ev");
function setControls(settings) {
  ev.value = settings.film_ev;
  for (const key of fields) byId(key).value = settings[key] ?? "";
}

function applyControls() {
  if (!frame || frame.dyes) return;
  const settings = {film_ev:+ev.value};
  for (const key of fields) {
    const field = byId(key);
    settings[key] = key === "filter" ? field.value || null : field.valueAsNumber;
  }
  try {
    validateSettings(settings);
  } catch {
    text("message", "Enter a value within each field’s range.");
    ++job;
    clearTimeout(delay);
    canvas.setAttribute("aria-busy", "false");
    byId("save").disabled = true;
    return;
  }
  text("message","");
  frame.settings = settings;
  if (!frame.exposure || frame.filter !== settings.filter) {
    const {rgb} = frame;
    frame.filter = settings.filter;
    frame.exposure = new Float64Array(rgb.length);
    for (let i=0; i<rgb.length; i+=3)
      model.expose(rgb[i],rgb[i+1],rgb[i+2],frame.exposure,i,frame.filter);
    frame.draft = draft(frame);
    model.expose(.18,.18,.18,samplePoint,0,frame.filter);
  }
  develop();
}

// A low-resolution draft keeps scrubbing responsive. Always save the full preview grid.
function draft(f) {
  const step = Math.ceil(Math.max(f.width, f.height)/240);
  const width = Math.ceil(f.width/step), height = Math.ceil(f.height/step);
  const exposure = new Float64Array(3*width*height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const k = 3*(y*step*f.width+x*step);
      exposure.set(f.exposure.subarray(k,k+3), 3*(y*width+x));
    }
  }
  return {width, height, exposure, reader:model};
}

function display() {
  if (!frame) return;
  const image = original ? frame.source : result?.[mode];
  if (image) {
    canvas.width = image.width;
    canvas.height = image.height;
    ctx.putImageData(image, 0, 0);
  }
  byId("original").setAttribute("aria-pressed", original);
  text("original", original ? "Show slide" : "Show original");
  text("filmView", original ? "ORIGINAL" : "D50  /  " + labels[mode].toUpperCase());
  text("frameEV", original ? "INPUT" : fmt(frame.settings.film_ev));
  text("viewHint", mode === "lightbox"
    ? "The bare D50 lamp sets white. The film base keeps its tint and absorbs some light."
    : "Clear film sets white. The same dyes now appear brighter under the same D50 lamp.");
  for (const id in labels) byId(id).setAttribute("aria-pressed", id === mode);
  inspect();
}

async function render(f, token, quick) {
  const {width, height, exposure, reader} = f;
  const settings = quick ? {...frame.settings, diffusion:0, halation:0, grain:0} : frame.settings;
  const raw = f.dyes || model.processFrame(exposure, width, height, settings);
  // Render the exact values that would be saved, even with spatial passes disabled.
  const dyes = raw instanceof Float32Array ? raw : new Float32Array(raw);
  const box = new Float32Array(dyes.length), scan = new Float32Array(dyes.length);
  const lightbox = new ImageData(width, height), lab_scan = new ImageData(width, height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const i = (y*width+x)*3, k = (y*width+x)*4;
      reader.viewPair(dyes, i, box, scan);
      for (let c = 0; c < 3; c++) {
        lightbox.data[k+c] = encode(box[i+c]);
        lab_scan.data[k+c] = encode(scan[i+c]);
      }
      lightbox.data[k+3] = lab_scan.data[k+3] = 255;
    }
    if (!quick && y%48 === 47) {
      await new Promise(resolve => setTimeout(resolve, 0));
      if (token !== job) return;
    }
  }
  result = {dyes, width, height, lightbox, lab_scan};
  if (!quick) {
    byId("save").disabled = false;
    canvas.setAttribute("aria-busy", "false");
  }
  display();
}

function develop() {
  if (!frame) return;
  const token = ++job;
  clearTimeout(delay);
  original = false;
  text("evValue", fmt(frame.settings.film_ev));
  byId("save").disabled = true;
  canvas.setAttribute("aria-busy", "true");
  if (frame.draft) {
    render(frame.draft, token, true);
    delay = setTimeout(() => render(frame, token, false), 120);
  } else {
    render(frame, token, false);
  }
}

function positionMarker() {
  byId("marker").hidden = !selected || original;
  if (!selected || original) return;
  const {width, height} = canvas.getBoundingClientRect();
  byId("marker").style.left = canvas.offsetLeft + (selected.x+.5)*width/frame.width + "px";
  byId("marker").style.top = canvas.offsetTop + (selected.y+.5)*height/frame.height + "px";
}
new ResizeObserver(positionMarker).observe(canvas);

function inspect() {
  if (!frame || !result) return;
  const values = [], rgb = [], observer = frame.reader;
  if (selected) {
    const x = Math.floor(selected.x*result.width/frame.width);
    const y = Math.floor(selected.y*result.height/frame.height);
    const i = 3*(y*result.width+x);
    values.push(...result.dyes.subarray(i, i+3));
  } else model.develop(samplePoint, 0, frame.settings, values);
  observer.view(values, 0, mode, rgb);
  positionMarker();
  text("point", selected ? "Pixel " + (selected.x+1) + " × " + (selected.y+1) : "18% gray");
  byId("gray").hidden = !selected || !!frame.dyes;
  text("probeHint", selected ? "The values describe the slide. Switching views changes only the display."
    : "Select a point in the photograph to inspect its dyes and the light they transmit.");
  ["cyan","magenta","yellow"].forEach((id, i) => text(id, values[i].toFixed(3)));
  text("light", percent(luminance(rgb)));
  text("viewName", labels[mode]);
  byId("patch").style.background = "rgb(" + rgb.map(encode).join(",") + ")";
  const j = +byId("lambda").value;
  const trans = wave.map((_, i) => observer.transmission(values, 0, i));
  const readout = wave[j] + " nm  ·  " + percent(trans[j]);
  text("probeValue", readout);
  byId("lambda").setAttribute("aria-valuetext", readout);
  byId("curve").innerHTML = trans.map((t, i) => {
    const h = Math.max(.7,100*t);
    const hue = Math.max(0,Math.min(275, 275 - (i-6)*4.6));
    return '<rect x="'+(i*5)+'" y="'+(100-h)+'" width="4" height="'+h+'" fill="hsl('+hue+',70%,48%)"/>';
  }).join("") + '<path stroke="currentColor" stroke-width="1.6" d="M'+(5*j+2)+' 0v100"/>';
}

canvas.addEventListener("click", e => {
  if (!frame) return;
  const rect = canvas.getBoundingClientRect();
  selected = {x:Math.min(frame.width-1, Math.max(0,Math.floor((e.clientX-rect.left)*frame.width/rect.width))),
              y:Math.min(frame.height-1, Math.max(0,Math.floor((e.clientY-rect.top)*frame.height/rect.height)))};
  original = false;
  display();
});
canvas.addEventListener("keydown", e => {
  if (!frame || !["ArrowLeft","ArrowRight","ArrowUp","ArrowDown"].includes(e.key)) return;
  e.preventDefault();
  const delta = e.shiftKey ? 10 : 1;
  selected ??= {x:Math.floor(frame.width/2), y:Math.floor(frame.height/2)};
  const dx = (e.key === "ArrowRight") - (e.key === "ArrowLeft");
  const dy = (e.key === "ArrowDown") - (e.key === "ArrowUp");
  selected.x = Math.min(frame.width-1, Math.max(0, selected.x+dx*delta));
  selected.y = Math.min(frame.height-1, Math.max(0, selected.y+dy*delta));
  original = false;
  display();
});
byId("gray").onclick = () => { selected = null; inspect(); };
byId("lambda").oninput = inspect;
byId("original").onclick = () => { original = !original; display(); };
for (const view in labels) byId(view).onclick = () => { mode = view; original = false; display(); };
ev.oninput = applyControls;
byId("parameters").onchange = applyControls;
byId("reset").onclick = () => { setControls(defaults); applyControls(); };
document.querySelectorAll("[data-ev]").forEach(button => {
  button.onclick = () => { ev.value = button.dataset.ev; applyControls(); };
});

async function openFrame(file) {
  const request = ++loading;
  let url, next;
  try {
    if (file && /\.fcslide$/i.test(file.name)) {
      if (file.size > 960*960*12+65537) throw new Error();
      next = decodeSlide(await file.arrayBuffer());
      if (next.width>960 || next.height>960) throw new Error();
      next.reader = createViewer(next);
    } else {
      const image = new Image();
      image.src = file ? (url = URL.createObjectURL(file)) : example;
      await image.decode();
      next = photoFrame(image);
    }
    if (request !== loading) return;
    frame = next;
    canvas.style.width = Math.min(100, 100 * frame.width / frame.height / 1.5) + "%";
    result = null;
    const frozen = !!frame.dyes;
    selected = frozen ? {x:Math.floor(frame.width/2), y:Math.floor(frame.height/2)} : null;
    setControls(frame.settings);
    byId("parameters").disabled = frozen;
    ev.disabled = frozen;
    byId("fixed").hidden = !frozen;
    byId("sample").hidden = !file;
    byId("original").hidden = frozen;
    byId("save").hidden = frozen;
    document.querySelectorAll("[data-ev]").forEach(b => b.disabled = frozen);
    text("message", frozen ? frame.id + " · Slide opened from its stored dyes." : "");
    text("frame", frozen ? "SLIDE" : file ? "02  A" : "01  A");
    if (frozen) develop();
    else applyControls();
  } catch {
    if (request === loading) text("message", "Couldn’t open this file. Choose a JPEG, PNG, WebP or Slide 1 .fcslide up to 960 px per side.");
  } finally {
    if (url) URL.revokeObjectURL(url);
  }
}
byId("open").onclick = () => byId("file").click();
byId("file").onchange = e => {
  const file = e.target.files[0];
  if (file) openFrame(file);
  e.target.value = "";
};
byId("sample").onclick = () => openFrame();
document.addEventListener("dragover", e => { e.preventDefault(); byId("drop").classList.add("drag"); });
document.addEventListener("dragleave", e => { if (!e.relatedTarget) byId("drop").classList.remove("drag"); });
document.addEventListener("drop", e => {
  e.preventDefault();
  byId("drop").classList.remove("drag");
  if (e.dataTransfer.files[0]) openFrame(e.dataTransfer.files[0]);
});

function download(name, contents, type) {
  const anchor = document.createElement("a");
  anchor.href = URL.createObjectURL(new Blob([contents], {type}));
  anchor.download = name;
  anchor.click();
  setTimeout(() => URL.revokeObjectURL(anchor.href), 30000);
}
byId("save").onclick = () => {
  const bytes = encodeSlide(stock, frame.width, frame.height, frame.settings, result.dyes);
  download("E100.fcslide", bytes, "application/octet-stream");
  text("message", "Open the .fcslide here to view the developed frame without the photo.");
};
function bundle(id, filename) {
  const bytes = Uint8Array.from(atob(byId(id).textContent), ch => ch.charCodeAt(0));
  download(filename, bytes, "application/zip");
}
byId("get").onclick = byId("manualDownload").onclick = () => bundle("manual", "Slide-1.zip");
byId("code").onclick = () => bundle("examples", "Examples.zip");
for (const link of document.querySelectorAll("[data-file]")) {
  link.onclick = e => {
    e.preventDefault();
    const name = link.dataset.file;
    download(name+".json", byId(name==="E100" ? "stock" : "vectors").textContent, "application/json");
  };
}

function reveal(id) {
  const el = byId(id);
  if (!el || !el.matches("details")) return;
  if (el.classList.contains("chapter")) byId("spec").open = true;
  el.open = true;
  el.scrollIntoView();
}
for (const link of document.querySelectorAll('a[href^="#"]:not([data-file])'))
  link.onclick = () => reveal(link.hash.slice(1));
window.addEventListener("hashchange", () => reveal(location.hash.slice(1)));
window.addEventListener("load", () => reveal(location.hash.slice(1)));

function verify() {
  const report = byId("report"), rows = byId("rows");
  rows.replaceChildren();
  try {
    const tests = checkStock(stock,vectors);
    const count = tests.filter(t => t.passed).length;
    report.dataset.pass = count === tests.length;
    text("report", count + " / " + tests.length + " passed");
    for (const t of tests) {
      const row = rows.insertRow();
      for (const v of [t.name,t.error.toExponential(2),t.limit.toExponential(),t.passed?"Pass":"Fail"])
        row.insertCell().textContent = v;
    }
    text("result", "This page compared 1,170 values across 65 points with Film Computer at db795ae. It also checked two direct spectra, repeated each development, reopened every slide and tested both views. Errors below are measured before file encoding.");
  } catch (error) {
    report.dataset.pass = false;
    text("report", "Check failed");
    text("result", error.message);
  }
}
byId("verify").onclick = verify;
openFrame();
verify();
