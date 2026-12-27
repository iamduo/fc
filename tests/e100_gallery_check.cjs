// Logical smoke test for a generated local gallery, without a network server or DOM dependency.
// Use node tests/e100_gallery_check.cjs output/E100-R3/index.html
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const page = path.resolve(process.argv[2]);
const html = fs.readFileSync(page, "utf8");
const script = html.split("<script>")[1].split("</script>")[0];
const choices = [];
const ids = {};
const seen = new Set();

function file(name) {
  assert.ok(name && !name.includes("..") && !name.includes(":"));
  if (!seen.has(name)) assert.ok(fs.statSync(path.join(path.dirname(page), name)).size > 0, name);
  seen.add(name);
}

class Element {
  constructor() {
    this.style = {};
    this.dataset = {};
    this.classList = {toggle() {}};
    this.events = {};
    this.children = [];
    this.isConnected = true;
  }
  appendChild(child) { this.children.push(child); child.parent = this; }
  remove() { this.parent.children = this.parent.children.filter(v => v !== this); }
  replaceChildren() { this.children = []; }
  setAttribute(k,v) { this[k] = v; }
  querySelectorAll() { return this.children; }
  addEventListener(k,fn) { this.events[k] = fn; }
  setPointerCapture() {}
  getBoundingClientRect() {
    return {top:0,left:0,width:parseFloat(this.style.width),height:parseFloat(this.style.height)};
  }
}
class LocalImage extends Element {
  set src(value) { file(value); this.file = value; this.onload(); }
}
for (const [,id] of html.matchAll(/ id="([^"]+)"/g)) ids[id] = new Element();
for (const [,key,body] of html.matchAll(/ data-key="(\w+)">([^]*?)<\/div>/g)) {
  const group = new Element();
  group.dataset.key = key;
  for (const [,value] of body.matchAll(/button value="([^"]+)"/g)) {
    group.appendChild(Object.assign(new Element(), {value}));
  }
  choices.push(group);
}
const modes = Array.from(html.matchAll(/option value="([^"]+)"/g),m => m[1]);
assert.equal(choices.length,3);
assert.equal(modes.length,html.includes("Independent R4") ? 10 : 8);
assert.equal(html.includes("{{"),false);
ids.pair.value = modes[0];
ids.wipe.value = 50;
const scope = vm.createContext({
  Image: LocalImage, ResizeObserver: class {observe() {}}, window:new Element(),
  document:{getElementById:id=>ids[id], querySelectorAll:()=>choices}, requestAnimationFrame:()=>1
});
const run = source => vm.runInContext(source,scope);
let count = 0;
function select(key,value) {
  const group = choices.find(g => g.dataset.key === key);
  const button = group.children.find(b => b.value === value);
  group.events.click({target:{closest:()=>button}});
}
function inspect(width,height,dpr) {
  ids.stage.clientWidth = width;
  ids.stage.clientHeight = height;
  scope.window.devicePixelRatio = dpr;
  if (!count) run(script);
  for (const camera of ["x2d","q1"]) {
    select("camera",camera);
    const swatches = [ids.patchA, ids.patchB, ids.patchC].map(e => e.style.backgroundColor);
    assert.equal(new Set(swatches).size,3);
    assert.ok(swatches.every(c=>/^#[0-9a-f]{6}$/.test(c)));
    if (!ids.exchange.hidden) {
      for (const link of [ids.reader, ids.native]) {
        file(link.href);
        assert.ok(link.href.startsWith(camera + "-") && link.href.endsWith(".fcslide"));
      }
    }
    for (const key of modes) {
      ids.pair.value=key;
      ids.pair.events.change();
      file(ids.fileA.href);
      file(ids.fileB.href);
      assert.notEqual(ids.fileA.href,ids.fileB.href);
      for (const layout of ["side","wipe"]) {
        select("layout",layout);
        ids.wipe.value=34;
        ids.wipe.events.input();
        assert.equal(ids.curtain.hidden,layout==="side");
        assert.equal(ids.b.style.clipPath,layout==="side" ? "none":"inset(0 0 0 34%)");
        for(const zoom of ["fit","1","2"]) {
          select("zoom",zoom);
          for(const [x,y] of [[.5,.5],[0,0],[1,1]]) {
            run("state.cx="+x+";state.cy="+y+";draw();");
            assert.ok(ids.status.hidden);
            assert.ok(parseFloat(ids.plate.style.width) <= width+.001);
            assert.ok(parseFloat(ids.plate.style.height) <= height+.001);
            assert.deepEqual(ids.a.children[0].style,ids.b.children[0].style);
            assert.equal(ids.a.children.length,ids.b.children.length);
            assert.equal(ids.a.children.length===1,zoom==="fit");
            if(zoom!=="fit") {
              assert.equal(run("geometry.scale")*dpr,+zoom);
              const origin = run("geometry.x") * dpr;
              assert.ok(Math.abs(origin-Math.round(origin)) < 1e-5);
              for (let i=1;i<ids.a.children.length;i++) {
                assert.deepEqual(ids.a.children[i].style,ids.b.children[i].style);
              }
            }
          }
          count++;
        }
      }
    }
  }
}
inspect(1380,685,1);
inspect(1024,768,2);
inspect(365,284,3);
ids.reset.events.click();
assert.equal(run("state.zoom"),"fit");
console.log(count,"camera, comparison, layout, zoom and viewport combinations checked.",seen.size,"local assets.");
