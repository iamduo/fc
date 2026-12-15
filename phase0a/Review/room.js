'use strict';
const $ = id => document.getElementById(id);
const stage=$('stage'), n2=n=>String(n).padStart(2,'0'), letter=n=>'ABCDE'[n];
const clock=()=>new Date().toISOString();
const esc=s=>String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const hex=b=>Array.from(new Uint8Array(b),x=>x.toString(16).padStart(2,'0')).join('');
const token=()=>hex(crypto.getRandomValues(new Uint8Array(6)));
const lookup=new Map(studyFrames.map(f=>[f.id,f]));
const storageKey='film-computer-0a-'+edition;
const path=v=>'images/'+v+'.png';
const shuffle=items=>{
  const a=items.slice();
  for(let i=a.length-1;i>0;i--){const j=Math.floor(Math.random()*(i+1));[a[j],a[i]]=[a[i],a[j]]}
  return a;
};
const studyName=x=>x.mode==='negative'?'Print study':'Slide study';
let storage=true,historyList=[],s=null,active=0,versions=[],current,zoom=false,flash;
function message(t){$('toast').textContent=t;clearTimeout(flash);flash=setTimeout(()=>$('toast').textContent='',3400)}
try{historyList=JSON.parse(localStorage.getItem(storageKey)||'[]');localStorage.setItem(storageKey,JSON.stringify(historyList))}catch{storage=false}
function save(){
  if(!s)return;
  historyList=[s,...historyList.filter(x=>x.id!==s.id)];
  try{localStorage.setItem(storageKey,JSON.stringify(historyList))}catch{storage=false}
  statusText()
}
function statusText(){
  $('storage').textContent=storage?'Progress is stored locally in this browser. Save responses also downloads a JSON copy you can resume later.':'Browser storage is unavailable. Download your responses before leaving this page.';
}
function download(){
  if(!s)return;
  const url=URL.createObjectURL(new Blob([JSON.stringify(s,null,2)],{type:'application/json'}));
  const a=document.createElement('a');a.href=url;
  a.download=`film-0a-${s.mode}-${s.id}-${s.phase}.json`;
  a.click();setTimeout(()=>URL.revokeObjectURL(url),2000)
}
$('save').onclick=download;
$('home').onclick=()=>{save();home()};
$('info').onclick=()=>{$('guide').showModal()};
$('close').onclick=()=>$('guide').close();
$('credits').innerHTML='<p>Photographs from the PIXLS.US Play Raw community. Camera previews have been oriented and reduced. Study variants were developed from the original RAW files using Andrea Volpato’s spektrafilm 0.3.3. Adapted photographs retain their source license.</p>'+studyFrames.map(f=>`<p><a href="${f.url}" target="_blank" rel="noreferrer">${esc(f.title)}</a> · ${esc(f.credit)} · <a href="${f.license}" target="_blank" rel="noreferrer">CC BY-SA 4.0</a></p>`).join('');
statusText();
function page(html){
  stage.innerHTML=html;
  $('save').hidden=!s;
  window.scrollTo(0,0);
}
function cover(label,title,intro,body){
  const photo=studyFrames[1];
  page(`<div class="cover"><figure><img class="coverphoto" src="images/${photo.ref}" alt="Traffic lights reflected on a wet street"><figcaption class="caption"><span>${esc(photo.title)} · ${esc(photo.credit)}</span><span>Camera preview</span></figcaption></figure>
  <section class="copy"><div class="tag">${label}</div><h1>${title}</h1><p>${intro}</p>${body}</section></div>`)
}
function home(){
  s=null;
  const past=historyList.map((r,i)=>`<div class="row"><button data-resume="${i}">${r.phase==='done'?'View':'Resume'} ${studyName(r).toLowerCase()} · ${esc(r.id.slice(0,6))} ↗</button><span>${r.phase==='done'?'Complete':r.phase==='pause'||r.phase==='pair'?'Recheck':r.answers.length+' / 12'}</span></div>`).join('');
  cover('Phase 0A &nbsp; / &nbsp; Blind review','Which print<br> would you keep?','Twelve photographs, five versions each. Choose the one you would deliver. In a later sitting, compare your picks again in pairs.',
    `<div class="actions"><button id="negative" class="primary">Start print study &nbsp; →</button><button id="slide" class="outline">Start separate slide study</button></div>
    <p class="light">Settings stay hidden. You can record a tie or reject all versions. Each new study gets a private session code.</p>
    <div class="list">${past}<button id="load">Open saved responses ↑</button></div>`);
  $('negative').onclick=()=>start('negative');$('slide').onclick=()=>start('slide');
  $('load').onclick=()=>$('picker').click();
  stage.querySelectorAll('[data-resume]').forEach(b=>b.onclick=()=>{s=historyList[+b.dataset.resume];draw()})
}
function start(mode){
  if(!globalThis.crypto?.subtle){
    message('This browser cannot build blind pairs. Open this local page in a current version of Chrome or Safari.');
    return;
  }
  s={edition,id:token(),mode,created:clock(),phase:'intent',order:shuffle(studyFrames.map(f=>f.id)),answers:[],checks:[],trial:null};
  next();
}
function next(){
  const f=lookup.get(s.order[s.answers.length]);
  if(f){
    s.trial={frame:f.id,intent:'',strip:shuffle(f[s.mode].map(v=>v[0])),started:clock()};
    s.phase='intent'
  }else{
    s.trial=null;
    s.queue=shuffle(s.answers.filter(a=>a.verdict==='pick').map(a=>a.frame));
    s.phase=s.queue.length?'pause':'done';s.firstPassEnd=clock();if(!s.queue.length)s.finished=s.firstPassEnd
  }
  draw()
}
function change(phase){s.phase=phase;draw()}
function draw(){
  save();zoom=false;active=0;
  if(s.phase==='pause'||s.phase==='done'){
    const done=s.phase==='done',k=s.queue.length,pass=done?'Review saved':'First pass saved';
    cover(studyName(s)+' &nbsp; / &nbsp; '+esc(s.id.slice(0,6)),pass,
       `You chose a version for ${k} of 12 photographs. ${done?(k?'You also reviewed '+s.checks.length+' pairs.':'There are no pairs to review.'):'Take a break before the second pass. Resume from this browser or open your response file later.'}`,
       `<div class="actions"><button id="export" class="primary">Download responses ↓</button>${done?'':'<button id="pairs" class="outline">Begin blind recheck →</button>'}<button id="menu">Return home</button></div><p class="light">${storage?'Saved in this browser.':'Please download a copy before closing.'} No results are sent automatically.</p>`);
    $('export').onclick=download;$('menu').onclick=home;
    if(!done)$('pairs').onclick=async()=>{ $('pairs').disabled=true;try{await makePairs()}catch(e){$('pairs').disabled=false;message('Could not load the recheck. Try a current browser.')} };
    return;
  }
  const pair=s.phase==='pair',ref=s.phase==='intent',trim=s.phase==='trim';
  const photo=pair?s.queue[s.checks.length]:s.trial.frame;
  const frame=lookup.get(photo), t=pair?s.answers.find(x=>x.frame===photo):s.trial;
  current=frame;
  versions=pair?s.pairs[s.checks.length]:ref?[]:trim?t.trims:t.strip;
  const num=pair?s.checks.length:s.answers.length, total=pair?s.queue.length:s.order.length;
  const phase=ref?'Intent':pair?'Blind recheck':trim?'Print brightness':'Contact sheet';
  const title=ref?'What should stay?':pair?'Which would you deliver?':trim?'Fine-tune the print':s.mode==='slide'?'Choose a slide':'Choose a print';
  const sub=ref?'This is the camera preview. Before you see the variants, note what matters to you in the photograph.':
    pair?'Compare the two versions. A tie is a valid result, even if they look identical.':
    trim?'Compare three brightness settings for your pick. One is unchanged.':
    'Compare A through E. Click a photograph to inspect detail. Use the arrow keys to switch.';
  const alt=ref?'Camera preview':'Version A';
  const src=ref?'images/'+frame.ref:path(versions[0]);
  page(`<section class="work ${ref?'ref':''}"><div class="row meta"><span class="micro">${studyName(s)} &nbsp; / &nbsp; ${phase}</span>
  <div class="spacer"></div><div class="meter">${Array.from({length:total},(_,i)=>`<i class="${i<num?'past':i===num?'now':''}"></i>`).join('')}</div>
  <span class="counter">${n2(num+1)} / ${n2(total)}</span></div>
  <div class="grid"><section class="desk">
  <button class="photo" id="photo" aria-label="Toggle magnification"><img id="hero" alt="${alt}" src="${src}"></button>
  <div class="subbar"><span id="label">${alt} &nbsp; · &nbsp; ${esc(frame.credit)}</span><button id="zoom">Enlarge +</button></div>
  <div class="strip ${versions.length<5?'short':''}">${versions.map((v,i)=>`<button class="tile" aria-label="Version ${letter(i)}" data-tile="${i}" aria-pressed="${!i}"><img src="${path(v)}" alt=""><span>${letter(i)}</span></button>`).join('')}</div>
  </section><aside class="rail"><div class="tag">${esc(frame.title)}</div><h2>${title}</h2><p>${sub}</p>
  ${ref?`<textarea id="thought" rows="3" maxlength="300" placeholder="A detail, mood or quality of light…" aria-label="Your intent">${esc(t.intent)}</textarea>
  <div class="actions"><button class="primary" id="show">Show five versions →</button></div>`:
  `${t.intent?'<div class="intent"><span class="micro">Your note</span>'+esc(t.intent)+'</div>':''}
  <div class="decision"><button class="primary" id="choose" disabled>Choose A →</button>
  ${trim?'<button id="keep">Keep original pick</button><button id="back">Back to five</button>':'<button id="tie">No meaningful difference</button><button id="none">None acceptable</button>'}</div>`}
  <div class="note">${storage?'Saved locally':'Download to keep'} &nbsp; · &nbsp; ${esc(s.id.slice(0,6))}</div></aside></div></section>`);
  $('photo').onclick=toggleZoom;$('zoom').onclick=()=>toggleZoom();
  if(ref){
    $('thought').oninput=e=>{t.intent=e.target.value;save()};
    $('show').onclick=()=>{t.intent=t.intent.trim();if(!t.intent){$('thought').focus();message('Add a brief note, or enter “open” if you have no preference.');return}t.seen=clock();change('strip')}
  }else{
    stage.querySelectorAll('[data-tile]').forEach(b=>b.onclick=()=>select(+b.dataset.tile));
    $('choose').onclick=()=>{
      if(s.phase==='strip'&&s.mode==='negative'){
        t.initial=versions[active];t.trims=shuffle(frame.negative.find(v=>v[0]===t.initial));change('trim');
      }else finish('pick',versions[active])
    };
    if(trim){
      $('keep').onclick=()=>finish('pick',t.initial);
      $('back').onclick=()=>{const i=t.strip.indexOf(t.initial);delete t.initial;delete t.trims;change('strip');select(i)}
    }else{
      $('tie').onclick=()=>finish('tie',null);
      $('none').onclick=()=>finish('reject',null)
    }
    select(0)
  }
}
function toggleZoom(e){
  zoom=!zoom;
  const box=$('photo'),b=box.getBoundingClientRect();
  box.style.setProperty('--x',e&&e.detail?100*(e.clientX-b.left)/b.width+'%':'50%');
  box.style.setProperty('--y',e&&e.detail?100*(e.clientY-b.top)/b.height+'%':'50%');
  box.classList.toggle('zoom',zoom);$('zoom').textContent=zoom?'Fit image −':'Enlarge +';
}
function select(i){
  if(i<0||i>=versions.length)return;
  active=i;
  const im=$('hero'),use=$('choose');
  use.textContent=(s.phase==='trim'?'Save ':'Choose ')+letter(i)+' →';
  use.disabled=true;im.style.visibility='hidden';im.alt='Version '+letter(i);
  im.onload=()=>{if(im.complete && im.naturalWidth){im.style.visibility='visible';use.disabled=false}};
  im.onerror=()=>{use.disabled=true;message('Missing study image. Keep the images folder with this page.')};
  im.src=path(versions[i]);if(im.complete&&im.naturalWidth)im.onload();
  $('label').textContent='Version '+letter(i)+'   ·   '+current.credit;
  stage.querySelectorAll('[data-tile]').forEach((b,j)=>b.setAttribute('aria-pressed',i===j?'true':'false'));
}
function finish(verdict,chosen){
  if(s.phase==='pair'){
    s.checks.push({frame:current.id,pair:versions,chosen,verdict,at:clock()});
    if(s.checks.length===s.queue.length){s.finished=clock();s.phase='done'}
    draw()
  }else{
    s.answers.push({...s.trial,verdict,chosen,at:clock()});
    next()
  }
}
async function reference(frame,mode){
    const ids=frame[mode].map(a=>a[0]);
    const digests=await Promise.all(ids.map(async id=>hex(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(id)))));
    const base=ids[digests.indexOf(frame.check[mode])];
    if(!base)throw Error('Missing reference');
    return base;
}
async function makePairs(){
  const session=s, pairs=[];
  for(const f of session.queue){
    const frame=lookup.get(f),pick=session.answers.find(a=>a.frame===f).chosen;
    const base=await reference(frame,session.mode);
    pairs.push(shuffle([pick,base]))
  }
  if(s!==session)return;
  s.pairs=pairs;s.recheckStart=clock();change('pair')
}
document.addEventListener('keydown',e=>{
  if(!s||$('guide').open||e.ctrlKey||e.metaKey||e.altKey||e.target.tagName==='TEXTAREA'||!$('hero'))return;
  if(e.key==='Escape'&&zoom||e.key.toLowerCase()==='z')toggleZoom();
  if(!versions.length)return;
  if(e.key==='ArrowRight'||e.key==='ArrowLeft'){e.preventDefault();select((active+(e.key==='ArrowRight'?1:-1)+versions.length)%versions.length)}
  if(/^[a-e]$/i.test(e.key))select('ABCDE'.indexOf(e.key.toUpperCase()));
});
$('picker').onchange=async e=>{
  const file=e.target.files[0]; if(!file)return;
  e.target.value='';
  try{
    const r=JSON.parse(await file.text());
    if(r.edition!==edition||!/^[a-f0-9]{12}$/.test(r.id)||!['negative','slide'].includes(r.mode)||new Set(r.order).size!==12||r.order.length!==12||!r.order.every(id=>lookup.has(id)))throw Error();
    if(!Array.isArray(r.answers)||!Array.isArray(r.checks)||r.answers.length>12)throw Error();
    const same=(a,b)=>Array.isArray(a)&&a.length===b.length&&a.slice().sort().every((x,i)=>x===b.slice().sort()[i]);
    const checkTrial=(a,i,trim)=>{
      if(!a||a.frame!==r.order[i]||typeof a.intent!=='string'||a.intent.length>300)throw Error();
      const groups=lookup.get(a.frame)[r.mode];
      if(!same(a.strip,groups.map(g=>g[0])))throw Error();
      if(trim){
        const g=groups.find(g=>g[0]===a.initial);
        if(r.mode!=='negative'||!g||!same(a.trims,g))throw Error();
      }else if('trims' in a||'initial' in a)throw Error();
    };
    const checkVerdict=(a,ids)=>{
      if(a.verdict==='pick'?!ids.includes(a.chosen):(!['tie','reject'].includes(a.verdict)||a.chosen!==null))throw Error();
    };
    r.answers.forEach((a,i)=>{
      checkTrial(a,i,r.mode==='negative'&&a.verdict==='pick');
      checkVerdict(a,a.trims||a.strip);
    });
    if(['intent','strip','trim'].includes(r.phase)){
      if(r.answers.length>=12||r.checks.length)throw Error();
      checkTrial(r.trial,r.answers.length,r.phase==='trim');
    }else{
      if(r.trial!==null||r.answers.length!==12||!same(r.queue,r.answers.filter(a=>a.verdict==='pick').map(a=>a.frame)))throw Error();
      if(r.phase==='pause'){
        if(!r.queue.length||r.checks.length)throw Error();
      }else{
        if(r.phase==='pair'?r.checks.length>=r.queue.length:r.phase!=='done'||r.queue.length!==r.checks.length)throw Error();
        if(r.queue.length&&(!Array.isArray(r.pairs)||r.pairs.length!==r.queue.length))throw Error();
        for(let i=0;i<r.queue.length;i++){
          const fid=r.queue[i],pick=r.answers.find(a=>a.frame===fid).chosen;
          const base=await reference(lookup.get(fid),r.mode);
          const pair=r.pairs[i];
          if(!same(pair,[pick,base]))throw Error();
          if(i<r.checks.length){
            const a=r.checks[i];
            if(a.frame!==fid||!Array.isArray(a.pair)||a.pair.length!==2||a.pair.some((v,j)=>pair[j]!==v))throw Error();
            checkVerdict(a,pair);
          }
        }
      }
    }
    const previous=historyList.find(a=>a.id===r.id);
    const progress=x=>10*(x.answers.length+x.checks.length)+['intent','strip','trim','pause','pair','done'].indexOf(x.phase);
    if(previous&&progress(previous)>progress(r)){message('This browser already has a later version. Resume it below.');return}
    s=r;draw();
  }catch{s=null;home();message('Choose a valid response file from this edition.')}
};
home()
