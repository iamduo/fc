// Coordinates are measured in film widths. The CSS planes and the projected
// light share one camera, including when the viewer turns the assembly.
const scene = (() => {
  const assembly = document.querySelector('#assembly');
  const air = document.querySelector('#air');
  const light = document.querySelector('#light');
  const W = 1600, H = 1320, frame = [56, 164, 1488, 992];
  const inks = ['#74afff','#5ae6a1','#ff6251','#ffe544','#ff5fba','#48dfee'];
  const names = ['BLUE', 'GREEN', 'RED', 'YELLOW', 'MAGENTA', 'CYAN'];
  const clamp = x => Math.max(0, Math.min(1, x));
  const lerp = (a,b,t) => a + (b-a)*t;
  function smooth(t) { t = clamp(t); return t*t*(3-2*t); }
  function canvas(w,h) {
    const node = document.createElement('canvas');
    node.width = w;
    node.height = h;
    return node.getContext('2d');
  }

  // Use the same fine grain on all the film edges, with a fixed random seed.
  let seed = 7127;
  function random() {
    seed = (Math.imul(1664525,seed)+1013904223) >>> 0;
    return seed / 4294967296;
  }
  const grain = canvas(200,200);
  const pixels = grain.createImageData(200,200);
  for (let i=0; i<pixels.data.length; i+=4) {
    pixels.data.fill(random()*255,i,i+3);
    pixels.data[i+3] = 255;
  }
  grain.putImageData(pixels,0,0);
  document.documentElement.style.setProperty('--grain','url('+grain.canvas.toDataURL()+')');

  function gradient(ctx,x,y,x2,y2,...stops) {
    const paint = ctx.createLinearGradient(x,y,x2,y2);
    for (const [offset,color] of stops) paint.addColorStop(offset,color);
    return paint;
  }

  function edge(ctx, color, inset, thickness) {
    ctx.strokeStyle = color;
    ctx.lineWidth = thickness;
    ctx.beginPath();
    ctx.roundRect(inset,inset,W-2*inset,H-2*inset,16);
    ctx.stroke();
  }

  function letters(ctx, text, x, y, size=30) {
    ctx.font = '600 '+size+'px Menlo,monospace';
    ctx.fillText(text,x,y);
  }

  function markFilm(ctx, negative) {
    ctx.fillStyle = negative ? '#ffe19b' : '#ffb657';
    const code = negative ? 'KODAK   PORTRA   400' : 'FILM   COMPUTER';
    for (const row of [0,1]) {
      const y = row ? H-124 : 139;
      letters(ctx, row ? '400   –   1' : '▶  01', 55, y);
      letters(ctx, code, 440, y);
      letters(ctx, row ? '1A  ▸' : '01  ▹', 1390, y);
      for (let i=0;i<30;i++) {
        ctx.fillRect(1010+i*9,y-24,2+(i*13%5),26);
      }
    }
    // Punch through the entire sheet, including its coating.
    for (let y of [26,H-88]) for (let i=0;i<10;i++) {
      ctx.beginPath();
      ctx.roundRect(48+158*i,y,82,62,11);
      ctx.globalCompositeOperation = 'destination-out';
      ctx.fill();
      ctx.globalCompositeOperation = 'source-over';
      ctx.strokeStyle = '#ffdea488';
      ctx.lineWidth = 2.5;
      ctx.stroke();
    }
  }

  function spectrumColor(f) {
    const stops = [[85,40,255],[66,112,255],[37,209,255],[79,255,123],
      [251,240,65],[255,147,40],[255,69,35],[219,42,31],[145,19,22]];
    const i = Math.min(7,Math.floor(f*8));
    return '#'+stops[i].map((v,k)=>
      Math.round(lerp(v,stops[i+1][k],f*8-i)).toString(16).padStart(2,'0')).join('');
  }

  // The textures come from Film Computer's exposure, dye and print stages.
  // Keep backing stores close to screen resolution for smooth minification.
  function texture(type, photo, index=0, target) {
    const resolution = Math.min(1,Math.max(.4,light.clientWidth*devicePixelRatio/W));
    const c = target ? target.getContext('2d') : canvas(W*resolution,H*resolution);
    c.setTransform(c.canvas.width/W,0,0,c.canvas.height/H,0,0);
    c.imageSmoothingQuality = 'high';
    c.clearRect(0,0,W,H);
    c.save();
    const paper = type === 'print';
    const film = type === 'source' || type === 'negative';
    const color = inks[index];
    c.beginPath();
    c.roundRect(0,0,W,H,paper ? 4 : 18);
    c.clip();
    if (paper) {
      c.fillStyle = gradient(c,0,0,W,H,[0,'#fffef7'],[.47,'#f3f0e7'],[1,'#d8cebb']);
      c.fillRect(0,0,W,H);
      c.drawImage(photo,...frame);
      c.restore();
      return c.canvas;
    }
    if (film) {
      const negative = type === 'negative';
      c.fillStyle = negative
        ? gradient(c,0,0,W,H,[0,'#7c331d'],[.4,'#e98846'],[1,'#99340c'])
        : gradient(c,0,0,W,H,[0,'#423a32'],[.5,'#1d1816'],[.78,'#100f0e'],[1,'#27211b']);
      c.fillRect(0,0,W,H);
      c.drawImage(photo,...frame);
      c.strokeStyle = '#090502';
      c.lineWidth = 6;
      c.strokeRect(...frame);
    } else if (type === 'spectrum') {
      c.fillStyle = '#17171ded';
      c.fillRect(0,0,W,H);
      for (let i=0;i<=80;i++) {
        const x = 80+18*i;
        c.fillStyle = spectrumColor(i/80);
        c.fillRect(x-6,80,12,H-240);
        c.fillStyle = '#fff';
        c.fillRect(x-1,H-140,2,i%10===0 ? 42 : 18);
        if (i%10===0) letters(c,String(380+i*5),x-28,H-50);
      }
    } else {
      c.fillStyle = color+'ca';
      c.fillRect(0,0,W,H);
      // One grayscale plane per record. The maps run from top to bottom
      // in emulsion order (B/G/R and Y/M/C). Dye darkens with concentration.
      const band = photo.height/3;
      c.drawImage(photo,0,index%3*band,photo.width,band,...frame);
      if (index>=3) {
        c.globalCompositeOperation = 'difference';
        c.fillStyle = 'white';
        c.fillRect(...frame);
      }
      c.globalCompositeOperation = 'multiply';
      c.fillStyle = color;
      c.fillRect(...frame);
      c.globalCompositeOperation = 'screen';
      c.fillStyle = color+'3d';
      c.fillRect(...frame);
      c.globalCompositeOperation = 'source-over';
      c.fillStyle = '#0a1028a8';
      c.fillRect(0,H-163,W,163);
      c.fillRect(0,0,W,163);
      c.fillStyle='#fff';
      const text = '0'+(index%3+1)+'   /   '+names[index]+(index<3 ? '   RECORD' : '   DYE');
      letters(c,text,64,H-63,43);
      for (let i=0;i<=50;i++) {
        const length = i%10===0 ? 50 : 24;
        c.fillRect(790+i*15,H-80-length/2,3,length);
      }
      edge(c,'#fff8',24,2);
    }
    c.globalCompositeOperation = 'source-atop';
    c.fillStyle = gradient(c,0,H,W,0,[0,'#f8ae5622'],[.37,'#ffeac500'],[.79,'#ffe1ae04'],[.94,'#fff8ea55'],[1,'#ffffff14']);
    c.fillRect(0,0,W,H);
    c.fillStyle = c.createPattern(grain.canvas,'repeat');
    c.globalAlpha = film ? .025 : .065;
    c.fillRect(0,0,W,H);
    c.globalAlpha = 1;
    edge(c,film ? '#c79f79' : color,4,8);
    edge(c,'#ffffffb0',2,2);
    if (film) markFilm(c,type==='negative');
    c.restore();
    return c.canvas;
  }

  function plate(kind, photo, index) {
    const el = document.createElement('div');
    el.hidden = true;
    el.className = 'plane';
    el.style.width = W+'px';
    el.style.height = H+'px';
    el.append(texture(kind,photo,index));
    assembly.append(el);
    return el;
  }

  let source, spectrum, records, negative, paper, wipe, split;
  let prints, negatives, lastEV = 0, width, height;
  async function init() {
    async function load(name) {
      const image = new Image();
      image.src = name+'.webp';
      await image.decode();
      return image;
    }
    const [original,exposure,dyes] = await Promise.all(['coast','records','dyes'].map(load));
    [prints,negatives] = await Promise.all(['print','negative'].map(kind=>
      Promise.all([-1,0,1].map(ev=>load(kind+ev)))));
    paper = plate('print',prints[1]);
    wipe = texture('print',original);
    split = document.createElement('div');
    split.className = 'wipe';
    paper.append(wipe,split);
    spectrum = plate('spectrum');
    negative = plate('negative',negatives[1]);
    records = [2,1,0].map(i=>{
      const sheet = plate('record',exposure,i);
      sheet.append(texture('record',dyes,i+3));
      return sheet;
    }).reverse();
    source = plate('source',original);
    resize();
  }

  function resize() {
    for (const el of [air,light]) {
      const dpr = el===air ? 1 : Math.min(devicePixelRatio,2);
      el.width = el.clientWidth*dpr;
      el.height = el.clientHeight*dpr;
      el.getContext('2d').setTransform(dpr,0,0,dpr,0,0);
    }
    width = light.clientWidth;
    height = light.clientHeight;
  }

  // Project the corners of each sheet with the same camera as the light paths.
  function camera(pitch,turn,zoom,bounds) {
    const a = pitch*Math.PI/180, b = turn*Math.PI/180;
    const ca = Math.cos(a), sa = Math.sin(a), cb = Math.cos(b), sb = Math.sin(b);
    // Pull back just enough to keep the closest corner inside the stage.
    const d = 3.5;
    let limit = Infinity;
    for (const [z,alpha,size,aspect=H/W] of bounds) {
      if (alpha<=0) continue;
      const pullback = 1 + .5*(1-smooth(alpha*2));
      for (const x of [-size/2,size/2]) for (const y of [-size*aspect/2,size*aspect/2]) {
        const u = cb*x-sb*y, v = sb*x+cb*y;
        const w = 1-(v*sa+z*ca)/d;
        limit = Math.min(limit,pullback*width*.484*w/Math.abs(u),pullback*height*.48*w/Math.abs(v*ca-z*sa));
      }
    }
    const scale = Math.min(zoom*Math.min(width/1.5,height/1.30),limit);
    const ox = width*.5, oy = height*.5;
    function vector(x,y,z) {
      const u = cb*x-sb*y, v = sb*x+cb*y;
      const w = 1-(v*sa+z*ca)/d;
      return [scale*u+ox*w,scale*(v*ca-z*sa)+oy*w,w];
    }
    function project(x,y,z) {
      const [u,v,w] = vector(x,y,z);
      return [u/w,v/w];
    }
    function place(el,z,alpha,size=1,aspect=H/W) {
      el.hidden = alpha<.002;
      if (el.hidden) return;
      const p = vector(-size/2,-size*aspect/2,z);
      const x = vector(size/2,-size*aspect/2,z);
      const y = vector(-size/2,size*aspect/2,z);
      const column = (q,l) => [(q[0]-p[0])/l,(q[1]-p[1])/l,0,(q[2]-p[2])/l];
      el.style.transform = 'matrix3d('+[...column(x,W),...column(y,H),0,0,1,0,p[0],p[1],0,p[2]].join(',')+')';
      el.style.opacity = alpha;
    }
    return {scale,place,project};
  }

  const motes = Array.from({length:280},()=>[random(),random(),random(),random()]);
  const rays = motes.slice(0,72);
  function bloom(ctx,x,y,radius,alpha,color='#ffb560') {
    if (alpha<=.001) return;
    ctx.save();
    const glow = ctx.createRadialGradient(x,y,0,x,y,radius);
    glow.addColorStop(0,color);
    glow.addColorStop(.18,color+'77');
    glow.addColorStop(1,color+'00');
    ctx.fillStyle = glow;
    ctx.globalAlpha = clamp(alpha);
    ctx.fillRect(x-radius,y-radius,radius*2,radius*2);
    ctx.restore();
  }

  function beam(c,points,paint,alpha) {
    c.globalAlpha = clamp(alpha);
    c.beginPath();
    for (const [x,y] of points) c.lineTo(x,y);
    c.closePath();
    c.fillStyle = paint;
    c.fill();
  }

  function line(c,from,to,color,opacity,weight=1) {
    c.globalAlpha = clamp(opacity);
    c.strokeStyle = color;
    c.lineWidth = weight;
    c.beginPath();
    c.moveTo(...from);
    c.lineTo(...to);
    c.stroke();
  }

  function atmosphere(time, power) {
    const c = air.getContext('2d'), w = air.width, h = air.height;
    const mobile = h>=w;
    const x = w*(mobile ? .76 : .81);
    const limit = h*(mobile ? .51 : .91);
    c.clearRect(0,0,w,h);
    c.globalCompositeOperation = 'lighter';
    bloom(c,x,0,limit*.85,power*.14);
    const paint = gradient(c,0,0,0,limit,[0,'#ffda9e'],[.65,'#ffac60a8'],[1,'#ffbb8800']);
    for (const [u,v,k] of rays) {
      const start = x+(u-.5)*limit*.33;
      const end = start + (u*.6-.68)*limit+limit*.04*Math.sin(time*Math.PI/10);
      const span = limit*(.04+v*.25);
      beam(c,[[start,0],[start+span*.5,0],[end+span,limit],[end,limit]],paint,.003*power*(1+k));
    }
    for (const [u,v,k,f] of motes) {
      const px = u*w+14*Math.sin(2*Math.PI*(time/60+f));
      const py = v*h + 25*Math.cos(2*Math.PI*(time/60+u));
      const falloff = clamp(1-Math.abs(px-x+py*.31)/(.56*w))*clamp(1-py/limit);
      c.globalAlpha = clamp((.06+falloff*.92*power)*(.68+.32*Math.cos(f*54+time*Math.PI/10)));
      c.fillStyle = '#ffe1a2';
      c.beginPath();
      c.arc(px,py,.3+k*k*1.15,0,2*Math.PI);
      c.fill();
    }
    c.globalAlpha=1;
  }

  // Warm studio light skims the exposed edges. Narrow rays and a very soft
  // falloff let the viewer see the emulsion through the light.
  function edgeLight(c,cam,z,size,aspect,color,power,time,side=true) {
    if (power<=.001) return;
    const y = size*aspect/2, x = size/2;
    const a = cam.project(-x,y,z), b = cam.project(x,y,z), d = cam.project(x,-y,z);
    for (const [u,v] of side ? [[a,b],[b,d]] : [[a,b]]) {
      line(c,u,v,color,.06*power,11);
      line(c,u,v,color,.24*power,3);
      line(c,u,v,'#fff1de',.54*power,.9);
    }
    const p = cam.project(x*(.42+.48*Math.sin(time*Math.PI/15)),y,z);
    bloom(c,...p,cam.scale*.17,power*.27,color);
    bloom(c,...b,cam.scale*.10,power*.27,color);
  }

  function projection(c,cam,top,bottom,size,power,time) {
    if (power<=.001) return;
    const {project,scale} = cam;
    const middle = project(.08,.03,top);
    const point = project(0,.35,bottom);
    const tint = gradient(c,...middle,...point,[0,'#ffe1af48'],[.55,'#ffba6d'],[1,'#ffd48a83']);
    const quad = (x,y) => [project(size*x,.29*size,top),project(size*y,.29*size,top),
      project(y,.33,bottom),project(x,.33,bottom)];
    beam(c,quad(-.455,.455),tint,.17*power);
    for (const [u,v,k] of rays) {
      const x = (u-.5)*.87;
      beam(c,quad(x,x+.035*v),tint,power*(.012+.065*k)*(.9+.38*Math.sin(2*Math.PI*(time/3+u))));
    }
    for (const x of [-.455,.455]) {
      const [p,,,q] = quad(x,x);
      line(c,p,q,'#ffd68c',power*.8);
    }
    bloom(c,...middle,scale*.55,power*.39);
    bloom(c,...project(.16,.29*size,top),scale*.13,power*(.65+.07*Math.sin(time*3)),'#ffeac6');
  }

  function rainbow(c,cam,nm,power) {
    if (power<=.001) return;
    const {project,scale} = cam;
    const active = (nm-380)/5;
    const points = (n,top) => {
      const t = n/80-.5;
      return top ? project(t*.18,.25,.37) : project(t*.9,.25,-.30);
    };
    for (let i=0;i<81;i++) {
      const low = points(i,false), high = points(i,true);
      const color = spectrumColor(i/80);
      const p = gradient(c,...high,...low,[0,'#fff9dc'],[.33,color],[1,color+'9b']);
      beam(c,[points(i-.52,true),points(i+.52,true),points(i+.52,false),points(i-.52,false)],p,power*.37);
      line(c,high,low,color,power*.62,1);
    }
    const tip = points(active,false);
    line(c,points(active,true),tip,'white',power,2.5);
    line(c,tip,project((active/80-.5)*.9,.412,-.30),'white',power,2.5);
    bloom(c,...tip,.18*scale,power,spectrumColor(active/80));
    bloom(c,...points(40,true),.12*scale,power,'#fff4de');
  }

  // Each chapter has a camera and the positions of the physical supports.
  // [height, opacity, width] for source, negative and print; [height, opacity,
  // spacing] for the records. The last part of each shot moves into the next.
  const shots = [
    {view:[54,-23,1], input:[.31,1,1], layers:[.02,1,.106], neg:[-.19,1,1], print:[-.31,1,1]},
    {view:[60,-18,1.04], input:[.37,1,.67], layers:[-.28,0,.02], neg:[-.27,0,.75], print:[-.32,0,1]},
    {view:[57,-23,1.04], input:[.5,0,.57], layers:[0,1,.30], neg:[-.4,0,1], print:[-.4,0,1]},
    {view:[45,-17,1.10], input:[.5,0,.57], layers:[0,1,.24], neg:[0,0,1], print:[-.38,0,1]},
    {view:[58,-16,1.02], input:[.5,0,.57], layers:[.24,0,.01], neg:[.365,1,.62], print:[-.27,1,1.08]},
    {view:[7,-4,1.31], input:[.46,0,.74], layers:[0,0,.01], neg:[.42,0,.5], print:[0,1,1]}
  ];

  function draw(time, control, turn, pitch) {
    const phase = Math.floor(time/10), at = time%10;
    const mix = smooth((at-8.2)/1.8);
    const from = shots[phase], to = shots[(phase+1)%shots.length];
    const blend = key => from[key].map((x,i)=>lerp(x,to[key][i],mix));
    const weight = i => (phase===i ? 1-mix : 0)+((phase+1)%6===i ? mix : 0);
    const [incline,roll,zoom] = blend('view');
    const tilt = Math.min(83,Math.max(0,incline+pitch+3*Math.sin(time*Math.PI/5)));
    const angle = roll+turn+5*Math.sin(time*Math.PI/10);
    const [startZ,srcA,sourceSize] = blend('input');
    const [recordZ,layerOpacity,spacing] = blend('layers');
    const [negZ,negativeOpacity,negSize] = blend('neg');
    const [paperZ,paperA,paperSize] = blend('print');
    const t = weight(3);
    const separation = phase===3 ? control.separation/100 : 1;
    const merged = 1-smooth(separation*2);
    const recordA = layerOpacity - t*merged;
    const opening = weight(0)*Math.sin(Math.PI*at/10);
    const gap = spacing*(1-t*(1-separation))+.026*opening;
    const negA = negativeOpacity + t*merged;
    const sourceZ = startZ+.035*opening;
    const cam = camera(tilt,angle,zoom,[
      [sourceZ,srcA,sourceSize],[negZ,negA,negSize],[paperZ,paperA,paperSize],
      [recordZ+gap,recordA,1],[recordZ-gap,recordA,1],[-.30,weight(1),1]
    ]);
    // The record and dye plates belong to the metered frame. Apply a
    // bracket choice to its matching negative and print in the last two shots.
    const ev = phase>=4 || (phase===3 && mix>0) ? control.ev : 0;
    if (ev!==lastEV) {
      lastEV = ev;
      texture('print',prints[lastEV+1],0,paper.firstChild);
      texture('negative',negatives[lastEV+1],0,negative.firstChild);
    }

    cam.place(source,sourceZ,srcA,sourceSize);
    cam.place(paper,paperZ,paperA,paperSize);
    cam.place(spectrum,-.30,weight(1));
    cam.place(negative,negZ,negA,negSize);
    const reveal = phase===5 ? (1-control.compare/100)*weight(5) : 0;
    const boundary = (frame[0]+frame[2]*(1-reveal))/W*100;
    wipe.hidden = split.hidden = reveal<=0;
    wipe.style.clipPath = 'inset(0 0 0 '+boundary+'%)';
    split.style.width = boundary+'%';
    split.style.opacity = reveal<.995 ? weight(5) : 0;

    const ctx = light.getContext('2d');
    ctx.clearRect(0,0,width,height);
    ctx.globalCompositeOperation = 'lighter';
    atmosphere(time,1+.65*weight(4)-.64*weight(5));
    records.forEach((sheet,i)=>{
      const spotlight = smooth((at-2*i)/.7)*smooth((2.7+2*i-at)/.7);
      const focus = control.record===-1 ? 1-weight(2)*.28*(1-spotlight) :
        control.record===i ? 1 : .09;
      const alpha = recordA*focus;
      const z = recordZ+(1-i)*gap;
      sheet.firstChild.style.opacity = 1-t;
      sheet.lastChild.style.opacity = t;
      cam.place(sheet,z,alpha);
      const top = i===0 || control.record===i;
      edgeLight(ctx,cam,z,1,H/W,inks[i+(t>.5?3:0)],alpha,time+i,top && srcA<.25);
    });
    edgeLight(ctx,cam,sourceZ,sourceSize,H/W,'#ffd8a0',srcA,time);
    edgeLight(ctx,cam,negZ,negSize,H/W,'#ff9142',negA,time+1,recordA<.15);
    rainbow(ctx,cam,phase===1 ? control.wavelength : 380,weight(1));
    projection(ctx,cam,negZ,paperZ,negSize,weight(4),time);
    const glow = weight(0)+.65*weight(1);
    bloom(ctx,...cam.project(.30*sourceSize,-.38*sourceSize,sourceZ),cam.scale*.37,.38*glow,'#ffe2a9');
    bloom(ctx,...cam.project(.30*sourceSize,-.38*sourceSize,sourceZ),cam.scale*.09,.54*glow,'#fff0c7');
    ctx.globalAlpha = 1;
  }

  return {init,resize,draw};
})();
