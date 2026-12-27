// Test the generated viewer and its file references locally, without a server.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const page = path.resolve(process.argv[2]);
const html = fs.readFileSync(page, "utf8");
const seen = new Set();
function check(name) {
  assert.ok(name && !name.includes("..") && !name.includes(":") && !path.isAbsolute(name));
  if (!seen.has(name)) assert.ok(fs.statSync(path.join(path.dirname(page),name)).size > 0, name);
  seen.add(name);
}
class Element {
  constructor() {
    this.children = [];
    this.events = {};
    this.style = {setProperty(key,value) {this[key]=value;}};
    this.classList = {toggle() {}, contains:value=>this.className===value};
  }
  set src(value) {check(value);this.file=value;}
  set href(value) {check(value);this.file=value;}
  setAttribute(key,value) {this[key]=value;}
  addEventListener(event,fn) {this.events[event]=fn;}
  appendChild(child) {child.parent=this;this.children.push(child);}
  append(txt) {this.textContent=txt;}
  remove() {this.parent.children=this.parent.children.filter(el=>el!==this);}
  replaceChildren() {this.children=[];}
  querySelectorAll() {return this.children;}
  getBoundingClientRect() {return {width:517,height:263,top:0,left:0};}
  setPointerCapture() {}
}
const ids = Object.fromEntries(Array.from(html.matchAll(/ id="([^"]+)"/g), m=>[m[1],new Element()]));
for(const [,id,buttons] of html.matchAll(/id="(camera|zoom|jump)">([^]*?)<\/div>/g)) {
  for(const [,value] of buttons.matchAll(/button value="([^"]+)"/g)) {
    ids[id].appendChild(Object.assign(new Element(),{value}));
  }
}
const modes = Array.from(html.matchAll(/option value="([^"]+)"/g), m=>m[1]);
assert.equal(modes.length,8);
assert.ok(!html.includes("/*CAMERAS*/") && !html.includes("/*TILE*/"));
for (const [,href] of html.matchAll(/ href="([^"]+)"/g)) check(href);
ids.mode.value=modes[0];
ids.split.value="50";
const scope = vm.createContext({
  window:new Element(),document:{body:new Element(),createElement:()=>new Element(),
    getElementById:id=>ids[id],querySelectorAll:()=>[]},requestAnimationFrame:()=>1
});
const run = script=>vm.runInContext(script,scope);
function click(id,key) {
  ids[id].children.find(e=>e.value===key).events.click();
}
run(html.split("<script>")[1].split("</script>")[0]);
assert.equal(run("layers.map(x=>x.key).join()"),"current,r4,r5");
let count=0;
for (const camera of ["x2d","q1"]) {
  click("camera",camera);
  assert.ok(ids.reader.file.startsWith(camera+"-") && ids.native.file.startsWith(camera+"-"));
  for(const name of modes) {
    ids.mode.value=name;
    ids.mode.onchange();
    for(const wipe of [false,true]) {
      if(wipe) ids.wipe.onclick();
      for(const dpr of [1,2]) {
        scope.window.devicePixelRatio=dpr;
        for(const zoom of ["1","2","4"]) {
          click("zoom",zoom);
          for(const mark of ["sky","detail","shadow","top","bottom"]) {
            if (mark==="top") run("position(0,0);paint()");
            else if (mark==="bottom") run("position(1,1);paint()");
            else click("jump",mark);
            const layers=run("layers");
            assert.equal(layers.length,(!wipe && ["meter","gray"].includes(name))?3:2);
            const styles=layer=>Array.from(layer.tiles.values(),img=>
              [img.style.width,img.style.height,img.style.left,img.style.top]);
            for(const layer of layers) {
              assert.ok(layer.tiles.size>0);
              assert.deepEqual(styles(layer),styles(layers[0]));
              const first=layer.tiles.values().next().value;
              assert.ok(first.file.startsWith("tiles/"+camera+"/"+layer.key+"/"));
              if(mark==="top") {
                assert.equal(first.style.left,"0px");
                assert.equal(parseFloat(first.style.width),768*Number(zoom)/dpr);
              }
            }
            count++;
          }
        }
      }
      ids.large.onclick();
      assert.equal(run("state.large"),true);
      ids.large.onclick();
      if(wipe) {
        ids.split.value="34";ids.split.oninput();
        assert.equal(run("layers[1].detail.style.clipPath"),"inset(0 0 0 34%)");
      }
    }
  }
}
console.log(count,"linked positions and layouts verified.",seen.size,"local files checked.");
