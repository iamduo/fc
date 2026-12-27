// node tests/e100_series_gallery_check.cjs output/E100-Next
// Exercise the offline documents with real files and a minimal DOM.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const root = path.resolve(process.argv[2]);
const files = new Set();
function verify(file) {
  const abs = path.resolve(root, file);
  assert.ok(abs.startsWith(path.dirname(root) + path.sep), file);
  if (!files.has(file)) assert.ok(fs.statSync(abs).size > 0, file);
  files.add(file);
}
class Element {
  constructor(tag) {
    this.tag = tag;
    this.dataset = {};
    this.children = [];
    this.classList = {toggle() {}};
    this.style = {setProperty(k, v) { this[k] = v; }};
    this.clientWidth = 418;
    this.clientHeight = 260;
    this.complete = true;
    this.naturalWidth = this.naturalHeight = 768;
  }
  setAttribute(k, v) { this[k] = v; }
  getAttribute(k) { return this[k]; }
  append(...items) { this.children.push(...items); }
  focus() {}
  prepend(...items) { this.children.unshift(...items); }
  replaceChildren(...items) { this.children = items; }
  scrollIntoView() {}
  get src() { return this.url; }
  set src(value) { verify(value); this.url = value; }
  getContext() { return {drawImage: image => verify(image.url), fillRect() {}}; }
  getBoundingClientRect() { return {left:0, top:0, width:this.clientWidth, height:this.clientHeight}; }
  setPointerCapture() {}
}
function test(blind, hash="") {
  const html = fs.readFileSync(path.join(root, blind ? "blind.html" : "index.html"), "utf8");
  assert.ok(!html.includes("/*DATA*/"));
  const ids = {};
  for (const [, tag, id] of html.matchAll(/<(\w+)[^>]*? id="(\w+)"/g)) {
    assert.ok(!ids[id], "duplicate ID " + id);
    ids[id] = new Element(tag);
  }
  const scope = vm.createContext({
    document: {getElementById:k=>ids[k], createElement:k=>new Element(k)},
    Image:Element, setTimeout:fn=>fn(), window:{location:{hash}, devicePixelRatio:2, addEventListener() {}}
  });
  const run = s => vm.runInContext(s, scope);
  run(html.split("<script>")[1].split("</script>")[0]);
  const data = run("study");
  assert.equal(data.blind, blind);
  assert.equal(data.versions.length, 11 + Number(data.versions.includes("r5")) + Number(data.versions.includes("r17-rgb")));
  if (data.live) assert.ok(ids.release.textContent.includes(data.live.slice(0,10)));
  if (hash === "#grays" && data.versions.includes("r5")) assert.equal(run("order().includes('r5')"), true);
  assert.equal(ids.named.hidden, blind);
  assert.ok(data.versions.includes("r17"));
  if (data.panel) verify("panel/index.html");
  if (data.bracket) verify("bracket.html");
  for (const row of data.rows) assert.equal(row.length, 7);
  if (data.reports.includes("highlight")) {
    assert.equal(data.rows[0][6], "0.116");
    assert.equal(data.rows[1][6], data.rows[1][5]);
  }
  assert.equal(ids.study.children.length, 4);
  verify(ids.switch.href.split("#")[0]);
  for (const link of [...ids.links.children, ...ids.plates.children]) verify(link.href);
  if (data.credits) {
    verify(data.credits.split("#")[0]);
    ids.refs.onclick();
    ids.reference.ontoggle();
    assert.equal(ids.examples.url, "references.jpg");
  }
  if (data.reports.includes("control")) {
    assert.ok(ids.metrics.children.length > 10);
    assert.equal(ids.metrics.children[4].children[5].textContent, "1.77");
  }
  if (data.reports.includes("changes")) assert.equal(ids.shifts.children.length, 2);
  for (const [key, cam] of Object.entries(data.cameras)) {
    run("changeCam('" + key + "')");
    for (const [mode, g] of Object.entries(cam.groups)) {
      ids.mode.onchange({target:{value:mode}});
      for (const revision of data.versions) {
        verify("proofs/"+mode+"/"+key+"-"+revision+".jpg");
        if (mode === "extra") continue;
        verify(g.masters[revision]);
        for (let y=0; y*data.tile < g.height; y++) for (let x=0; x*data.tile < g.width; x++)
          verify("tiles/"+mode+"/"+key+"-"+revision+"/"+x+"-"+y+".png");
      }
      for (const group of blind ? ["main"] : Object.keys(run("groupNames"))) {
        if (!blind) ids.versions.onchange({target:{value:group}});
        run("layout='grid';switchZoom(0)");
        if (blind) {
          const captions = ids.study.children.map(node=>node.children[0].children);
          assert.deepEqual(captions.map(c=>c[0].textContent), ["A","B","C","D"]);
          assert.ok(captions.every(c=>c.length === 1));
          assert.equal(ids.versions.hidden, true);
          assert.equal(run("new Set(order()).size"), 4);
        }
        if (mode !== "extra") {
          for (const point of ["detail","shadow","sky","center"]) run("moveTo('"+point+"')");
          for (const z of [1,2,4]) {
            run("switchZoom("+z+"); center=[0,0];paint();center=[1,1];paint()");
            assert.equal(run("frames.length"), 4);
          }
        }
        run("layout='wipe';refresh();wipe(120)");
        assert.equal(run("line"), 100);
        assert.equal(ids.shade.hidden, false);
        run("shortcuts({key:'3',target:{}})");
        assert.equal(run("index"), 2);
        run("shortcuts({key:'Escape',target:{}})");
        assert.equal(ids.study.dataset.layout, "grid");
      }
    }
  }
  if (!blind) {
    run("selectColumn(0,selected[2])");
    assert.equal(run("new Set(order()).size"), 4);
    return;
  }
  run("changeMode('assets');changeCam('x2d')");
  const winner = run("names[order()[2]]");
  ids.faith.value = "C";
  ids.taste.value = "tie";
  ids.notes.value = "same sky";
  ids.notes.oninput();
  run("changeCam('q1');changeMode('extra');changeCam('x2d');changeMode('plain')");
  assert.equal(ids.faith.value, "C");
  ids.reveal.onclick();
  assert.equal(ids.named.hidden, false);
  assert.equal(ids.verdict.hidden, false);
  assert.deepEqual(ids.scores.children[1].children.slice(5).map(c=>c.textContent), [winner,"Tie","same sky"]);
  ids.again.onclick();
  assert.equal(ids.faith.value, "");
  assert.equal(ids.named.hidden, true);
}
function inspectPage(file, hash="") {
  const html = fs.readFileSync(path.join(root,file), "utf8");
  assert.ok(!html.includes("/*DATA*/"));
  const ids = {};
  for (const [,tag,id] of html.matchAll(/<(\w+)[^>]*? id="(\w+)"/g)) {
    assert.ok(!ids[id], "duplicate ID "+id);
    ids[id] = new Element(tag);
  }
  for (const [,id,options] of html.matchAll(/<select id="(\w+)"[^>]*>([\s\S]*?)<\/select>/g)) {
    const items = [...options.matchAll(/<option([^>]*)>([^<]*)<\/option>/g)];
    const selected = items.find(it=>it[1].includes("selected")) || items[0];
    if (selected) ids[id].value = selected[1].match(/value="([^"]+)"/)?.[1] || selected[2];
  }
  if (ids.batch) ids.batch.append = group=>{
    ids.batch.children.push(group);
    ids.batch.value ??= group.children[0].value;
  };
  const context = vm.createContext({
    document: {getElementById:k=>ids[k], createElement:k=>new Element(k),
               querySelectorAll:s=>s===".wipe"?ids.proofs.children.map(f=>f.children[1]):[]},
    Option: class extends Element {constructor(text,value){super("option");this.textContent=text;this.value=value;}},
    window:{location:{hash}}
  });
  const run = s=>vm.runInContext(s,context);
  run(html.split("<script>")[1].split("</script>")[0]);
  return {run, ids};
}
function testPatches() {
  const {run,ids} = inspectPage("patches.html","#GS0");
  assert.equal(ids.selected.textContent,"GS0");
  const names = run("Object.keys(records)");
  let total = 0, first = 0, last = 0, grays = 0, lost = 0;
  for(const key of names) {
    ids.batch.value=key;
    ids.batch.onchange();
    ids.color.onclick();
    assert.equal(ids.patches.children.length,264);
    assert.equal(ids.stats.children.length,3);
    const d = run("file()");
    assert.equal(d.target.length,288);
    const next = run("index");
    if(!ids.example.disabled) {
      ids.example.onclick();
      assert.notEqual(run("index"),next);
    }
    ids.r16.onclick();
    assert.equal(ids.mark.disabled,false);
    ids.target.onclick();
    assert.equal(ids.mark.disabled,true);
    ids.r17.onclick();
    ids.worst.onclick();
    assert.equal(d.r17.delta[run("index")], Math.max(...d.r17.delta.slice(0,264)));
    total+=d.r16.fits.length;
    first+=d.r16.fits.filter(Boolean).length;
    last+=d.r17.fits.filter(Boolean).length;
    lost+=d.r16.fits.filter((hit,i)=>hit&&!d.r17.fits[i]).length;
    ids.gray.onclick();
    assert.equal(ids.patches.children.length,24);
    grays+=ids.patches.children.length;
    assert.equal(ids.selected.textContent,"GS0");
    ids.prev.onclick();assert.equal(ids.selected.textContent,"GS23");
    ids.patches.onkeydown({key:"ArrowRight",preventDefault(){}});
    assert.equal(ids.selected.textContent,"GS0");
    assert.equal(ids.swatches.children.length,3);
    assert.ok(ids.swatches.children.every(b=>/^#[0-9a-f]{6}$/.test(b.children[1].style.backgroundColor)));
  }
  assert.ok([16,37].includes(names.length));
  if(names.length===37)assert.deepEqual([total,grays,first,last,lost],[9768,888,6909,8904,0]);
  else assert.deepEqual([total,grays,first,last,lost],[4224,384,2966,3685,0]);
}
function testBracket() {
  const {run,ids} = inspectPage("bracket.html");
  for (const camera of ["q1","x2d"]) {
    ids[camera].onclick();
    assert.equal(ids.proofs.children.length,2);
    for(const f of ids.proofs.children) {
      for(const link of f.children[3].children)verify(link.href);
      for(const img of f.children[1].children)assert.ok(img.url.includes(camera));
    }
    ids.old.onclick();assert.equal(ids.split.value,100);
    ids.new.onclick();assert.equal(ids.split.value,0);
    ids.half.onclick();assert.equal(ids.split.value,50);
    ids.split.oninput({target:{value:28}});
    for(const f of ids.proofs.children)assert.equal(f.children[1].style["--cut"],"28%");
    run("split(-5)");assert.equal(ids.split.value,0);
  }
}
function testCameraCurve() {
  const {run,ids} = inspectPage("profile.html");
  assert.equal(ids.proofs.children.length,2);
  assert.ok(ids.check.textContent.includes(run("data.commit.slice(0,10)")));
  for (const view of ["camera","film"]) for (const method of ["r17","r17-rgb","r10b"]){
    ids.pair.value=view; ids.model.value=method; ids.model.onchange();
    for (const [i,fig] of ids.proofs.children.entries()) {
      const urls=fig.children[1].children.map(v=>v.url);
      for (const link of fig.children[3].children) verify(link.href);
      const left=urls[1],right=urls[0];
      if(view==="film"){
        assert.ok(left.endsWith("x2d-fc.jpg")&&right.endsWith("x2d-"+method+".jpg"));
        assert.ok(urls.every(url=>url.startsWith("profile-v2/")===Boolean(i)));
      }else{
        assert.equal(right,"profile-v2/"+left);
        assert.ok(left.endsWith("x2d-"+(i?method:"fc")+".jpg"));
      }
      assert.ok(!fig.children[2].textContent.includes("NaN"));
    }
    ids.old.onclick();assert.equal(ids.split.value,100);
    ids.new.onclick();assert.equal(ids.split.value,0);
    ids.half.onclick();assert.equal(ids.split.value,50);
  }
}
function testAgreement(){
  const {run,ids} = inspectPage("agreement.html");
  const cell=(name,i,j)=>ids[name].children[i].children[j].textContent;
  assert.equal(ids.n.textContent,"632");
  assert.equal(cell("errors",0,1),"0.404");
  assert.equal(cell("errors",0,2),"0.114");
  assert.equal(cell("surfaces",0,1),"3.01");
  assert.equal(cell("surfaces",1,1),"2.99");
  assert.equal(cell("paths",0,1),"3.25");
  assert.equal(cell("paths",0,2),"4.49");
  assert.equal(ids.same.textContent,"0.52 ΔE00");
  assert.equal(ids.total.textContent,"9,768");
  for (const [field,options] of Object.entries({
     grid:["d55_weight_overlap","overlap_5nm"],white:["D50","D55","D65","A"],
     light:["D55","D65","A"],ev:["-2","-1","0","1","2"],limit:["0.001","0.0025","0.005","0.01","0.02"],
     subset:["shared","all"],mode:["assets","plain","camera"]
  })) for(const option of options){
    ids[field].value=option; ids[field].onchange();
    assert.equal(ids.bars.children.length,6);
    assert.equal(ids.range.children.length,4);
    assert.ok(Number(cell("errors",0,2))<Number(cell("errors",0,1)));
    assert.ok(Number(cell("surfaces",0,2))>=Number(cell("surfaces",0,1)));
  }
  assert.equal(run("data.n"),9768);
}
function testPairs(){
  const records=JSON.parse(fs.readFileSync(path.join(root,"pairs","records.json"),"utf8"));
  assert.equal(records.length,8);
  for(const comparison of records){
    assert.equal(comparison.length,4);
    for(const item of comparison){
      assert.equal(item.left===item.right,item.question==="copy");
      const filename="pairs/"+item.image;
      verify(filename);
      assert.equal(require("node:crypto").createHash("sha256").update(fs.readFileSync(path.join(root,filename))).digest("hex"),item.sha256);
    }
  }
}
const manifest=JSON.parse(fs.readFileSync(path.join(root,"study.json"),"utf8"));
for(const [page,check] of [["patches.html",testPatches],["bracket.html",testBracket],
                            ["profile.html",testCameraCurve],["agreement.html",testAgreement],["pairs/records.json",testPairs]]) {
  if(fs.existsSync(path.join(root,page))) {verify(page);check();}
}
if(manifest.versions.includes("r17-rgb")) test(true,"#paths");
test(false);
test(true);
test(true, "#grays");
console.log("Named and blind viewer checks passed for", files.size, "local files.");
