(async () => {
  const root=document.getElementById('fc-halide');
  const $=selector=>root.querySelector(selector);
  const buttons=[...root.querySelectorAll('nav button')];
  const screen=$('.screen'), g=screen.getContext('2d',{alpha:false});
  const play=$('.play'), scene=$('.surface'), band=$('input');
  const auto=$('.filter button'), detail=$('.detail'), reset=$('.reset');
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const photo=new Image();
  photo.src=environment;
  await photo.decode();
  const length=36;
  let time=0, running=!reduced.matches, bandIndex=null, angle=[0,0];
  let frame=0,last=null,gesture=null,stage=0,close=false;
  let cam,plate,sceneKey,lastShot;

  function prepare() {
    const w=screen.clientWidth,h=screen.clientHeight;
    const quick=gesture?.moved;
    const density=quick ? Math.min(1,Math.sqrt(230000/(w*h))) :
      Math.min(2.35,Math.max(1.65,devicePixelRatio),Math.sqrt(2500000/(w*h)));
    const width=Math.round(w*density),height=Math.round(h*density);
    const key=[width,height,stage,close,...angle].join('/');
    if(sceneKey===key)return;
    sceneKey=key;
    screen.width=width;screen.height=height;
    cam=microscope(width,height,stage,angle,close);
    const field=backdrop(cam,photo,close);
    if(close)lattice(cam,field);
    else field.drawImage(tabular(cam,quick),0,0);
    if(plate)plate.width=1;
    plate=field.canvas;
  }

  function labels(t,k,response) {
    const nm=380+5*k;
    const ratio=response<.01?'<1':Math.round(100*response);
    const name=['Blue','Green','Red'][stage]+' layer';
    const note=name+' · '+nm+' nm'+(bandIndex===null?'':' · '+ratio+'% of peak');
    let heading;
    if(response<.01) heading=close?'No cluster shown':'Weak response';
    else if(t<1.45) heading=stage===0?'Silver bromide':'Sensitizing dye';
    else if(t<2.25) heading=stage===0?'Photon absorbed':'Dye absorbs light';
    else if(t<4.22) heading=stage===0?'Electron released':'Electron transfer';
    else if(t<5.65) heading='Electron trapped';
    else if(t<6.5) heading='Silver ion approaches';
    else if(t<7.45) heading='Ag⁺ + e⁻ → Ag';
    else if(t<10.32) heading='Further exposures';
    else heading='Latent image';
    const key=[stage,k,note,heading,close,running,...angle].join('/');
    if(lastShot===key)return;
    lastShot=key;
    root.dataset.scene=stage;
    root.dataset.close=close;
    root.style.setProperty('--tone',hex(k));
    $('.light').textContent=note;
    $('.title').textContent=heading;
    $('.detail span').textContent=close?'Grain':'Lattice';
    detail.setAttribute('aria-label',close?'Return to crystal':'See the lattice');
    reset.hidden=angle[0]===0 && angle[1]===0;
    auto.setAttribute('aria-pressed',String(bandIndex===null));
    band.value=nm;
    band.setAttribute('aria-valuetext',nm+' nanometers');
    buttons.forEach((button,i)=>{
      if(i===stage)button.setAttribute('aria-current','step');
      else button.removeAttribute('aria-current');
    });
    play.setAttribute('aria-label',running?'Pause':'Play');
    scene.setAttribute('aria-label',(running?'Pause':'Play')+' film. Drag or use arrows to turn the crystal');
    if(!running) $('#halide-shot').textContent=heading+'. '+note+'.';
  }
  function draw() {
    if(!screen.clientWidth || !screen.clientHeight)return;
    stage=Math.floor(time/12);
    const t=time-stage*12;
    const k=bandIndex??samples[stage];
    const response=model.response[stage][k];
    close=t>=5;
    prepare();
    labels(t,k,response);
    buttons.forEach((button,i)=>button.style.setProperty('--through',i<stage?1:i===stage?t/12:0));
    g.drawImage(plate,0,0);
    if(close) {
      if(response>=.01)silver(g,cam,t,k);
    } else {
      illuminate(g,cam,t,k,response,bandIndex!==null);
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
    request();
  }
  function choose(i) {
    time=12*((i+3)%3)+.45;
    playback(false);
  }
  function rotate(x,y) {
    angle=[Math.min(1.32,Math.max(-1.32,x)),Math.min(.53,Math.max(-.25,y))];
    playback(false);
  }
  play.onclick=()=>playback(!running);
  buttons.forEach((button,i)=>button.onclick=()=>choose(i));
  detail.onclick=()=>{
    time=stage*12+(close ? 1.45 : running ? 5.1 : 10.85);
    playback(running);
  };
  auto.onclick=()=>{bandIndex=null;choose(stage);};
  function filterLight() {
    bandIndex=(Number(band.value)-380)/5;
    time=stage*12+1.58;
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
    if(!gesture || !scene.hasPointerCapture(e.pointerId))return;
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
    if(!(dx||dy)) return;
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
  const output=document.querySelector('#fc-halide output');
  output.hidden=false;output.textContent='Could not load the film.';
  console.error(error);
});
