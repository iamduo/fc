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
  const cuts=[0,5,15.5,26,32];
  const length=cuts[4];
  const sampleBands=[16,32,52];
  const names=['Red','Green','Blue'], dyes=['Yellow','Magenta','Cyan'];
  let time=.72, running=!reduced.matches, point=0, bandIndex=null, full=false, angle=[0,0];
  let stage=0, last=null, frame=0, gesture=null, lastShot='';
  let geometry, base, light, focused, rays, sceneKey, lightKey, focusKey;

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
      geometry=camera(width,height,stage,angle);
      base=photograph(geometry,textures[negative?1:0],negative);
      lightKey=focusKey=null;
    }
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

  function print(u) {
    const w=screen.width,h=screen.height;
    const t=reduced.matches?1:smooth(.015,.58,u);
    const fade=reduced.matches?0:smooth(.89,1,u);
    const margin=w<h ? .06 : .10;
    const width=Math.min(w*(1-margin*2),h*.83), height=width/1.5;
    const x=(w-width)/2,y=(h-height)*.5-h*.055;
    const mat=width*.018;
    g.fillStyle='#0a0908';g.fillRect(0,0,w,h);
    g.drawImage(imgs.negative0,x,y,width,height);
    g.globalAlpha=t;
    g.fillStyle='#f8f3e8';g.fillRect(x-mat,y-mat,width+2*mat,height+2*mat);
    g.drawImage(imgs.print0,x,y,width,height);
    g.globalAlpha=1;
    if(fade>0) {g.fillStyle='rgba(4,4,4,'+fade+')';g.fillRect(0,0,w,h);}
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
    if(stage===2) {
      heading='Developed dyes';
      if(k!==null) {
        const absorb=sample.layers.map(row=>row[k]);
        heading=dyes[absorb.indexOf(Math.min(...absorb))]+' dye';
        note=nm+' nm · '+(100*sample.transmission[k]).toFixed(1)+'% through film';
      }
    }
    if(stage===3) {
      const developed=u>.24 || reduced.matches;
      heading=developed?'Portra Endura':'Color negative';
      note=developed?'Print · D50':'Portra 400';
    }
    const key=[stage,k,running,point,heading,...angle].join('|');
    if(key===lastShot) return;
    lastShot=key;
    root.dataset.scene=stage;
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
    scene.setAttribute('aria-label',(running?'Pause':'Play')+' film'+(stage===3?'':'. Drag or use the arrow keys to rotate'));
    if(!running) $('#fc-shot').textContent=heading+'. '+note+'. '+sample.label+'.';
  }

  function draw() {
    if(!screen.clientWidth||!screen.clientHeight) return;
    stage=cuts.findIndex(n=>n>time)-1;
    const u=(time-cuts[stage])/(cuts[stage+1]-cuts[stage]);
    const scan=stage===1 || stage===2, step=scan?Math.min(2,Math.floor(u*3)):0;
    const phase=scan?u*3-step:u;
    const k=bandIndex===null && scan && !full ? sampleBands[step] : bandIndex;
    labels(k,u,model.samples[point]);
    buttons.forEach((button,i)=>button.style.setProperty('--through',i<stage?1:i===stage?u:0));
    if(stage===3) {
      const d=Math.min(2,Math.sqrt(2410000/(screen.clientWidth*screen.clientHeight)));
      const w=Math.round(screen.clientWidth*d),h=Math.round(screen.clientHeight*d);
      if(screen.width!==w || screen.height!==h) {screen.width=w;screen.height=h;sceneKey=null;}
      print(u);
      return;
    }
    prepare(stage===2,k,gesture?.moved);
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
    if(on) {bandIndex=null;full=false;}
    request();
  }
  function choose(i) {
    const index=(i+4)%4;
    time=cuts[index]+(index===3?4:index===0 ? .72 : 0);
    bandIndex=null;full=false;
    playback(false);
  }
  function rotate(x,y) {
    angle=[Math.min(.61,Math.max(-.61,x)),Math.min(.52,Math.max(-.042,y))];
    playback(false);
  }
  play.onclick=()=>playback(!running);
  buttons.forEach((button,i)=>button.onclick=()=>choose(i));
  sampleButton.onclick=()=>{
    point=(point+1)%model.samples.length;
    if(stage===3) time=0;
    playback(false);
  };
  all.onclick=()=>{choose(stage===3?0:stage);full=true;};
  function filterLight() {
    if(stage===3) time=cuts[2];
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
    scene.setPointerCapture(e.pointerId);
  };
  scene.onpointermove=e=>{
    if(!gesture || stage===3 || !scene.hasPointerCapture(e.pointerId))return;
    const dx=e.clientX-gesture.x,dy=e.clientY-gesture.y;
    if(!gesture.moved && Math.hypot(dx,dy)<4)return;
    gesture.moved=true;
    rotate(gesture.angle[0]+dx/screen.clientWidth*1.95,gesture.angle[1]-dy/screen.clientHeight*1.26);
  };
  scene.onpointerup=e=>{
    if(!gesture || !e.isPrimary) return;
    const tapped=!gesture.moved;
    gesture=null;
    playback(tapped?!running:false);
  };
  scene.onlostpointercapture=()=>{gesture=null;request();};
  scene.onclick=e=>{if(e.detail===0)playback(!running);};
  scene.onkeydown=e=>{
    const dx=(e.key==='ArrowRight')-(e.key==='ArrowLeft'),dy=(e.key==='ArrowUp')-(e.key==='ArrowDown');
    if(stage===3 || !(dx||dy)) return;
    e.preventDefault();e.stopPropagation();
    rotate(angle[0]+dx*.08,angle[1]+dy*.06);
  };
  document.addEventListener('keydown',e=>{
    if(e.ctrlKey||e.metaKey||e.altKey||e.target===band)return;
    if(e.key==='ArrowRight')choose(stage+1);
    else if(e.key==='ArrowLeft')choose(stage-1);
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
