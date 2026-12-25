// Bundle a completely offline page. Only this publishing step needs marked, cwebp and zip.
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const {execFileSync} = require("node:child_process");
const {marked} = require("marked");
const here = __dirname;
const dest = path.resolve(process.argv[2] || path.join(here, "../../output/Slide-1"));
const read = file => fs.readFileSync(path.join(here, file), "utf8");
const spec = ["Model", "Spatial", "Slide", "Checks"];
const engine = ["validate.js","spatial.js","model.js","slide.js","check.js"];
const notices = ["CHANGELOG.txt", "SPEKTRAFILM_LICENSE.txt", "COLOUR_LICENSE.txt"];
const inputs = ["E100.json", "vectors.json"];
const bundle = ["README.md", ...spec.map(x => x+".md"), ...inputs, ...notices];
const code = ["Examples.md", ...engine, "example.cjs", "independent.py", "model.test.cjs",
              "slide.test.cjs","validate.test.cjs", ...inputs, ...notices];
const source = JSON.parse(read("vectors.json")).reference;
const profile = JSON.parse(read("../e100.reference.json")).profile;
const webp = execFileSync("cwebp", ["-quiet", "-resize", "960", "640", "-q","83",
  path.join(here,"../../experiments/light-path/coast.webp"), "-o", "-"]);
execFileSync(process.execPath, ["check.js"], {cwd:here, stdio:"inherit"});
fs.mkdirSync(dest,{recursive:true});
function archive(name, files) {
  const bytes = execFileSync("zip", ["-qX", "-", ...files], {cwd:here});
  fs.writeFileSync(path.join(dest, name), bytes);
  return bytes.toString("base64");
}
const manual = archive("Slide-1.zip", bundle);
const examples = archive("Examples.zip", code);
for (const name of inputs) fs.copyFileSync(path.join(here,name),path.join(dest,name));

// The two editions share the same cover, controls and spectrometer artwork.
const cover = read("../sheet.html").split('<details id="spec">')[0]
  .replace("Film Computer stock reference", "Film Computer · Slide 1")
  .replace("Stock reference &nbsp; / &nbsp; 001", "Slide 1 &nbsp; / &nbsp; Stock 001")
  .replace("Get E100", "Get the spec")
  .replace('id="ev" min="-2" max="2"', 'id="ev" min="-3" max="3"')
  .replace(/<button data-ev=.+/, Array.from({length:7},(_,i) =>
      `<button data-ev="${i-3}">${i<3 ? "−" : i>3 ? "+" : ""}${Math.abs(i-3)}</button>`).join(""))
  .replace('Exposure is fixed on a saved slide.', 'Development is fixed on a saved slide.')
  .replace('  </section>\n</div>\n<section class="probe">', read("controls.html") +
    '  </section>\n</div>\n<section class="probe">')
  .replace("</style>", read("reader.css") + "\n</style>");
const labels = ["Expose, develop and view", "Diffusion, halation and grain",
                "Save and reopen a slide", "Test your engine"];
const chapters = spec.map((name,i) => {
  const body = marked.parse(read(name+".md")).replace(/<h1>.*?<\/h1>/,"")
    .replace(/href="(Model|Spatial|Slide|Checks)\.md"/g, 'href="#$1"')
    .replace(/href="(E100|vectors)\.json"/g,'href="#$1" data-file="$1"');
  return `<details id="${name}" class="chapter"><summary><span class="mono">0${i+1}</span>${labels[i]}</summary>
    <article>${body}</article></details>`;
}).join("\n");
const body = read("book.html").replace("<!--chapters-->", () => chapters)
  .replaceAll("@REFERENCE@",source).replaceAll("@PROFILE@",profile.source);
function data(id, contents) {
  return '<script type="application/octet-stream" id="'+id+'">'+contents+'</script>\n';
}
const scripts = data("manual",manual) + data("examples",examples)
  + data("stock",read("E100.json").replaceAll("<","\\u003c"))
  + data("vectors",read("vectors.json").replaceAll("<","\\u003c"))
  + '<script>const example="data:image/webp;base64,' + webp.toString("base64") + '";</script>\n'
  + [...engine, "reader.js"].map(file => "<script>\n"+read(file)+"</script>\n").join("");
const page = cover + body + scripts + "</html>\n";
if (!page.includes('id="controls"') || !page.includes('id="spec"')) throw new Error("Missing cover");
fs.writeFileSync(path.join(dest,"E100.html"),page);
console.log("Wrote",dest);
