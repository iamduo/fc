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
for(const [,id,buttons] of html.matchAll(/id="(camera|zoom|jump|dyes)">([^]*?)<\/div>/g)) {
  for(const [,value] of buttons.matchAll(/button value="([^"]+)"/g)) {
    ids[id].appendChild(Object.assign(new Element(),{value}));
  }
}
const modes = Array.from(html.matchAll(/option value="([^"]+)"/g), m=>m[1]);
const choices = {
  meter:["r5","r6","r7"], color:["r5off","r6off","r7off"], last:["r6","r7"],
  first:["r5","r7"], earlier:["r5","r6"], grain5:["r5off","r5"],
  grain6:["r6off","r6"], grain7:["r7off","r7"]
};
assert.deepEqual(modes,Object.keys(choices));
assert.ok(!/\/\*(CAMERAS|TILE|CHART)\*\//.test(html));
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
assert.equal(run("layers.map(x=>x.key).join()"),"r5,r6,r7");
// The dye controls change simulated swatches and leave the RAW views alone.
const series = run("chart"), initial = run("JSON.stringify(state)");
assert.equal(ids.ev.textContent,"0.00 EV");
assert.equal(ids.chip6.style.backgroundColor,"#535965");
assert.equal(ids.old0.textContent,"1.025");
assert.equal(ids.old1.textContent,"0.987");
assert.equal(ids.old2.textContent,"0.840");
assert.equal(series.samples[0][0],-3);
assert.equal(series.samples.at(-1)[0],3);
assert.equal(ids.exposure.max,series.samples.length-1);
assert.equal(series.samples.length,121);
for (const [dye,name] of ["Cyan","Magenta","Yellow"].entries()) {
  click("dyes",String(dye));
  assert.ok(ids.dyeGraph["aria-label"].includes(name));
  assert.equal(ids.dyes.children[dye]["aria-pressed"],"true");
  const points=[ids.curve6.points,ids.curve7.points].map(line=>line.split(" "));
  for(const [index,[ev,old,fresh,swatches]] of series.samples.entries()) {
    ids.exposure.value=String(index);
    ids.exposure.oninput();
    assert.equal(parseFloat(ids.ev.textContent),ev);
    for(let i=0;i<3;i++) {
      assert.equal(ids["chip"+(i+5)].style.backgroundColor,swatches[i]);
      assert.match(swatches[i],/^#[a-f0-9]{6}$/);
      assert.equal(ids["old"+i].textContent,old[i].toFixed(3));
      assert.equal(ids["new"+i].textContent,fresh[i].toFixed(3));
      assert.equal(parseFloat(ids["delta"+i].textContent),Number((fresh[i]-old[i]).toFixed(3)));
    }
    assert.equal(ids.cursor.x1,400*index/120);
    assert.equal(ids.cursor.x1,ids.cursor.x2);
    for(const [n,values] of [old,fresh].entries()){
      const point=ids["point"+(n+6)];
      assert.ok(values[dye]>=0 && values[dye]<=series.limit);
      assert.equal(point.cy,155*(1-values[dye]/series.limit));
      assert.equal(point.cx,ids.cursor.x1);
      assert.equal(points[n][index],point.cx+","+point.cy);
    }
    assert.ok(ids.description.textContent.includes(name+" dye absorbs"));
    assert.ok(!/NaN|Infinity/.test(ids.description.textContent));
  }
  ids.middle.onclick();
  assert.equal(ids.ev.textContent,"0.00 EV");
}
assert.equal(run("JSON.stringify(state)"),initial);
let count=0;
for (const camera of ["x2d","q1"]) {
  click("camera",camera);
  assert.equal(ids.full.file,camera+"-side-by-side.jpg");
  assert.equal(ids.smooth.file,camera+"-color-side-by-side.jpg");
  const cam = run("cameras[state.camera]");
  for (const key of Object.keys(cam.stems)) {
    const stem = key==="r7" ? camera+"-camera" :
      key==="r7off" ? "smooth/"+camera+"-project" : "controls/"+camera+"-"+key;
    assert.equal(cam.stems[key],stem);
    for (const ext of [".tif",".jpg",".json"]) check(stem+ext);
    for (let y=0;y<Math.ceil(cam.height/768);y++) for (let x=0;x<Math.ceil(cam.width/768);x++)
      check(`tiles/${camera}/${key}/${x}-${y}.png`);
  }
  for(const name of modes) {
    ids.mode.value=name;
    ids.mode.onchange();
    for(const wipe of [false,true]) {
      if(wipe) ids.wipe.onclick();
      const expected = wipe?choices[name].slice(-2):choices[name];
      assert.equal(ids.handle.hidden,!wipe);
      assert.equal(run("layers.map(x=>x.key).join()"),expected.join());
      const links = ids.frames.children.flatMap(el=>el.children[0].children.filter(link=>link.file));
      assert.deepEqual(links.map(e=>e.file), expected.map(key=>cam.stems[key]+".tif"));
      assert.deepEqual(Array.from(run("layers"),layer=>layer.photo.children[0].file),
                       expected.map(key=>cam.stems[key]+".jpg"));
      for(const dpr of [1,2]) {
        scope.window.devicePixelRatio=dpr;
        for(const zoom of ["1","2","4"]) {
          click("zoom",zoom);
          for(const mark of ["sky","detail","shadow","top","bottom"]) {
            if (mark==="top") run("position(0,0);paint()");
            else if (mark==="bottom") run("position(1,1);paint()");
            else click("jump",mark);
            const layers=run("layers");
            assert.equal(layers.length,expected.length);
            const styles=layer=>Array.from(layer.tiles.values(),img=>
              [img.style.width,img.style.height,img.style.left,img.style.top]);
            for(const layer of layers) {
              assert.ok(layer.tiles.size>0);
              assert.deepEqual(styles(layer),styles(layers[0]));
              const first=layer.tiles.values().next().value;
              assert.ok(first.file.startsWith("tiles/"+camera+"/"+layer.key+"/"));
              if(mark==="top") {
                const top=Array.from(layer.tiles.values()).find(img=>img.file.endsWith("/0-0.png"));
                assert.equal(top.style.left,"0px");
                assert.equal(top.style.top,"0px");
                assert.equal(parseFloat(top.style.width),Math.min(cam.width,768)*Number(zoom)/dpr);
              }
            }
            count++;
          }
        }
      }
      // Clicking a frame, panning a detail and moving by keyboard all use source coordinates.
      const frame=ids.frames.children[0].children[1], patch=ids.patches.children[0];
      const pointer=(el,type,x,y)=>el.events[type]({
        currentTarget:el,pointerId:6,button:0,isPrimary:true,clientX:x,clientY:y
      });
      click("jump","detail");
      pointer(frame,"pointerdown",517/2,263/2);
      pointer(frame,"pointerup",517/2,263/2);
      assert.equal(run("state.x"),wipe?cam.points.detail[0]:.5);
      if(wipe) assert.equal(ids.split.value,50);
      const x0=run("state.x"), y0=run("state.y");
      pointer(patch,"pointerdown",100,100);
      pointer(patch,"pointermove",80,130);
      pointer(patch,"pointerup",80,130);
      assert.equal(run("state.x"),x0+10/cam.width);
      assert.equal(run("state.y"),y0-15/cam.height);
      const x1=run("state.x");
      ids.patches.events.keydown({key:"ArrowRight",preventDefault() {}});
      assert.equal(run("state.x"),x1+8/cam.width);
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
console.log(series.samples.length*3,"dye and exposure checks and",count,"linked positions and layouts verified.",seen.size,"local files checked.");
