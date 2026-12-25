"use strict";
const fs = require("node:fs");
const {createViewer, developFrame} = require("./model.js");
const {encodeSlide, decodeSlide} = require("./slide.js");

function develop(file) {
  const {parseStock} = require("./validate.js");
  const decoder = new TextDecoder("utf-8", {fatal: true, ignoreBOM: true});
  const stock = parseStock(decoder.decode(fs.readFileSync(__dirname + "/E100.json")));
  // Two scene-linear Rec.2020 pixels, 18% gray followed by red.
  const rgb = new Float64Array([0.18, 0.18, 0.18, 0.42, 0.09, 0.04]);
  const settings = {
    gate_mm: 36, film_ev: 0, warmth: 0, tint: 0, filter: null,
    diffusion: 0, halation: 0, grain: 0, seed: 137
  };
  const dyes = developFrame(stock, rgb, 2, 1, settings);
  fs.writeFileSync(file, encodeSlide(stock, 2, 1, settings, dyes), {flag: "wx"});
  console.log("Saved", file);
}

function view(file) {
  // This command needs only the developed slide and the reader.
  const bytes = fs.readFileSync(file);
  const slide = decodeSlide(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
  const viewer = createViewer(slide);
  const {dyes, width, height} = slide;
  const triple = (a, i) => Array.from(a.slice(i, i + 3), x => x.toFixed(6)).join(" ");
  const band = (550 - 380) / 5;
  console.log(slide.id, width, "×", height);
  for (let i = 0; i < Math.min(6, dyes.length); i += 3) {
    console.log("Pixel", i / 3, "· CMY", triple(dyes, i));
    console.log("  Transmission at 550 nm", viewer.transmission(dyes, i, band).toFixed(6));
    for (const mode of ["lightbox", "lab_scan"]) {
      const rgb = [];
      viewer.view(dyes, i, mode, rgb);
      console.log(" ", mode, "· linear sRGB", triple(rgb, i));
    }
  }
}

const [, , command, file] = process.argv;
try {
  if (file && command === "develop") develop(file);
  else if (file && command === "view") view(file);
  else {
    console.log("node spec/v1/example.cjs develop sample.fcslide");
    console.log("node spec/v1/example.cjs view sample.fcslide");
    if (command) process.exitCode = 1;
  }
} catch (error) {
  console.error(error.code === "EEXIST" ? "Choose a new filename. The slide already exists." : error.message);
  process.exitCode = 1;
}
