(async () => {
  const root=document.getElementById('fc-emulsion');
  const $=selector=>root.querySelector(selector);
  const buttons=[...root.querySelectorAll('nav button')];
  const screen=$('.screen'), g=screen.getContext('2d',{alpha:false});
  const play=$('.play'), scene=$('.surface'), band=$('input');
  const all=$('.filter button'), sampleButton=$('.sample'), reset=$('.reset');
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const imgs={};
  await Promise.all(Object.entries(sources).map(async ([k,path])=>{
    const im=new Image();im.src=path;await im.decode();imgs[k]=im;
  }));
  const textures=maps(imgs);
  $('.thumb').style.backgroundImage='url('+sources.coast+')';
  const cuts=[0,3.5,16.4,23.9,32];
  const length=cuts[4];
  const sampleBands=[16,32,52];
  const names=['Red','Green','Blue'], dyes=['Yellow','Magenta','Cyan'];
  let time=reduced.matches ? 11.7 : .72, running=!reduced.matches, point=0, bandIndex=null, full=false, angle=[0,0];
  let stage=0, last=null, frame=0, gesture=null, lastShot='';
  let geometry, exposureMap, base, light, focused, rays, sceneKey, lightKey, focusKey;

  // Cache only the current camera and lighting passes. When turning the
  // model, trace fewer rays, then resolve at full resolution on release.
  function prepare(negative,k,dragging) {
    const w=screen.clientWidth,h=screen.clientHeight;
    const density=dragging ? Math.min(1,Math.sqrt(195000/(w*h))) :
      Math.min(2.4,Math.max(1.65,devicePixelRatio),Math.sqrt(2410000/(w*h)));
    const width=Math.round(density*w),height=Math.round(density*h);
    const key=[width,height,stage,...angle].join('/');
    if(key!==sceneKey) {
      sceneKey=key;
      screen.width=width;screen.height=height;
      let windowY;
      if(stage===1 && w<=650) {
        const rect=screen.getBoundingClientRect();
        const top=$('header').getBoundingClientRect().bottom;
        const bottom=Math.min($('.caption').getBoundingClientRect().top,sampleButton.getBoundingClientRect().top);
        windowY=[top+5,bottom-8].map(y=>(y-rect.top)*height/rect.height);
      }
      geometry=camera(width,height,stage,angle,windowY);
      exposureMap=stage===1 ? exposurePlate(geometry) : null;
      base=photograph(geometry,textures[negative?1:0],negative,exposureMap);
      if(exposureMap) {
        exposureMap.prepare(base);
        light=focused=null;
      }
      lightKey=focusKey=null;
    }
    if(stage===1)return;
    function illuminate(index) {
      const field=lightField(geometry,rays,negative,index);
      if(dragging) return field;
      const result=surface(width,height);
      result.globalCompositeOperation='lighter';
      scatter(result,field,1);
      return result.canvas;
    }
    if(lightKey!==point){
      rays=paths(model.samples[point],negative);
      light=illuminate(null);
      lightKey=point;focusKey=null;
    }
    if(k!==null && focusKey!==k) {
      focused=illuminate(k);
      focusKey=k;
    }
  }

  const paintButton=$('.paint');
  let paper, manual=false, pen=[.5,.5];

  function startPainting() {
    manual=true;
    pen=[.5,.5];
    time=cuts[3]+1.25;
    paper.clear();
    playback(false);
  }
  function mark(x,y) {
    const box=screen.getBoundingClientRect();
    pen=paper.point((x-box.left)*screen.width/box.width,(y-box.top)*screen.height/box.height);
    paper.dab(...pen);
    request();
  }

  function labels(k,u,sample) {
    const nm=model.wave[k];
    let heading='Full spectrum', note='380 – 780 nm';
    if(k!==null && stage!==2){
      const response=sample.contributions.map(row=>row[k]);
      const max=Math.max(...response);
      // Tiny fitted tails can swap order beyond the film's useful range.
      const threshold=.001*Math.max(...sample.contributions.flat());
      heading=max<threshold?'Minimal response':names[response.indexOf(max)]+'-sensitive layer';
      note=nm+' nm';
    }
    if(stage===1 && k===null)heading='Exposure';
    if(stage===2) {
      heading='Developed dyes';
      if(k!==null) {
        const absorb=sample.layers.map(row=>row[k]);
        heading=dyes[absorb.indexOf(Math.min(...absorb))]+' dye';
        note=nm+' nm · '+(100*sample.transmission[k]).toFixed(1)+'% through film';
      }
    }
    if(stage===3) {
      const developed=u>.12 || reduced.matches;
      heading=developed?'Color print':'Color negative';
      note=developed?'Paper · D50':'Film Computer 400';
    }
    const key=[stage,k,running,point,heading,manual,...angle].join('|');
    if(key===lastShot) return;
    lastShot=key;
    root.dataset.scene=stage;
    paintButton.hidden=stage!==3;
    $('.paint span').textContent=manual?'Clear':'Paint';
    paintButton.setAttribute('aria-label',manual?'Clear the print':'Paint the print by hand');
    $('.light').textContent=note;
    $('.title').textContent=heading;
    root.style.setProperty('--tone',k===null?'var(--accent)':hex(k));
    $('.place').textContent=sample.label;
    $('.thumb').style.setProperty('--x',100*sample.x+'%');
    $('.thumb').style.setProperty('--y',100*sample.y+'%');
    sampleButton.setAttribute('aria-label',sample.label+'. Sample '+model.samples[(point+1)%3].label);
    reset.hidden=stage===3 || (angle[0]===0 && angle[1]===0);
    all.setAttribute('aria-pressed',String(k===null));
    root.style.setProperty('--show-band',k===null?'0':'1');
    band.value=k===null?535:nm;
    band.setAttribute('aria-valuetext',k===null?'Full spectrum':nm+' nanometers');
    buttons.forEach((button,i)=>{
      if(i===stage) button.setAttribute('aria-current','step');
      else button.removeAttribute('aria-current');
    });
    play.setAttribute('aria-label',running?'Pause':'Play');
    const action=manual?'Paint with the arrow keys or drag':(running?'Pause':'Play')+' film';
    scene.setAttribute('aria-label',action+(stage===3 ? (manual?'':'. Drag to paint the print') : '. Drag or use the arrow keys to rotate'));
    if(!running) $('#fc-shot').textContent=heading+'. '+note+'.'+(stage===3?'':' '+sample.label+'.');
  }

  function draw() {
    if(!screen.clientWidth||!screen.clientHeight) return;
    const next=cuts.findIndex(n=>n>time)-1;
    if(running && stage===1 && next!==stage)bandIndex=null;
    stage=next;
    const u=(time-cuts[stage])/(cuts[stage+1]-cuts[stage]);
    const scan=stage===2, step=scan?Math.min(2,Math.floor(u*3)):0;
    const phase=scan?u*3-step:u;
    const k=bandIndex===null && scan && !full ? sampleBands[step] : bandIndex;
    labels(k,u,model.samples[point]);
    buttons.forEach((button,i)=>button.style.setProperty('--through',i<stage?1:i===stage?u:0));
    if(stage===3) {
      const d=Math.min(2,Math.sqrt(2410000/(screen.clientWidth*screen.clientHeight)));
      const w=Math.round(screen.clientWidth*d),h=Math.round(screen.clientHeight*d);
      if(screen.width!==w || screen.height!==h) {screen.width=w;screen.height=h;sceneKey=null;}
      if(!paper) {
        paper=paperPrint(imgs);
        sceneKey=base=light=focused=exposureMap=null;
      }
      // Keep the paper and its border between the logo and the controls,
      // including when the footer wraps to two lines.
      const rect=screen.getBoundingClientRect();
      const bottom=Math.min($('.caption').getBoundingClientRect().top,paintButton.getBoundingClientRect().top);
      const above=($('header').getBoundingClientRect().bottom-rect.top)*h/rect.height;
      const below=(bottom-rect.top)*h/rect.height;
      paper.draw(g,u,reduced.matches,manual,above,below);
      return;
    }
    paper=null;
    prepare(stage===2,k,gesture?.moved);
    if(stage===1) {
      exposureMap.draw(g,reduced.matches ? 1 : u,k,model.samples[point]);
      return;
    }
    const scanLight=k!==null;
    const hold=bandIndex!==null || reduced.matches || !running;
    const peak=hold?1:smooth(.05,.32,phase)*(1-smooth(.78,1,phase));
    const exposure=scanLight ? peak : 0;
    g.drawImage(base,0,0);
    g.save();
    g.globalCompositeOperation='lighter';
    g.globalAlpha=1-exposure*(bandIndex===null ? .89 : 1);
    g.drawImage(light,0,0);
    if(scanLight) {
      g.globalAlpha=exposure;
      g.drawImage(focused,0,0);
    }
    g.restore();
    if(!hold) {
      const travel=mix(-.46,.70,smooth(.04,.84,phase));
      passage(g,geometry,rays,k,travel,1.5);
      if(stage===0 && phase<.12 && time>0) {
        g.fillStyle='rgba(3,3,3,'+(.43*(1-smooth(0,.12,phase)))+')';
        g.fillRect(0,0,screen.width,screen.height);
      }
    }
  }
  function tick(now) {
    frame=0;
    if(running && last!==null && now-last<1000/32) return request();
    if(running && last!==null) time=(time+(now-last)/1000)%length;
    last=now;
    draw();
    if(running) request();
  }
  function request() {
    if(!frame && !document.hidden) frame=requestAnimationFrame(tick);
  }
  function playback(on) {
    running=on;
    last=null;
    if(on) {
      if(time<cuts[1] || time>=cuts[2])bandIndex=null;
      full=false;manual=false;
    }
    request();
  }
  function choose(i) {
    const index=(i+4)%4;
    manual=false;
    if(paper)paper.clear();
    time=cuts[index]+[.72,7.83,0,6.9][index];
    bandIndex=null;full=false;
    playback(false);
  }
  function rotate(x,y) {
    angle=[Math.min(.61,Math.max(-.61,x)),Math.min(.52,Math.max(-.042,y))];
    playback(false);
  }
  paintButton.onclick=()=>{
    startPainting();
    scene.focus({preventScroll:true});
  };
  play.onclick=()=>playback(!running);
  buttons.forEach((button,i)=>button.onclick=()=>{
    choose(i);
    if(!reduced.matches && (i===1 || i===3)) {
      time=cuts[i]+(i===1 ? .18 : 1.18);
      playback(true);
    }
  });
  sampleButton.onclick=()=>{
    point=(point+1)%model.samples.length;
    if(stage===3) time=0;
    playback(false);
  };
  all.onclick=()=>{
    if(stage===1) {bandIndex=null;request();}
    else {choose(stage===3?0:stage);full=true;}
  };
  function filterLight() {
    if(stage===3) time=cuts[2];
    if(stage===1 && time<cuts[1]+2)time=cuts[1]+8.2;
    full=false;
    bandIndex=(Number(band.value)-380)/5;
    playback(false);
  }
  band.oninput=filterLight;
  band.onclick=filterLight;
  reset.onclick=()=>rotate(0,0);
  scene.onpointerdown=e=>{
    if(!e.isPrimary || e.button!==0)return;
    gesture={x:e.clientX,y:e.clientY,angle,moved:false};
    if(stage===3 && manual)mark(e.clientX,e.clientY);
    scene.setPointerCapture(e.pointerId);
  };
  scene.onpointermove=e=>{
    if(!gesture || !scene.hasPointerCapture(e.pointerId))return;
    const dx=e.clientX-gesture.x,dy=e.clientY-gesture.y;
    if(!gesture.moved && Math.hypot(dx,dy)<4)return;
    gesture.moved=true;
    if(stage===3) {
      if(!manual) {
        startPainting();
        mark(gesture.x,gesture.y);
      }
      mark(e.clientX,e.clientY);
      return;
    }
    rotate(gesture.angle[0]+dx/screen.clientWidth*1.95,gesture.angle[1]-dy/screen.clientHeight*1.26);
  };
  scene.onpointerup=e=>{
    if(!gesture || !e.isPrimary) return;
    const tapped=!gesture.moved;
    gesture=null;
    if(manual) {paper.end();request();}
    else playback(tapped?!running:false);
  };
  scene.onlostpointercapture=()=>{if(manual)paper.end();gesture=null;request();};
  scene.onclick=e=>{
    if(e.detail!==0)return;
    if(manual) {paper.end();paper.dab(...pen);request();}
    else playback(!running);
  };
  scene.onkeydown=e=>{
    const dx=(e.key==='ArrowRight')-(e.key==='ArrowLeft'),dy=(e.key==='ArrowUp')-(e.key==='ArrowDown');
    if(!(dx||dy) || (stage===3 && !manual))return;
    e.preventDefault();e.stopPropagation();
    if(manual) {
      pen=[clamp(pen[0]+dx*.055),clamp(pen[1]-dy*.0825)];
      paper.dab(...pen);
      request();
    } else rotate(angle[0]+dx*.08,angle[1]+dy*.06);
  };
  document.addEventListener('keydown',e=>{
    if(e.ctrlKey||e.metaKey||e.altKey||e.target===band)return;
    if(e.key==='ArrowRight')choose(stage+1);
    else if(e.key==='ArrowLeft')choose(stage-1);
    else if(e.key==='Escape' && manual)choose(3);
    else if(e.key==='Escape')rotate(0,0);
    else if(e.code==='Space' && e.target===document.body)playback(!running);
    else return;
    e.preventDefault();
  });
  document.addEventListener('visibilitychange',()=>{last=null;request();});
  reduced.addEventListener('change',()=>{if(reduced.matches)playback(false);});
  new ResizeObserver(request).observe(root);
  request();
})().catch(error=>{
  const output=document.querySelector('#fc-emulsion output');
  output.hidden=false;output.textContent='Could not load the film.';
  console.error(error);
});
