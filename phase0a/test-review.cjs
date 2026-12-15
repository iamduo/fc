// Local unit tests of the study logic. All event stubs, sessions and downloads stay in memory.
const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const path=require('node:path'),crypto=require('node:crypto').webcrypto;
const read=file=>fs.readFileSync(path.join(__dirname,file),'utf8');
const photos=JSON.parse(read('private/key.json')).photos;
const keyed=id=>photos.find(x=>x.reviewID===id);
function mount(store=new Map(),blocked=false){
  const map=new Map(),events={},tiles=[],resume=[],roots=new Set();
  const html=read('Review/index.html');
  let blob;
  const create=(id='')=>({
    id,style:{setProperty(){}},dataset:{},classList:{toggle(){}},focus(){},setAttribute(k,v){this[k]=v},
    getBoundingClientRect(){return {left:0,top:0,width:100,height:100}},
    complete:true,naturalWidth:1440,click(){if(!this.disabled&&this.onclick)return this.onclick()},
    querySelectorAll(sel){return sel==='[data-tile]'?tiles:resume},
    set innerHTML(v){
      this.html=v;
      if(this.id!=='stage')return;
      for(let k of map.keys())if(!roots.has(k))map.delete(k);
      tiles.length=resume.length=0;
      for(const [,key] of v.matchAll(/\bid="([^"]+)"/g))map.set(key,create(key));
      for(const [,key,value] of v.matchAll(/data-(tile|resume)="(\d+)"/g)){
        const item=create();item.dataset[key]=value;(key==='tile'?tiles:resume).push(item);
      }
    }
  });
  for(const [,id] of html.matchAll(/\bid="([^"]+)"/g)){map.set(id,create(id));roots.add(id)}
  const el=id=>map.get(id),click=id=>{assert(el(id),'Missing action '+id);return el(id).click()};
  const ctx=vm.createContext({crypto, Blob, TextEncoder, console,
    window:{scrollTo(){}},clearTimeout(){},setTimeout(){},
    URL:{createObjectURL(b){blob=b;return 'test'},revokeObjectURL(){}},
    localStorage:{getItem:k=>store.get(k),setItem(k,v){if(blocked)throw Error('no storage');store.set(k,v)}},
    document:{createElement:()=>create(),getElementById:el,addEventListener(k,f){events[k]=f}}});
  const run=c=>vm.runInContext(c,ctx);
  for(const [,f] of html.matchAll(/<script src="([^"]+)"/g))run(read('Review/'+f));
  return {el,click,run,tiles,resume,store,ctx,
    key:key=>events.keydown({key,target:{tagName:'BUTTON'},preventDefault(){}}),
    state:()=>structuredClone(run('s')),
    async dump(){click('save');return JSON.parse(await blob.text())},
    async load(r){await el('picker').onchange({target:{files:[{text:()=>JSON.stringify(r)}]}})},
    intent(){el('thought').oninput({target:{value:'Synthetic <test> note'}});click('show');assert.equal(tiles.length,5)}
  };
}
async function trial(mode){
  let u=mount();u.click(mode);
  u.click('show');assert.equal(u.state().phase,'intent');
  for(let i=0;i<12;i++){
    u.intent();assert.equal(u.state().phase,'strip');assert(u.el('stage').html.includes('&lt;test&gt;'));
    u.key('c');u.click('photo');u.key('ArrowRight');assert.equal(u.tiles[3]['aria-pressed'],'true');
    assert(u.run('zoom'));u.key('Escape');assert(!u.run('zoom'));
    if(i===8){u.click('tie');continue}
    if(i>8){u.click('none');continue}
    let t=u.state().trial, cells=keyed(t.frame)[mode];
    let group=cells[i<2?2:i%2?0:4];
    u.tiles[t.strip.indexOf(group[0].id)].click();u.click('choose');
    if(mode==='negative'){
      assert.equal(u.state().phase,'trim');
      if(i===0){u.click('back');u.click('choose');u=mount(u.store);u.resume[0].click();assert.equal(u.state().phase,'trim')}
      if(i%2===0)u.click('keep');
      else{u.tiles[u.state().trial.trims.indexOf(group[1].id)].click();u.click('choose')}
    }
    if(i===1){
      const saved=await u.dump(); u=mount();await u.load(saved);
      assert.equal(u.state().answers.length,2);
    }
  }
  assert.equal(u.state().phase,'pause');const pause=await u.dump();
  u=mount(new Map(),true);await u.load(pause);assert.equal(u.state().phase,'pause');
  await u.click('pairs');assert.equal(u.state().phase,'pair');
  for(let i=0;i<8;i++){
    let s=u.state(),f=s.queue[i],pair=s.pairs[i],pick=s.answers.find(x=>x.frame===f).chosen;
    let base=keyed(f)[mode][2][0].id;
    assert.deepEqual(pair.slice().sort(),[pick,base].sort());
    let index=s.order.indexOf(f);
    if(index===4)u.click('tie');
    else if(index===5)u.click('none');
    else{u.tiles[pair.indexOf(index===3?base:pick)].click();u.click('choose')}
    if(i===2){
      const saved=await u.dump();u=mount();await u.load(saved);
      assert.equal(u.state().checks.length,3);
    }
  }
  assert.equal(u.state().phase,'done');
  const done=await u.dump();u=mount();await u.load(done);assert.equal(u.state().phase,'done');
  await u.load(pause);assert.equal(u.state().phase,'done');
  let broken=structuredClone(done);broken.pairs[0][0]='bad';u=mount();await u.load(broken);
  assert.equal(u.state(),null);
  return {done,pause}
}
(async()=>{
  const print=await trial('negative'),slide=await trial('slide');
  const u=mount();u.click('negative');
  for(let i=0;i<12;i++){u.intent();u.click('tie')}
  assert.equal(u.state().phase,'done');
  const blank=await u.dump();
  const v=mount();await v.load(blank);assert.equal(v.state().phase,'done');
  // Send synthetic fixtures only to a local test process for scoring, never to study folders.
  const program=`
import sys, json, tempfile
from pathlib import Path
import score
a,b,c,d=json.load(sys.stdin)
with tempfile.TemporaryDirectory() as td:
    def file(name,s):
        p=Path(td)/name
        p.write_text(json.dumps(s))
        return p
    aa,bb,cc,dd=[file(str(i),s) for i,s in enumerate((a,b,c,d))]
    text=score.report([aa,bb,cc])
    assert '4 / 24' in text and '3 / 12' in text and '13 ties, 3 rejected sets' in text,text
    assert '1 pairs · 1 picks' in text and '2 pairs · 2 picks' in text
    for group in ([aa,aa],[dd],[file('foreign',dict(a,edition='wrong'))],[file('synthetic',dict(b,synthetic=True))]):
        try: score.report(group)
        except ValueError: continue
        raise AssertionError('invalid record passed')
    a['checks'][0]['pair'][0]='bad'
    try: score.report([file('broken',a)])
    except ValueError: pass
    else: raise AssertionError('corrupt pair passed')
`;
  require('node:child_process').execFileSync('python3',['-B','-c',program],{cwd:__dirname,
      input:JSON.stringify([print.done,slide.done,blank,print.pause]),stdio:['pipe','inherit','inherit']});
  console.log('Passed simulated print, slide, no-pick, resume, pairing, export, scoring and invalid-record tests.');
})().catch(e=>{console.error(e);process.exitCode=1});
