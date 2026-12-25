"use strict";
const byId = id => document.getElementById(id);
const text = (id, value) => { byId(id).textContent = value; };
const stock = JSON.parse(byId("stock").textContent);
const model = createModel(stock.data);
const canvas = byId("picture");
const ctx = canvas.getContext("2d", {willReadFrequently: true});
const ev = byId("ev");
const samplePoint = [0, 0, 0];
model.expose(.18, .18, .18, samplePoint);
let frame, selected, result, original = false, mode = "lightbox";
let loading = 0, job = 0, delay;
const fmt = x => (x > 0 ? "+" : "") + x.toFixed(1) + " EV";
const percent = x => (100 * x).toFixed(2) + "%";
const labels = {lightbox: "Lightbox", lab_scan: "Lab Scan"};
const luminance = (rgb, data = stock.data) => data.luma.reduce((s, y, i) => s + y * rgb[i], 0);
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
  const exposure = new Float64Array(width * height * 3);
  for (let i = 0, k = 0; i < exposure.length; i += 3, k += 4) {
    const r = decode[source.data[k]], g = decode[source.data[k+1]], b = decode[source.data[k+2]];
    const y = .2126*r + .7152*g + .0722*b;
    const a = y <= .18 ? 1 : (.18 + (y-.18)*.82 / Math.max(1-y,.14)) / y;
    model.expose((.6274039*r + .3292830*g + .0433131*b)*a,
                 (.0690973*r + .9195404*g + .0113623*b)*a,
                 (.0163914*r + .0880133*g + .8955953*b)*a, exposure, i);
  }
  return {width, height, source, exposure, data:stock.data, ev:0};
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
  text("frameEV", original ? "INPUT" : fmt(+ev.value));
  text("viewHint", mode === "lightbox"
    ? "The bare D50 lamp sets white. The film base keeps its tint and absorbs some light."
    : "Clear film sets white. The same dyes now appear brighter under the same D50 lamp.");
  for (const id in labels) byId(id).setAttribute("aria-pressed", id === mode);
  inspect();
}

async function render(f, token, quick) {
  const {width, height, exposure, reader} = f;
  const level = +ev.value;
  const dyes = f.dyes || new Float32Array(width*height*3);
  const box = new Float32Array(dyes.length), scan = new Float32Array(dyes.length);
  const lightbox = new ImageData(width, height), lab_scan = new ImageData(width, height);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const i = (y*width+x)*3, k = (y*width+x)*4;
      if (exposure) model.develop(exposure, i, level, dyes);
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
  result = {dyes, lightbox, lab_scan};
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
  text("evValue", fmt(+ev.value));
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
  if (!frame) return;
  const {reader, data, width} = frame;
  const values = [], rgb = [];
  if (selected) {
    const i = (selected.y*width + selected.x)*3;
    if (frame.dyes) values.push(...frame.dyes.subarray(i, i+3));
    else {
      const pixel = frame.exposure.subarray(i, i+3);
      model.develop(pixel, 0, +ev.value, values);
    }
  } else model.develop(samplePoint, 0, +ev.value, values);
  const observer = selected ? reader : model;
  observer.view(values, 0, mode, rgb);
  positionMarker();
  text("point", selected ? "Pixel " + (selected.x+1) + " × " + (selected.y+1) : "18% gray");
  byId("gray").hidden = !selected;
  text("probeHint", selected ? "The values describe the slide. Switching views changes only the display."
    : "Select a point in the photograph to inspect its dyes and the light they transmit.");
  ["cyan","magenta","yellow"].forEach((id, i) => text(id, values[i].toFixed(3)));
  text("light", percent(luminance(rgb, selected ? data : stock.data)));
  text("viewName", labels[mode]);
  byId("patch").style.background = "rgb(" + rgb.map(encode).join(",") + ")";
  const j = +byId("lambda").value;
  const trans = data.wave_nm.map((_, i) => observer.transmission(values, 0, i));
  const readout = data.wave_nm[j] + " nm  ·  " + percent(trans[j]);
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
ev.oninput = develop;
document.querySelectorAll("[data-ev]").forEach(button => {
  button.onclick = () => { ev.value = button.dataset.ev; develop(); };
});

async function openFrame(file) {
  const request = ++loading;
  let url, next;
  try {
    if (file && /\.fcslide$/i.test(file.name)) {
      if (file.size > 960*960*12+65537) throw new Error();
      next = decodeSlide(await file.arrayBuffer());
      next.reader = createViewer(next.data);
    } else {
      const image = new Image();
      image.src = file ? (url = URL.createObjectURL(file)) : example;
      await image.decode();
      next = photoFrame(image);
      next.reader = model;
      next.draft = draft(next);
    }
    if (request !== loading) return;
    frame = next;
    canvas.style.width = Math.min(100, 100 * frame.width / frame.height / 1.5) + "%";
    selected = result = null;
    ev.value = frame.ev;
    const frozen = !!frame.dyes;
    ev.disabled = frozen;
    byId("fixed").hidden = !frozen;
    byId("sample").hidden = !file;
    byId("original").hidden = frozen;
    byId("save").hidden = frozen;
    document.querySelectorAll("[data-ev]").forEach(b => b.disabled = frozen);
    text("message", frozen ? "Developed slide opened from its dye values." : "");
    text("frame", frozen ? "SLIDE" : file ? "02  A" : "01  A");
    develop();
  } catch {
    if (request === loading) text("message", "Couldn’t open this file. Choose a JPEG, PNG, WebP or E100 .fcslide.");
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
  const bytes = encodeSlide(stock.data, frame.width, frame.height, +ev.value, result.dyes);
  download("E100.fcslide", bytes, "application/octet-stream");
  text("message", "Open the .fcslide here to view the developed frame without the photo.");
};
byId("get").onclick = byId("download").onclick = () => download("E100.json", byId("stock").textContent, "application/json");
byId("code").onclick = () => download("model.js", byId("model").textContent.trimStart(), "text/javascript");
byId("reference").href = stock.reference;
byId("credit").href = stock.profile.source;
byId("license").href = stock.profile.license;
byId("read").onclick = () => { byId("spec").open = true; };

function verify(repeat) {
  const tests = checkStock(stock);
  const count = tests.filter(t => t.passed).length;
  byId("report").dataset.pass = count === tests.length;
  text("report", count + " / " + tests.length + " passed");
  const rows = byId("rows");
  rows.replaceChildren();
  tests.forEach((t,i) => {
    const row = rows.insertRow();
    for (const v of [i<5 ? "18% gray" : i===5 ? "Red" : "Blue", stock.checks[i].ev,
      percent(luminance(t.lightbox)), percent(luminance(t.lab_scan)), t.error.toExponential(1)])
      row.insertCell().textContent = v;
  });
  text("result", (repeat ? "Rechecked. " : "") + "This reader compared " + tests.length*12 +
    " values with Film Computer at " + stock.reference.split("/")[6].slice(0,7) + ". Values in the file are rounded to nine decimal places.");
}
byId("verify").onclick = () => verify(true);
verify(false);
openFrame();
