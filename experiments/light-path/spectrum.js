(async function spectralTour() {
  const root = document.getElementById('fc-spectrum');
  const $ = s => root.querySelector(s);
  const buttons = [...root.querySelectorAll('nav button')];
  const variants = [...root.querySelectorAll('.variants button')];
  const play = $('.play'), band = $('.band'), probe = $('.photo');
  const photo = $('.picture'), screen = photo.getContext('2d');
  const beam = makeBeam($('.rays'),photo);
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const model = createOptics(parameters);
  const image = new Image();
  image.src = picture;
  await image.decode();
  const width = photo.width = image.naturalWidth;
  const height = photo.height = image.naturalHeight;
  screen.drawImage(image,0,0);
  const pixels = screen.getImageData(0,0,width,height);
  const frames = [];
  function renderPrint(variant) {
    if (frames[variant]) return frames[variant];
    const {negative,print} = model.render(pixels.data,variant);
    frames[variant] = {
      negative:new ImageData(negative,width,height),
      print:new ImageData(print,width,height)
    };
    return frames[variant];
  }

  // Restrict the raster cost of a monochromatic preview. The selected pixel
  // and its spectrum are always calculated from the full decoded source.
  const slice = document.createElement('canvas');
  slice.width = 384; slice.height = 256;
  const sliceContext = slice.getContext('2d');
  sliceContext.drawImage(image,0,0,slice.width,slice.height);
  const raster = sliceContext.getImageData(0,0,slice.width,slice.height);
  const mono = sliceContext.createImageData(slice.width,slice.height);
  const sample = [0,0,0];
  function isolate(variant,k) {
    const tint = [1,3,5].map(i=>parseInt(beam.color[k].slice(i,i+2),16));
    for (let i=0;i<raster.data.length;i+=4) {
      for (let c=0;c<3;c++) sample[c] = raster.data[i+c];
      const v = model.band(sample,variant,k);
      const t = Math.sqrt(v/(v+model.d55[k]*.25));
      for (let c=0;c<3;c++) mono.data[i+c] = (.22*255+.78*tint[c])*t;
      mono.data[i+3] = 255;
    }
    sliceContext.putImageData(mono,0,0);
    screen.drawImage(slice,0,0,width,height);
  }

  const duration = 8, total = buttons.length*duration;
  const clamp = t => Math.max(0,Math.min(1,t));
  const wavelength = k => 380+5*k;
  const fmt = rgb => rgb.join(' ');
  let point = [.14,.54], variant = 0, stage = -1, selected = null;
  let time = 0, running = !reduced.matches, last = null, raf = 0, needsDraw = true;
  let traces, rect, pictureKey, previousKey;
  function measure() {
    const [x,y] = point;
    const i = 4*(Math.round(y*(height-1))*width+Math.round(x*(width-1)));
    const rgb = Array.from(pixels.data.subarray(i,i+3));
    traces = [model.trace(rgb,0),model.trace(rgb,1)];
    variants.forEach((el,j)=>{
      const chip=traces[j].print;
      el.style.setProperty('--swatch','rgb('+fmt(chip)+')');
      el.setAttribute('aria-description','Print RGB '+chip.join(', '));
    });
    needsDraw = true;
  }
  function locate(event) {
    const box=probe.getBoundingClientRect();
    point=[clamp((event.clientX-box.left)/box.width),clamp((event.clientY-box.top)/box.height)];
    selected=null;
    measure();
    playback(false);
  }
  function describe(heading,value,unit,detail) {
    $('.quantity').textContent=heading;
    const small=document.createElement('small');
    small.textContent=unit;
    $('.number').replaceChildren(String(value),small);
    $('.detail').textContent=detail;
  }
  function readout(a,k,bandMode) {
    const rgb=fmt(a.input);
    $('.source-tag').textContent='RGB '+rgb;
    const nm=wavelength(k);
    if (stage===0) {
      if (bandMode) {
        const power=a.power[k]/Math.max(1e-18,...a.power);
        describe('Isolated band',nm,'nm',Math.round(power*100)+'% of peak power');
      } else if (Math.max(...a.power)>0) {
        describe('Estimated light',nm,'nm','Peak · 81 bands · D55');
      } else describe('Estimated light','0','','No incident light');
    }
    if (stage===1) {
      const rows=a.contributions.map(row=>row[k]);
      const sum=rows.reduce((a,b)=>a+b);
      const max=Math.max(...rows);
      if (sum>1e-14) {
        const layer=['Red','Green','Blue'][rows.indexOf(max)];
        describe(layer+' layer at '+nm+' nm',Math.round(100*max/sum),'%','of this band’s response');
      } else describe('Film sensitivity','0','','No response at '+nm+' nm');
    }
    if (stage===2) {
      describe('Negative transmission',(100*a.transmission[k]).toFixed(1),'%','of light at '+nm+' nm');
    }
    if (stage===3) {
      describe('Endura print',nm,'nm','Peak reflected light · D50');
      if (selected!==null) describe('Endura print',nm,'nm',
        Math.round(100*a.reflected[k]/Math.max(...a.reflected))+'% of peak reflected light');
    }
    if (stage===4) {
      describe('Same RGB, two spectra','Print '+(variant?'B':'A'),'','RGB '+fmt(a.print));
    }
    if (stage===1) $('.source-tag').textContent='Sensitivity ┄  Exposure ━';
    if (stage===2) $('.source-tag').textContent='CMY '+a.dyes.map(v=>v.toFixed(2)).join(' ');
    if (stage===3) {
      $('.source-tag').textContent='Print RGB '+fmt(a.print);
      $('.source-tag').style.setProperty('--sample','rgb('+fmt(a.print)+')');
    } else $('.source-tag').style.setProperty('--sample','rgb('+rgb+')');
    if (stage===4) $('.source-tag').textContent='Input RGB '+rgb;
    if (!running) $('.sr').textContent=buttons[stage].textContent+'. '+$('.source-tag').textContent+'. '+$('.readout').innerText;
  }

  function draw() {
    const index=Math.floor(time/duration);
    const u=time/duration-index;
    const stepChanged=stage!==index;
    if (stepChanged) {
      if (stage===4 && index===0 && running) variant=0;
      stage=index;
      root.dataset.step=stage;
      buttons.forEach((button,i)=>{
        if (i===stage) button.setAttribute('aria-current','step');
        else button.removeAttribute('aria-current');
        button.style.setProperty('--elapsed',i<stage?1:0);
      });
    }
    buttons[stage].style.setProperty('--elapsed',u);
    // In the final comparison the input stays fixed while the prior changes.
    if (running && stage===4) variant=u<.5?0:1;
    const current=traces[variant], other=traces[1-variant];
    const power=stage===3?current.reflected:current.power;
    let k=power.indexOf(Math.max(...power));
    if (stage===1||stage===2) {
      k=stage===1 ? 30 : 34;
      if (running && !reduced.matches) k=12+Math.round(44*clamp((u-.08)/.82));
    }
    // Show three slices of one fixed sample, then restore the full spectrum.
    const sliceIndex=Math.floor((u*duration-2)/1.5);
    const demo=stage===0 && running && !reduced.matches && sliceIndex>=0 && sliceIndex<3;
    if (demo) k=[16,32,52][sliceIndex];
    if (selected!==null) k=selected;
    const bandMode=stage===0 && (selected!==null || demo);
    const key=[stage,variant,k,bandMode].join('/');
    if (!needsDraw && key===previousKey) return;
    needsDraw=false;
    previousKey=key;
    variants.forEach((button,i)=>button.setAttribute('aria-pressed',i===variant));
    band.value=wavelength(k);
    band.setAttribute('aria-valuetext',wavelength(k)+' nanometers');
    const view=bandMode?'band'+variant+'-'+k:stage<2?'input':(stage===2?'negative':'print')+variant;
    if (pictureKey!==view) {
      if (bandMode) isolate(variant,k);
      else if (stage<2) screen.putImageData(pixels,0,0);
      else screen.putImageData(renderPrint(variant)[stage===2?'negative':'print'],0,0);
      pictureKey=view;
    }
    readout(current,k,bandMode);
    const source=[rect.x+point[0]*rect.w,rect.y+point[1]*rect.h];
    beam.draw({stage,current,other,source,band:k,sensitivity:model.sensitivity,bandMode});
  }

  function tick(now) {
    raf=0;
    if (running && last!==null) time=(time+(now-last)/1000)%total;
    last=now;
    draw();
    if (running) raf=requestAnimationFrame(tick);
  }
  function playback(on) {
    running=on;
    last=null;
    if (on) selected=null;
    play.setAttribute('aria-label',on?'Pause':'Play');
    needsDraw=true;
    cancelAnimationFrame(raf);
    if (rect && !document.hidden) raf=requestAnimationFrame(tick);
  }
  function choose(i) {
    time=((i+buttons.length)%buttons.length)*duration;
    selected=null;
    playback(false);
  }
  function resize() {
    if (!$('.rays').clientWidth || !$('.rays').clientHeight) return;
    rect=beam.layout();
    playback(running);
  }
  buttons.forEach((button,i)=>button.onclick=()=>choose(i));
  variants.forEach((button,i)=>button.onclick=()=>{
    variant=i;
    // Keep an inspected wavelength fixed when comparing spectra.
    playback(false);
  });
  function toggle() {
    // Hold the displayed wavelength when pausing a scan.
    if (running && (stage===1 || stage===2 || pictureKey?.startsWith('band')))
      selected=(Number(band.value)-380)/5;
    playback(!running);
  }
  play.onclick=toggle;
  probe.onpointerdown=e=>{
    if (!e.isPrimary || e.button!==0) return;
    probe.setPointerCapture(e.pointerId);
    locate(e);
  };
  probe.onpointermove=e=>{if(probe.hasPointerCapture(e.pointerId)) locate(e);};
  probe.onkeydown=e=>{
    if (e.altKey||e.ctrlKey||e.metaKey) return;
    const dir={ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}[e.key];
    if (!dir) return;
    e.preventDefault();e.stopPropagation();
    point=point.map((x,i)=>clamp(x+dir[i]*(e.shiftKey ? .05 : .005)));
    selected=null;measure();playback(false);
  };
  probe.onclick=e=>{
    if (e.detail!==0) return;
    const samples=[[.14,.54],[.562,.69],[.79,.09]];
    const i=samples.findIndex(([x,y])=>point[0]===x&&point[1]===y);
    point=samples[(i+1)%samples.length];
    selected=null;measure();playback(false);
  };
  band.oninput=()=>{selected=(Number(band.value)-380)/5;playback(false);};
  document.addEventListener('keydown',e=>{
    if (e.altKey||e.ctrlKey||e.metaKey||e.target===band) return;
    if (e.key==='ArrowLeft') choose(stage-1);
    else if (e.key==='ArrowRight') choose(stage+1);
    else if (e.code==='Space' && e.target===document.body) toggle();
    else return;
    e.preventDefault();
  });
  reduced.addEventListener('change',()=>{if(reduced.matches)playback(false);});
  document.addEventListener('visibilitychange',()=>playback(running));
  measure();
  resize();
  new ResizeObserver(resize).observe($('.optical'));
})().catch(error=>{
  const message=document.querySelector('#fc-spectrum output');
  message.hidden=false;
  message.textContent='Could not load the spectral model.';
  console.error(error);
});
