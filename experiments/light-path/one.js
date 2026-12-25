// A single frame. All stages use the same gate and the renderer's 0 EV exposure.
(async () => {
  const root = document.getElementById('one-frame');
  const find = selector => root.querySelector(selector);
  const steps = [...root.querySelectorAll('nav button')];
  const surface = find('.surface');
  const play = find('.play');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)');
  const descriptions = [
    'Light from a coastal scene with a red car, before film exposure.',
    'Blue, green and red sensitive layers record the same light separately.',
    'The three records form yellow, magenta and cyan dyes, respectively.',
    'The combined dyes transmit a color negative through the orange film base.',
    'The negative is printed onto Endura paper.'
  ];
  const photos = {};
  await Promise.all(['coast','records','dyes','negative0','print0'].map(async name => {
    const image = new Image();
    image.src = name + '.webp';
    await image.decode();
    photos[name] = image;
  }));

  function canvas(parent, w, h) {
    const element = document.createElement('canvas');
    element.width = w;
    element.height = h;
    parent.append(element);
    return element.getContext('2d');
  }

  // A full 3:2 aperture inside eight perforations per edge. The transparent
  // holes let the actual layers behind the film show through.
  const W = 1680, H = 1538;
  const gate = [72,257,1536,1024];
  function film(parent, image, { ink, base, layer, dye = false }) {
    const small = layer !== undefined;
    const ctx = canvas(parent,small ? W/2 : W,small ? H/2 : H);
    if (small) ctx.scale(.5,.5);
    ctx.imageSmoothingQuality = 'high';
    const edge = ctx.createLinearGradient(0,0,W,H);
    edge.addColorStop(0,base);
    edge.addColorStop(.46,'#171511');
    edge.addColorStop(1,base);
    ctx.fillStyle = small || image === photos.negative0 ? base : edge;
    ctx.fillRect(0,0,W,H);
    ctx.save();
    ctx.beginPath();
    ctx.roundRect(...gate,9);
    ctx.clip();
    if (small) {
      const h = image.height/3;
      ctx.drawImage(image,0,layer*h,image.width,h,...gate);
      if (dye) {
        // Denser dye transmits less of the complementary channel.
        ctx.globalCompositeOperation = 'difference';
        ctx.fillStyle = 'white';
        ctx.fillRect(...gate);
      }
      ctx.globalCompositeOperation = dye ? 'screen' : 'multiply';
      ctx.fillStyle = ink;
      ctx.fillRect(...gate);
    } else {
      ctx.drawImage(image,...gate);
    }
    ctx.restore();

    const gleam = ctx.createLinearGradient(0,0,W*.91,H*.52);
    for (const [at,alpha] of [[0,.11],[.26,.01],[.42,.036],[.51,0],[.88,0],[1,.045]]) {
      gleam.addColorStop(at,'rgba(255,243,221,'+alpha+')');
    }
    ctx.fillStyle = gleam;
    ctx.fillRect(0,0,W,H);
    ctx.strokeStyle = '#ffffff40';
    ctx.lineWidth = 3;
    ctx.strokeRect(1,1,W-2,H-2);
    ctx.fillStyle = small || dye ? '#fffbef' : ink;
    ctx.font = 'bold 39px ui-monospace,Menlo,monospace';
    ctx.fillText('PORTRA 400',64,58);
    ctx.fillText('12',1486,58);
    ctx.fillText('12A',64,H-21);
    if (small) ctx.fillText(['B / Y','G / M','R / C'][layer],241,H-21);
    ctx.beginPath();
    ctx.moveTo(1566,28); ctx.lineTo(1595,43); ctx.lineTo(1566,57);
    ctx.fill();
    for (let i=0;i<41;i++) ctx.fillRect(W-595+i*13,H-47,[3,6,2,4,7][i%5],27);
    for (const y of [90,H-176]) {
      for (let i=0;i<8;i++) {
        ctx.beginPath();
        ctx.roundRect(46+210*i,y,118,86,16);
        ctx.globalCompositeOperation = 'destination-out';
        ctx.fill();
        ctx.globalCompositeOperation = 'source-over';
        ctx.strokeStyle = '#ffffff3a';
        ctx.stroke();
      }
    }
    return ctx.canvas;
  }

  const stack = find('.stack'), print = find('.print');
  const paper = canvas(print,W,1168);
  paper.fillStyle = '#fffdf7';
  paper.fillRect(0,0,W,1168);
  paper.drawImage(photos.print0,72,72,1536,1024);

  // Parallel plates share one perspective. The uppermost blue record forms
  // yellow dye, green forms magenta and red forms cyan.
  const plates = [
    ['#80afff','#192c44','#dfb500','#97720b'],
    ['#75d89c','#103729','#e32375','#902041'],
    ['#ff846b','#56231c','#03abcf','#145d71']
  ].map(([color,base,tint,stock],layer) => {
    const plane = document.createElement('div');
    plane.className = 'plate';
    stack.append(plane);
    const record = film(plane,photos.records,{ink:color,base,layer});
    const developed = film(plane,photos.dyes,{ink:tint,base:stock,layer,dye:true});
    return { plane, record, developed };
  });

  // The scene and negative occupy the front plate, so the image stays
  // registered with the film even when scrubbing halfway through a turn.
  const front = plates[0].plane;
  const scene = film(front,photos.coast,{base:'#35261f',ink:'#edaa61'});
  const negative = film(front,photos.negative0,{base:'#a55127',ink:'#ffe0a0'});
  const seconds = 5;
  const duration = steps.length*seconds;
  const clamp = v => Math.min(1,Math.max(0,v));
  const smooth = t => t*t*(3-2*t);
  let time = 0, current = -1, last = null, raf = 0, idle, gesture;
  let running = !reduced.matches;
  let previousView = '';
  function opacity(element, amount) {
    element.hidden = amount === 0;
    if (amount > 0) element.style.opacity = amount;
  }
  function draw() {
    const stage = Math.floor(time/seconds);
    const u = time/seconds-stage;
    if (stage !== current) {
      current = stage;
      steps.forEach((button,i) => {
        if (i===stage) button.setAttribute('aria-current','step');
        else button.removeAttribute('aria-current');
        button.style.setProperty('--amount',i<stage ? 1 : 0);
      });
      find('.caption').textContent = steps[stage].ariaLabel;
      find('.description').textContent = descriptions[stage];
    }
    steps[stage].style.setProperty('--amount',u);

    // Hold each shot. Only the last part of a step changes the image.
    const blend = reduced.matches ? 0 : smooth(clamp((u-.62)/.38));
    const key = stage+'-'+blend;
    if (key === previousView) return;
    previousView = key;
    const weight = i => i===stage ? 1-blend : i===(stage+1)%steps.length ? blend : 0;
    const opened = clamp(weight(1)+weight(2));
    const printed = weight(4);
    stack.hidden = printed===1;
    print.hidden = printed===0;
    // A single contact line reveals the print, then the original.
    if (printed>0 && printed<1) {
      const line = (stage===3 ? printed : 1-printed)*100;
      const left = 'inset(0 '+(100-line)+'% 0 0)';
      const right = 'inset(0 0 0 '+line+'%)';
      print.style.clipPath = stage===3 ? left : right;
      stack.style.clipPath = stage===3 ? right : left;
    } else {
      print.style.clipPath = stack.style.clipPath = 'none';
    }
    stack.style.setProperty('--zoom',1-.14*opened);
    stack.style.setProperty('--tilt',61*opened+'deg');
    stack.style.setProperty('--roll',-4*opened+'deg');
    plates.forEach(({plane,record,developed},i) => {
      plane.hidden = i!==0 && opened===0;
      plane.style.setProperty('--depth',(1-i)*28*opened+'cqw');
      const isDye = stage===2;
      opacity(record,opened && !isDye ? 1 : 0);
      opacity(developed,isDye ? 1 : stage===1 ? blend : 0);
    });
    opacity(scene,weight(0) ? 1-opened : 0);
    opacity(negative,weight(3) ? 1-opened : 0);
  }

  function tick(now) {
    raf = 0;
    if (!running || document.hidden) return;
    if (last!==null) time = (time+(now-last)/1000)%duration;
    last = now;
    draw();
    raf = requestAnimationFrame(tick);
  }
  function reveal() {
    clearTimeout(idle);
    root.removeAttribute('data-quiet');
    if (running) idle = setTimeout(()=>root.setAttribute('data-quiet',''),1800);
  }
  function playback(value) {
    running = value;
    last = null;
    play.ariaLabel = running ? 'Pause' : 'Play';
    surface.ariaLabel = play.ariaLabel + ' film. Drag horizontally to scrub.';
    cancelAnimationFrame(raf);
    draw();
    if (running && !document.hidden) raf = requestAnimationFrame(tick);
    reveal();
  }
  function choose(index) {
    time = ((index+steps.length)%steps.length)*seconds;
    playback(false);
  }
  steps.forEach((button,i) => button.onclick = () => choose(i));
  play.onclick = () => playback(!running);

  // A short tap toggles autoplay. Dragging anywhere on the photograph gives
  // fine, reversible control over the same timeline as the stage buttons.
  surface.onpointerdown = event => {
    if (event.button!==0 || gesture) return;
    surface.setPointerCapture(event.pointerId);
    gesture = { id:event.pointerId, x:event.clientX, time, running, moved:false };
    playback(false);
  };
  surface.onpointermove = event => {
    if (gesture?.id!==event.pointerId) return;
    const delta = event.clientX-gesture.x;
    if (!gesture.moved && Math.abs(delta)<5) return;
    gesture.moved = true;
    time = Math.min(duration-.01,Math.max(0,gesture.time+delta*duration/surface.clientWidth));
    draw();
  };
  surface.onpointerup = event => {
    if (gesture?.id!==event.pointerId) return;
    const tap = !gesture.moved;
    const resume = !gesture.running;
    gesture = null;
    if (tap) playback(resume);
  };
  surface.onlostpointercapture = event => {
    if (gesture?.id!==event.pointerId) return;
    const resume = gesture.running;
    gesture = null;
    playback(resume);
  };
  surface.onclick = event => {
    if (event.detail===0) playback(!running);
  };
  root.addEventListener('pointermove',reveal);
  document.addEventListener('keydown',event => {
    if (!root.contains(event.target) && event.target!==document.body) return;
    if (event.altKey || event.ctrlKey || event.metaKey) return;
    if (event.key==='ArrowLeft') choose(current-1);
    else if (event.key==='ArrowRight') choose(current+1);
    else if (event.key==='Home') choose(0);
    else if (event.key==='End') choose(steps.length-1);
    else if (event.code==='Space') playback(!running);
    else return;
    event.preventDefault();
  });
  reduced.addEventListener('change',() => {
    if (reduced.matches) playback(false);
  });
  document.addEventListener('visibilitychange',()=>playback(running));
  playback(running);
})().catch(error => {
  const output = document.querySelector('#one-frame output');
  output.textContent = 'Frame unavailable';
  output.hidden = false;
  console.error(error);
});
