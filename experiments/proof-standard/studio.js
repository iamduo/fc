'use strict';
const $ = (s, parent = document) => parent.querySelector(s);
const $$ = (s, parent = document) => [...parent.querySelectorAll(s)];
const stage = $('#studio');
const inspector = $('#inspection');
const guide = $('#shortcuts');
const names = ['Headland','Motel','Chrome','Sea stack','Umbrella','Overlook','Back seat','Redwoods','Rear view','Bixby Creek'];
const roll = [1,2,3,4,0,6,7,5,8,9];
const stock = ['Portra 400','Ektar 100','CineStill 800T'];
const materials = ['Endura','Crystal Archive','Kodak 2383','Lab Scan M'];
const exposure = ['−1.0','−0.5','0.0','+0.5','+1.0'];
const fine = exposure.slice(1,4);
const axes = {stock:0,develop:1,output:2,finish:3};
const stages = ['library','develop','output','finish'];
const labels = [stock,exposure,materials,fine];
const pad = n => String(n).padStart(2,'0');
const frameNo = n => pad(roll.indexOf(n)+1);
const recipeName = e => e.join('-');
const printFile = (e, id = frame) => (id ? id + '/' : '') + recipeName(e) + '.jpg';
const dimensions = id => id===0 ? '1200 × 800' : '498 × 332';
const shown = (e, axis) => labels[axis][e[axis]] + (axis===1||axis===3?' EV':'');
const route = () => location.hash.slice(1);
const initial = [0,2,0,1];
const emptyRoll = () => ({
  current:0, picks:[0,3,9], photos:roll.map(()=>({prints:[[...initial]],index:0,undo:[],redo:[]}))
});
const storage = 'filmcomputer.proof-study.1';
let book = emptyRoll();
try {
  const saved = JSON.parse(localStorage.getItem(storage));
  if(saved?.photos?.length===10 && saved.photos.every(r=>r.undo && r.redo)) book = saved;
} catch { /* The study also works without persistent storage. */ }
function persist(){
  try{localStorage.setItem(storage,JSON.stringify(book))}catch{}
}
let frame=book.current, page=stages.concat('stock','history','export').includes(route()) ? route() : 'library';
let picksOnly=false, whole=false, wipe=52, trial, hold, lens=2, pos=[.5,.5];
const current = () => book.photos[frame];
const kept = () => current().prints[current().index];
const axis = () => axes[page];
const baseline = () => kept()[axis()];
const edited = () => trial!==undefined && trial!==baseline();
function candidate(i=trial) {
  const e = [...kept()];
  if(i!==undefined && axis()!==undefined)e[axis()]=i;
  return e;
}
const choices = () => labels[axis()]||[];
const iconData = {
  next:'M4 12h16m-7-7 7 7-7 7', back:'M20 12H4m7 7-7-7 7-7',
  previous:'m15 5-7 7 7 7', following:'m9 5 7 7-7 7',
  out:'M5 19 19 5M6 5h13v13', down:'m6 9 6 6 6-6',
  grid:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
  history:'M4 10a8.5 8.5 0 1 1 1 7M3 5v6h6M12 7v5l3 2',
  undo:'m8 4-5 5 5 5M3 9h11a5 5 0 1 1 0 10h-4',
  redo:'m16 4 5 5-5 5m5-5H10a5 5 0 1 0 0 10h4',
  full:'M2 5h20v14H2z', strip:'M2 5h20v14H2zM6 5v14m4-14v14m4-14v14m4-14v14',
  check:'m4 12 5 5L20 6', close:'M5 5l14 14M19 5 5 19',
  plus:'M4 12h16M12 4v16', minus:'M4 12h16', inspect:'M17 17l5 5M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0M6 10h8m-4-4v8',
  save:'M12 2v13m-5-5 5 5 5-5M3 16v5h18v-5',
  film:'M4 2h12v20H4zM4 6h12M4 18h12M16 8h5v12h-5M7 10h6m-6 4h3',
  info:'M12 10v7m0-10v.1M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0',
  pick:'M5 21V3m0 1h14l-3 5 3 5H5', layers:'m2 7 10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5',
  wipe:'M12 2v20M3 5h6M3 5v14h6M21 5h-6m6 0v14h-6'
};
const icon = (id,size=18)=>`<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="${iconData[id]}"/></svg>`;
const logo=`<svg width="34" height="30" viewBox="0 0 33 28" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="3.7"><path d="M2 26 16 2M8.8 26 20.8 5.5M15.6 26 25 10M22.4 26 29 15M29.2 26 32 21"/></svg>`;
const pencil = (i=0)=>`<svg class="pencil p${i%3}" aria-hidden="true" preserveAspectRatio="none" viewBox="0 0 110 60" fill="none" stroke="currentColor" stroke-linecap="round"><path d="M78 5C35 0 1 13 4 34C7 61 96 64 105 32C112 6 55 -2 28 11" stroke-width="3.6"/><path d="M83 7C48 -3 -3 18 6 39C18 61 96 55 103 32" stroke-width="1.3"/></svg>`;
const bars = (n)=>`<svg class="barcode" viewBox="0 0 129 26" preserveAspectRatio="none" aria-hidden="true" fill="currentColor">${Array.from({length:43},(_,i)=>`<rect x="${3*i}" width="${[.7,1.4,2.2,2.5][(i*i+n*i+Math.floor(i/5))%4]}" height="26"/>`).join('')}</svg>`;
const act=(id,label,inner,cls='',extra='')=>`<button type="button" class="${cls}" data-action="${id}" title="${label}" aria-label="${label}" ${extra}>${inner}</button>`;
const link=(id,inner,cls='',extra='')=>`<button type="button" data-page="${id}" class="${cls}" ${page===id?'aria-current="page"':''} ${extra}>${inner}</button>`;
const echo=(s)=>`<span class="mono">${s}</span>`;
const title = s=>s.charAt(0).toUpperCase()+s.slice(1);
const image = (e,id=frame)=>`<img data-file="${printFile(e,id)}" alt="${names[id]}, ${stock[e[0]]}, ${shown(e,1)}, ${materials[e[2]]}" draggable="false">`;
function mast(){
  return `<header class="mast">
    ${link('library',logo+'<span>Film Computer</span>','wordmark','aria-label="Go to the contact sheet"')}
    <nav aria-label="Darkroom">${stages.map(s=>link(s,title(s),s==='develop'&&page==='stock'?'parent':'')).join('')}</nav>
    <div class="mast-tools">
      ${link('history',icon('history',17)+'<span>Proofs</span>','proofs','aria-label="Proofs"')}
      ${link('export','Export '+icon('out',15),'btn solid export')}
    </div>
  </header>`;
}
function library(){
  const ids=roll.filter(i=>!picksOnly||book.picks.includes(i));
  const picked=book.picks.length;
  return `<section class="library layout">
  <div class="sheet-heading">
    <div><div class="eyebrow">Roll 01 <span>/</span> 35 mm</div><h1>Pacific <i>Coast</i></h1></div>
    <div class="filters">${act('all','Show all frames','All frames '+echo(roll.length),'',`aria-pressed="${!picksOnly}"`)}
    ${act('picks','Show picks','Picks '+echo(pad(picked)),'',`aria-pressed="${picksOnly}"`)}</div>
  </div>
  ${ids.length?`<div class="contacts">
    ${ids.map(id=>{
      const r=book.photos[id], marked=book.picks.includes(id);
      return `<article class="contact ${frame===id?'last':''}">
        <button data-frame="${id}" aria-label="Develop frame ${frameNo(id)}, ${names[id]}">${image(r.prints[r.index],id)}</button>
        <div class="edge"><button data-tag="${id}" aria-pressed="${marked}" aria-label="${marked?'Unpick':'Pick'} frame ${frameNo(id)}"><span>${frameNo(id)}${marked?pencil(id):''}</span></button>
        <span>${stock[r.prints[r.index][0]]}</span><b>▸</b></div></article>`;
    }).join('')}
  </div>`:'<div class="empty">Circle a frame number to add your first pick.</div>'}
  <div class="sheet-foot">
    <div class="sheet-info">${bars(13)}<span>FC–01<br>135 / 10</span></div>
    <span class="hint">Circle a number to pick a frame. Open a photograph to develop it.</span>
    ${link('develop','Resume '+frameNo(frame)+' '+icon('next'),'btn solid')}
  </div>
  </section>`;
}
const isPick = () => book.picks.includes(frame);
function frameLine(){
 const r=current();
 return `<div class="frame-line">
   <div class="left-tools">${link('library',icon('grid',16)+'<span>Pacific Coast</span>','roll-link','aria-label="Pacific Coast contact sheet"')}<span class="slash">/</span>
    ${act('previous','Previous frame',icon('previous',15))}<span class="mono">${frameNo(frame)} <i>/ 10</i></span>${act('following','Next frame',icon('following',15))}
    ${act('pick',isPick()?'Remove pick':'Pick frame',icon('pick',17),'flag',`aria-pressed="${isPick()}"`)}
   </div>
   <div class="right-tools">
   ${act('undo','Undo last kept change',icon('undo'),'tool',r.undo.length?'':'disabled')}
   ${act('redo','Redo last change',icon('redo'),'tool',r.redo.length?'':'disabled')}
   ${act('inspect','Inspect detail',icon('inspect',18)+'<span>Loupe</span>','tool loupe')}
   </div>
 </div>`;
}
function register(){
 return '<i class="reg tl"></i><i class="reg tr"></i><i class="reg bl"></i><i class="reg br"></i>';
}
function mark(i,text){
 return `<span class="written">${text}${i===baseline()?pencil(i):''}</span>`;
}
const option=(i,label,inner,cls='')=>`<button type="button" class="option ${cls}" data-choice="${i}" aria-pressed="${trial===i}" aria-label="${label}${baseline()===i?', kept':''}">${inner}</button>`;
function numericRow(steps){
 return `<div class="scale" style="--n:${steps.length}" role="group" aria-label="Exposure in EV">
   ${steps.map((n,i)=>option(i,n+' EV',mark(i,n),'number')).join('')}
 </div>`;
}
function develop(){
 return `<section class="easel develop">
  <div class="printBox">
    ${register()}<div class="edgeprint">${bars(9)}<span>FC ● ${frameNo(frame)}A</span> ${stock[kept()[0]]} <span>Film EV</span></div>
    <div id="photo" class="exposures ${whole?'whole':''}" data-sweep>
      ${exposure.map((v,i)=>`<div style="--i:${i}" class="band ${trial===i?'preview':''}">${image(candidate(i))}</div>`).join('')}
    </div>
    <div class="measure"></div>
    ${numericRow(exposure)}
  </div>
 </section>`;
}
function compare(){
 const film = page==='stock';
 const notes=film?['400  /  daylight','100  /  daylight','800  /  tungsten']:['Colour paper','Colour paper','Print film','Direct scan'];

 const key=film?'Film stock':'Output process';
 return `<section class="comparison ${film?'films':'papers'}">
    <div class="comparison-title"><h1>${film?'Film stock':'Output'}</h1><span class="mono">${film?'Negative / Linked detail':shown(kept(),0)+'  /  '+shown(kept(),1)}</span></div>
    <div class="proof-grid" aria-label="${key}">
    ${choices().map((name,i)=>option(i,name,`<div class="sample">${image(candidate(i))}${film?'<span class="focus-box"></span>':''}</div>
    ${film?`<div class="matching" aria-hidden="true">${image(candidate(i))}</div>`:''}
    <div class="label">${mark(i,pad(i+1))}<strong>${name}</strong><span class="mono">${notes[i]}</span></div>`,'tile')).join('')}
    </div>
 </section>`;
}
function finish(){
 return `<section class="easel finish">
   <div class="printBox">${register()}
    <div class="split" style="--x:${wipe}%" id="photo">
      ${image(candidate())}
      <div class="original">${image(candidate(1))}</div>
      <div class="divider"><i>‹ &nbsp; ›</i></div>
      <span class="before-tag">Before</span><span class="after-tag">Finish</span>
      <input aria-label="Before and after split" data-action="wipe" type="range" min="0" max="100" value="${wipe}">
    </div>
    <div class="measure"></div>
    ${numericRow(fine)}
   </div></section>`;
}
function keepButton(){
 const change=edited();
 return act('keep',change?'Keep '+shown(candidate(),axis()):'Kept',change?'Keep '+icon('check'):'Kept '+icon('check'),'btn '+(change?'yellow':'subtle'),change?'':'disabled');
}
function bar(){
 const film=page==='stock', output=page==='output', develop=page==='develop';
 const tag=film?'Negative':output?'Output':develop?'Film exposure':'Digital exposure';
 const toggle=develop?act('strip',whole?'Show test strip':'Show full frame',icon(whole?'strip':'full')+`<span>${whole?'Test strip':'Full frame'}</span>`,'tool mode',`aria-pressed="${whole}"`):'';
 const stockKey=develop?link('stock',icon('film',19)+'<span>'+stock[kept()[0]]+'</span>'+icon('down',15),'stock-key'):'';
 const advice=film||output?'Hold a proof to see it full size':develop?'Hold and slide to compare exposures':'Drag the line to check your finish';
 return `<footer class="workbar">
   <div class="left-tools">${stockKey}${!develop?`<div class="reading"><small>${tag}</small><strong>${shown(candidate(),axis())}</strong></div>`:''}</div>
   <span class="hint">${advice}</span>
   <div class="right-tools">${toggle}${film&&!edited()?link('develop',icon('back')+' Develop','mode'):''}
     ${edited()?act('reset','Discard preview',icon('close',17),'reset'):''}
     ${keepButton()}
   </div>
 </footer>`;
}
function historyView(){
 const r=current(), e=r.prints[r.index];
 return `<section class="layout log">
   <div class="sheet-heading"><div><div class="eyebrow">Pacific Coast <span>/</span> Frame ${frameNo(frame)}</div><h1>Kept <i>proofs</i></h1></div>
    ${link('develop','Back to print '+icon('next'),'btn outline')}</div>
   <div class="history-body">
     <div class="history-image">${image(e)}</div>
     <div class="revisions">
       <div class="eyebrow">Print record <span>/</span> ${pad(r.prints.length)}</div>
       ${r.prints.map((e,i)=>`<button data-recall="${i}" aria-pressed="${r.index===i}" aria-label="Restore print ${i+1}">
       ${image(e)}<div class="revision"><strong>${stock[e[0]]}</strong><small>${shown(e,1)} · ${materials[e[2]]}</small><small>Finish ${shown(e,3)}</small></div>
       <span class="written">${pad(i+1)}${r.index===i?pencil(i):''}</span></button>`).reverse().join('')}
       <p class="hint">${r.prints.length>1?'Choose a print to restore its settings.':'Keep a change to add the next proof.'}</p>
     </div>
   </div>
 </section>`;
}
function exportView(){
 const e=kept(), file=printFile(e), base='Pacific-Coast-'+frameNo(frame);
 return `<section class="layout delivery">
 <div class="sheet-heading"><div><div class="eyebrow">Pacific Coast <span>/</span> Frame ${frameNo(frame)}</div><h1>Final <i>print</i></h1></div>${link('finish',icon('back')+' Back to Finish','btn outline')}</div>
 <div class="parcel">
   <figure class="print">${image(e)}<figcaption><i>Pacific Coast</i><span class="mono">No. ${frameNo(frame)}</span></figcaption></figure>
   <aside class="ticket">
     <div class="receipt-head">${logo}<h2>Print record</h2>${bars(11+frame)}</div>
     <dl>${[['Film stock',stock[e[0]]],['Film exposure',shown(e,1)],['Output',materials[e[2]]],['Digital exposure',shown(e,3)],['File','JPEG / sRGB'],['Pixels',dimensions(frame)]].map(([k,v])=>`<div><dt>${k}</dt><dd>${v}</dd></div>`).join('')}</dl>
     <div class="save-actions">
       <a class="btn solid" data-file="${file}" data-download="jpeg" download="${base}.jpg">Save JPEG ${icon('save')}</a>
       <a class="btn outline" data-file="${file}.film.json" data-download="recipe" download="${base}.jpg.film.json">Save recipe ${icon('save')}</a>
     </div>
     <p>To replay this print in Film Computer, open the <a data-file="${frame}.png" data-download="source" download="${base}-source.png">source image</a> and load its recipe.</p>
   </aside>
 </div>
 </section>`;
}

let timer;
function notify(text){
  clearTimeout(timer);
  $('#notice').textContent=text;
  timer=setTimeout(()=>{$('#notice').textContent=''},2200);
}
function render(){
  const edit=axis()!==undefined;
  document.body.dataset.screen=page;
  document.body.classList.toggle('paper',!edit);
  document.title='Film Computer / '+title(page)+' — '+names[frame];
  const content=page==='library'?library():page==='history'?historyView():page==='export'?exportView():
    frameLine()+(page==='develop'?develop():page==='finish'?finish():compare())+bar();
  stage.innerHTML=mast()+'<main>'+content+'</main>';
  loadAssets();
  if(edit) bindProofs();
  const line=$('.sheet-foot');
  if(line)line.insertAdjacentHTML('beforeend',act('help','Controls and design standard',icon('info',19),'guide'));
}
function navigate(id,photo=frame){
  if(!stages.concat('history','stock','export').includes(id))id='library';
  $('#preview-value').textContent='';
  const cancel=edited()&&(page!==id||frame!==photo);
  clearTimeout(timer);
  $('#notice').textContent='';
  frame=book.current=photo;
  page=id;trial=baseline();hold=null;
  if(page==='library')picksOnly=false;
  if(page!==route())history.replaceState(null,'','#'+page);
  window.scrollTo(0,0);
  render();persist();
  if(cancel)notify('Preview closed. Your kept print is unchanged.');
}
function refreshChoice(){
  $$('.option').forEach((node,i)=>node.setAttribute('aria-pressed',String(i===trial)));
  $('#preview-value').textContent=(edited()?'Preview ':'Kept ')+shown(candidate(),axis());
  if(page==='develop')$$('.band').forEach((b,i)=>b.classList.toggle('preview',i===trial));
  if(page==='finish')assignFile($('#photo > img'),printFile(candidate()));
  const old=$('.workbar');
  if(old)old.outerHTML=bar();
}
function preview(i){
  if(i===trial||i<0||i>=choices().length)return;
  trial=i;refreshChoice();
}
function bindProofs(){
  const targets=$$('.option');
  const strip=$('[data-sweep]');
  function locate(e){
    if(hold.zone===strip){
      const box=strip.getBoundingClientRect();
      return Math.min(4,Math.max(0,Math.floor(5*(e.clientX-box.x)/box.width)));
    }
    let index=0,min=Infinity;
    targets.forEach((b,i)=>{
      const r=b.getBoundingClientRect();
      const d=Math.hypot(e.clientX-r.left-r.width/2,e.clientY-r.top-r.height/2);
      if(d<min){index=i;min=d}
    });
    return index;
  }
  function begin(e){
    if(hold||e.button!==0||!e.isPrimary)return;
    e.preventDefault();
    hold={zone:e.currentTarget,id:e.pointerId,start:trial};
    hold.zone.setPointerCapture(e.pointerId);
    preview(locate(e));
    if(page==='output'||page==='stock'){
      hold.wait=setTimeout(()=>{
        if(!hold)return;
        const proof=document.createElement('div');
        proof.className='large-proof';
        proof.innerHTML=image(candidate())+'<span></span>';
        stage.append(proof); showLabel();
      },200);
    }else stage.classList.add('pressing');
  }
  function showLabel(){
    const overlay=$('.large-proof');
    if(!overlay)return;
    assignFile($('img',overlay),printFile(candidate()));
    $('span',overlay).textContent=shown(candidate(),axis());
  }
  function end(e,abort=false){
    if(!hold||e.pointerId!==hold.id)return;
    clearTimeout(hold.wait);
    if(abort)preview(hold.start);
    hold=null;
    $('.large-proof')?.remove();
    stage.classList.remove('pressing');
  }
  for(const el of strip?[strip,...targets]:targets){
    el.onpointerdown=begin;
    el.onpointermove=e=>{if(hold&&hold.id===e.pointerId){preview(locate(e));showLabel()}};
    el.onpointerup=e=>end(e);
    el.onpointercancel=el.onlostpointercapture=e=>end(e,true);
    el.oncontextmenu=e=>e.preventDefault();
  }
}
function keep(){
  if(!edited())return;
  const r=current(), e=candidate();
  r.prints.push(e);
  restore(r.prints.length-1);
  const circle=$('.option[aria-pressed="true"] .pencil');
  if(circle)circle.classList.add('inking');
  notify('Kept  /  '+shown(e,axis()));
}
// Saved prints are permanent. Undo and redo move through visits to those prints.
function restore(n,step){
  const r=current();
  if(n===undefined||n<0||n>=r.prints.length||n===r.index)return;
  if(!step)r.redo.length=0;
  (step==='undo'?r.redo:r.undo).push(r.index);
  r.index=n;
  trial=baseline();
  $('#preview-value').textContent='';
  persist();render();
}
function recall(n,step){
  restore(n,step);
  notify('Proof '+pad(current().index+1)+'  /  '+names[frame]);
}
function pick(id){
  const list=book.picks;
  if(list.includes(id))list.splice(list.indexOf(id),1);else list.push(id);
  persist();render();
  const circle=$('[data-tag="'+id+'"] .pencil');
  if(circle)circle.classList.add('inking');
}
function inspect(){
  pos=[.5,.5];lens=2;
  const prior=edited()?printFile(kept()):frame+'.png';
  inspector.innerHTML=`<div class="inspect-head">
     <div>${icon('inspect',21)} Inspect <span class="mono">${frameNo(frame)}A</span></div>
     ${act('close','Close inspection',icon('close',22))}
   </div>
   <div class="split magnified" style="--x:50%">
     <img data-file="${printFile(candidate())}" alt="Current proof">
     <div class="original"><img alt="Reference" data-file="${prior}"></div>
     <div class="divider"><i>‹ &nbsp; ›</i></div>
     <span class="before-tag">${edited()?'Kept':'Source'}</span><span class="after-tag">Proof</span>
     <input type="range" min="0" max="100" value="50" data-action="wipe" aria-label="Slide to compare">
   </div>
   <div class="zoom-tools">
     <button aria-label="Position the loupe" class="overview">${image(candidate())}<i></i></button>
     <span>Drag on the thumbnail to move the loupe.</span>
     <div>${[1,2,4,8].map(n=>`<button data-power="${n}">${n}×</button>`).join('')}</div>
   </div>`;
  loadAssets();
  inspector.showModal();
  const small=$('.overview');
  const aim=e=>{
    const r=small.getBoundingClientRect();
    pos=[(e.clientX-r.left)/r.width,(e.clientY-r.top)/r.height];positionLoupe();
  };
  small.onpointerdown=e=>{small.setPointerCapture(e.pointerId);aim(e)};
  small.onpointermove=e=>{if(small.hasPointerCapture(e.pointerId))aim(e)};
  small.onkeydown=e=>{
    const d={ArrowRight:[1,0],ArrowLeft:[-1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}[e.key];
    if(d){e.preventDefault();pos=pos.map((v,i)=>v+d[i]/(2*lens));positionLoupe()}
  };
  positionLoupe();
}
function positionLoupe(){
  const half=.5/lens;
  const [x,y]=pos.map(n=>Math.max(half,Math.min(n,1-half)));
  $$('.magnified img').forEach(im=>{im.style.transform=`translate(${(0.5-x)*lens*100}%,${(0.5-y)*lens*100}%) scale(${lens})`});
  $('.overview i').style.cssText=`width:${100/lens}%;height:${100/lens}%;left:${100*x}%;top:${100*y}%`;
  $$('[data-power]').forEach(el=>el.setAttribute('aria-pressed',String(+el.dataset.power===lens)));
}
function help(){
  guide.innerHTML=`<div class="inspect-head"><b>Film Computer</b>${act('close','Close',icon('close'))}</div>
  <h2>Working with proofs</h2>
  <p>Open one of ten sample frames. Hold a proof to see the whole print, slide to compare and release to return to the choices. The pencil circle stays on your saved setting until you choose Keep.</p>
  <p>Use number keys to preview, Return to keep and Escape to cancel. Press P to pick a frame, L for the loupe and ? for this guide.</p>
  <p>The study remembers your choices in this browser when storage is available. Export saves a JPEG, the original and a recipe as separate files.</p>
  <a class="btn solid" href="standard.html">Design standard ${icon('next')}</a>`;
  guide.showModal();
}
document.addEventListener('input',e=>{
  if(e.target.dataset.action!=='wipe')return;
  const split=e.target.closest('.split');
  const v=+e.target.value;
  if(!inspector.open)wipe=v;
  split.style.setProperty('--x',v+'%');
});
function actOn(key){
  switch(key){
    case 'close':return (inspector.open?inspector:guide).close();
    case 'undo':case 'redo':return recall(current()[key].pop(),key);
    case 'all':picksOnly=false;return render();
    case 'picks':picksOnly=!picksOnly;return render();
    case 'pick':return pick(frame);
    case 'inspect':return inspect();
    case 'help':return help();
    case 'keep':return keep();
    case 'reset':return preview(baseline());
    case 'strip':whole=!whole;return render();
    case 'previous':case 'following':return navigate(page,roll[(roll.indexOf(frame)+(key==='previous'?-1:1)+roll.length)%roll.length]);
  }
}
document.addEventListener('click',e=>{
  const b=e.target.closest('button');
  if(!b)return;
  const d=b.dataset;
  if(d.page&&d.page!==page)navigate(d.page);
  if('tag'in d)pick(+d.tag);
  if('frame'in d)navigate('develop',+d.frame);
  if('choice'in d&&e.detail===0)preview(+d.choice);
  if('recall'in d)recall(+d.recall);
  if('power'in d){lens=+d.power;positionLoupe()}
  if(d.action)actOn(d.action);
});
document.addEventListener('keydown',e=>{
  if(e.ctrlKey||e.metaKey||e.altKey||guide.open||inspector.open||hold)return;
  const k=e.key.toLowerCase();
  if(k==='?'){e.preventDefault();help();return}
  if(k==='escape'){
    if(edited())actOn('reset');
    else navigate(page==='stock'?'develop':'library');
    return;
  }
  if(axis()===undefined)return;
  if(k==='p')actOn('pick');
  if(k==='l')inspect();
  if(e.target.tagName==='INPUT')return;
  if(e.key==='Enter'&&e.target.tagName!=='BUTTON'){keep();return}
  if(/^[1-5]$/.test(k)) preview(+k-1);
  if(k==='arrowleft'||k==='arrowright'){e.preventDefault();preview(trial+(k==='arrowleft'?-1:1))}
});
window.addEventListener('hashchange',()=>navigate(route()));
trial=baseline();render();
