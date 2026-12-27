// Run the offline comparison logic and check every referenced local file.
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const vm=require("node:vm");
const page=path.resolve(process.argv[2]);
const html=fs.readFileSync(page,"utf8");
assert(!html.includes("/*DATA*/"));
const seen=new Set();
function check(file){
  assert.ok(file&&!file.includes("..")&&!file.includes(":")&&!path.isAbsolute(file));
  if(!seen.has(file))assert.ok(fs.statSync(path.join(path.dirname(page),file)).size>0,file);
  seen.add(file);
}
class Element {
  constructor(tag){
    this.tag=tag;this.children=[];this.handlers={};this.dataset={};
    this.classList={toggle(){}};
    this.style={setProperty(k,v){this[k]=v}};
    this.clientWidth=418;this.clientHeight=260;this.complete=true;this.naturalWidth=768;
  }
  addEventListener(k,v){this.handlers[k]=v}
  setAttribute(k,v){this[k]=v}
  append(...elements){this.children.push(...elements)}
  replaceChildren(){this.children=[]}
  querySelectorAll(tag){return this.children.filter(c=>c.tag===tag)}
  add(v){this.append(v)}
  set src(value){check(value);this.url=value}
  get src(){return this.url}
  getContext(){return {drawImage(image){check(image.url)}}}
  getBoundingClientRect(){return {left:0,top:0,width:400,height:300}}
  setPointerCapture(){}
}
const ids={};
for(const [,tag,id] of html.matchAll(/<(\w+)[^>]*? id="(\w+)"/g)){
  assert(!ids[id],"duplicate id "+id);ids[id]=new Element(tag);
}
for(const key of ["camera","finish","layout","presets","zoom"]){
  const body=html.split('id="'+key+'"')[1].split("</div>")[0];
  for(const [,v] of body.matchAll(/data-value="(\w+)"/g)){
    const button=new Element("button");button.dataset.value=v;ids[key].append(button);
  }
}
ids.split.value="50";
const scope=vm.createContext({document:{body:new Element("body"),getElementById:k=>ids[k],createElement:k=>new Element(k)},
  Image:Element,Option:class {},ResizeObserver:class {observe(){}}});
const run=s=>vm.runInContext(s,scope);
const click=(group,v)=>ids[group].children.find(e=>e.dataset.value===v).onclick();
const choose=(name,v)=>{ids[name].value=v;ids[name].onchange()};
run(html.split("<script>")[1].split("</script>")[0]);
const labels=run("Object.keys(names)").join();
assert.equal(labels,"fc,r8,r10a,r10b");
if(run("data.study")){check(ids.study.href||"review.html");check("grain.png")}
for(const cam of ["q1","x2d"]){
  click("camera",cam);
  for(const source of ["assets","extra","unmetered"]){
    if(source!=="assets"&&!run("data."+source))continue;
    choose("source",source);
    if(run("data.study"))check(ids.sheet.href);
    assert.equal(ids.inspect.hidden,source!=="assets");
    for(const finish of source==="assets"?["on","off"]:["on"]){
      click("finish",finish);click("layout","all");
      assert.equal(ids.top.children.length,4);
      for(const fig of ids.top.children){
        check(fig.children[0].children[1].href);
        const frame=fig.children[1];
        assert.match(frame.children[0].src,new RegExp("^"+source+"/"+cam+"-"));
        assert.equal(frame.children[0].src.endsWith("off.jpg"),finish==="off");
      }
      if(source==="assets"){
        for(const z of ["1","2","4"]){
          click("zoom",z);
          if(run("data.points"))for(const pin of ["sky","shadow","detail"])click("presets",pin);
          const frame=ids.top.children[0].children[1],canvas=ids.detail.children[0].children[1];
          assert.equal(canvas.width,Math.ceil(418/Number(z)));
          for(const x of [0,400])for(const y of [0,300])frame.handlers.click({clientX:x,clientY:y});
          frame.handlers.keydown({key:"ArrowLeft",preventDefault(){},shiftKey:true});
          canvas.handlers.pointerdown({pointerId:2,clientX:80,clientY:40});
          canvas.handlers.pointermove({pointerId:2,clientX:160,clientY:80});
          canvas.handlers.lostpointercapture();
          assert(run("point.every(n=>n>=0&&n<=1)"));
        }
        ids.locate.onclick();assert(run("views.every(v=>v.mark.hidden)"));ids.locate.onclick();
      }
      click("layout","pair");assert.equal(ids.top.children.length,2);
      choose("first","fc");choose("second","r10b");choose("first","r10b");
      assert.equal(run("keys().join()"),"r10b,fc");
      click("layout","wipe");ids.swap.onclick();
      assert.equal(run("keys().join()"),"fc,r10b");
      assert.ok(ids.left.src.includes("-fc")&&ids.right.src.includes("-r10b"));
      ids.split.value="27";ids.split.oninput();assert.equal(ids.wipe.style["--split"],"27%");
      click("layout","all");
    }
  }
}
assert.equal(run("rect([850,650],[1,0],310,200,1).join()"),"540,0,310,200");
console.log("R10 lightbox controls passed,",seen.size,"local assets read");
