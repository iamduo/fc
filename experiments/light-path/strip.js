// D55-weighted samples of the sky, paint and sea, 380–780 nm by 5 nm.
// Normalize each patch separately to show its spectral shape.
const samples = [
  {"label":"Sky","x":0.79,"y":0.09,"power":[0.2946,0.3195,0.3445,0.4481,0.5517,0.5864,0.6212,0.6354,0.6497,0.6339,0.6183,0.7004,0.7833,0.8431,0.9045,0.9217,0.9404,0.9459,0.9528,0.9765,1,0.9853,0.9627,0.9668,0.9613,0.9348,0.9006,0.8587,0.818,0.8004,0.7844,0.7481,0.7148,0.6936,0.6734,0.6416,0.6112,0.5825,0.5551,0.5381,0.5221,0.4893,0.4589,0.4535,0.4497,0.4417,0.4355,0.4271,0.42,0.4077,0.3964,0.398,0.4,0.3908,0.3821,0.3844,0.3868,0.3941,0.4015,0.3927,0.3839,0.3617,0.3397,0.3463,0.353,0.3573,0.3616,0.3304,0.2993,0.3186,0.338,0.3501,0.3622,0.3343,0.3063,0.2657,0.225,0.2743,0.3236,0.3148,0.3061]},
  {"label":"Paint","x":0.562,"y":0.69,"power":[0.0089,0.0096,0.0103,0.0134,0.0165,0.0175,0.0184,0.0188,0.0191,0.0184,0.0177,0.0198,0.0216,0.0226,0.0234,0.0227,0.0218,0.0204,0.0188,0.0172,0.0154,0.0131,0.0113,0.0103,0.01,0.0103,0.0115,0.0137,0.0171,0.0221,0.0286,0.0354,0.0434,0.054,0.0672,0.0822,0.1007,0.1238,0.1523,0.1904,0.2371,0.2831,0.3342,0.4087,0.4882,0.5657,0.6399,0.7026,0.7565,0.7895,0.8137,0.8579,0.8975,0.9056,0.9068,0.929,0.9478,0.9745,1,0.9837,0.9671,0.9159,0.8625,0.8808,0.8986,0.9095,0.9203,0.8411,0.7619,0.811,0.8602,0.8911,0.922,0.8508,0.7797,0.6762,0.5727,0.6981,0.8236,0.8013,0.779]},
  {"label":"Sea","x":0.14,"y":0.54,"power":[0.2615,0.2837,0.3059,0.3979,0.4899,0.5208,0.5519,0.5646,0.5775,0.5639,0.5505,0.6245,0.6996,0.7547,0.8122,0.8309,0.8519,0.8622,0.8764,0.9095,0.9471,0.9537,0.9552,0.9843,1,0.9863,0.9547,0.9054,0.8508,0.8175,0.7855,0.735,0.6891,0.6561,0.6247,0.5837,0.5451,0.5092,0.4756,0.452,0.43,0.3955,0.3643,0.3541,0.3461,0.3357,0.3275,0.3184,0.311,0.3002,0.2905,0.2906,0.2912,0.2838,0.277,0.2782,0.2797,0.2848,0.29,0.2835,0.277,0.2609,0.245,0.2497,0.2546,0.2576,0.2607,0.2383,0.2158,0.2298,0.2437,0.2524,0.2612,0.241,0.2209,0.1916,0.1622,0.1978,0.2333,0.227,0.2207]}
];

(async () => {
  const root=document.getElementById('fc35');
  const $=s=>root.querySelector(s);
  const studio=$('#studio'), glass=$('#glass');
  const back=studio.getContext('2d'), front=glass.getContext('2d');
  const nav=[...$('nav').children], controls=[null,'points','records','spacing','bracket','wipe'];
  const reduced=matchMedia('(prefers-reduced-motion: reduce)');
  const still=document.createElement('canvas');
  const snapshot=still.getContext('2d');
  const clamp=n=>Math.min(1,Math.max(0,n));
  const mix=(a,b,t)=>a+(b-a)*t;
  const smooth=t=>.5-.5*Math.cos(Math.PI*clamp(t));
  const tau=2*Math.PI;
  let seed=123;
  const random=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296);
  let width,height,top,bottom,dpr,ribbon;
  let time=0,chapter=-1,playing=!reduced.matches,rate=1,previous=0,request=0;
  let drag,orbit=0,elevation=0,ev=0,inspect=false,record=-1,patch=0;
  const rays=Array.from({length:60},()=>[random(),random(),random()]);
  const grain=document.createElement('canvas');
  grain.width=grain.height=180;
  const gc=grain.getContext('2d'), noise=gc.createImageData(180,180);
  for(let i=0;i<noise.data.length;i+=4){
    noise.data.fill(random()*255,i,i+3);
    noise.data[i+3]=255;
  }
  gc.putImageData(noise,0,0);
  root.style.setProperty('--dust','url('+grain.toDataURL()+')');

  function resize(){
    width=root.clientWidth; height=root.clientHeight;
    dpr=Math.min(devicePixelRatio,2,3000/width);
    const compact=width<=690;
    top=Math.max(54,Math.min(height*.095,94));
    bottom=compact?111:Math.max(64,Math.min(110,height*.12));
    root.style.setProperty('--top',top+'px');
    root.style.setProperty('--bottom',bottom+'px');
    for(const c of [studio,glass]){
      const s=c===studio ? 1 : dpr;
      c.width=Math.round(width*s); c.height=Math.round(height*s);
      c.getContext('2d').setTransform(s,0,0,s,0,0);
    }
    ribbon.resize(width,height,dpr);
    clearDissolve();
    refresh();
  }

  function glow(ctx,x,y,w,h,color,power) {
    if(power<.001)return;
    ctx.save(); ctx.translate(x,y); ctx.scale(w,h);
    const paint=ctx.createRadialGradient(0,0,0,0,0,1);
    paint.addColorStop(0,color);
    paint.addColorStop(.27,color+'72');
    paint.addColorStop(1,color+'00');
    ctx.globalAlpha=clamp(power);
    ctx.fillStyle=paint;ctx.fillRect(-1,-1,2,2);ctx.restore();
  }
  function line(c,a,b,col,power,weight=1) {
    c.beginPath(); c.moveTo(a[0],a[1]); c.lineTo(b[0],b[1]);
    c.globalAlpha=clamp(power);c.strokeStyle=col;c.lineWidth=weight;c.stroke();
  }
  function fill(c,pts,col,power){
    c.beginPath();
    for(const v of pts)c.lineTo(v[0],v[1]);
    c.closePath();c.globalAlpha=clamp(power);c.fillStyle=col;c.fill();
  }
  function atmosphere(warm){
    const x=width*.42,y=.43*height;
    const span=Math.min(width,height);
    back.globalCompositeOperation='source-over';
    back.globalAlpha=1;
    back.fillStyle='#090a0b';back.fillRect(0,0,width,height);
    back.globalCompositeOperation='lighter';
    glow(back,width*.72,height*.47,width*.75,height*.82,'#7c9daf',.26);
    glow(back,x,y,width*.67,height*.77,'#ff9645',.31*warm);
    glow(back,x,height*.42,span*.50,span*.47,'#ffd48a',.54*warm);
    glow(back,width*.8,height*.5,span*.48,span*.44,'#ff5e19',.29*warm);
  }

  // The highlights stay fixed to the film as the viewer turns it.
  function rim(camera,depth,span,opacity,size,offset=0,color='#ffd39b',exposed=true){
    if(opacity<.01)return;
    const c=front;
    c.save(); c.globalCompositeOperation='lighter';
    for(const side of exposed?[-1,1]:[1]){
      const v=side*.50;
      const hot=.18*side;
      const steps=Math.ceil(110*span);
      let p=camera.point(-span,v,depth,size,offset);
      for(let i=1;i<=steps;i++){
        const u=-span+2*span*i/steps;
        const next=camera.point(u,v,depth,size,offset);
        const strength=opacity*(.28+.7*Math.exp(-80*(u-hot)**2));
        line(c,p,next,color,strength,1.2);
        p=next;
      }
      const [x,y]=camera.point(hot,v,depth,size,offset);
      glow(c,x,y,83,36,color,.18*opacity);
      glow(c,x,y,12,8,color,.58*opacity);
    }
    c.restore();
  }

  // One ray and one reconstructed value for each spectral sample.
  const hues=[264,242,211,178,125,81,54,35,17,7,2,0];
  const colors=Array.from({length:81},(_,i)=>{
    const p=i/8,j=Math.floor(p);
    return 'hsl('+mix(hues[j],hues[j+1],p-j)+' 98% 61%)';
  });
  function spectrum(camera,yBase,area,opacity,t){
    if(opacity<.001)return;
    const i=patch, sample=samples[i], prev=samples[(i+2)%3];
    const fade=inspect||i===0 ? 1 : smooth((t-i*2.7)/.4);
    const [x,y]=camera.point((sample.x-.5)*.943,(sample.y-.5)*.70);
    const w=Math.min(width*.83,area*1.47);
    const c=front;
    c.save(); c.globalCompositeOperation='lighter';
    let peak=0;
    const heights=sample.power.map((p,j)=>mix(prev.power[j],p,fade));
    const radius=w/80;
    for(let j=0;j<=80;j++){
      const power=heights[j],color=colors[j];
      if(power>heights[peak]) peak=j;
      const b=width*.5+(j-40)*radius;
      const cap=yBase-area*power*.215;
      const paint=c.createLinearGradient(x,y,b,yBase);
      paint.addColorStop(0,'rgba(250,240,215,.035)');
      paint.addColorStop(.76,color);paint.addColorStop(1,color);
      fill(c,[[x-1,y],[b-radius*.6,cap],[b+radius*.6,cap],[x+1,y]],paint,opacity*(.08+.21*power));
      line(c,[x,y],[b,cap],paint,power*.35*opacity,.75);
      line(c,[b,yBase],[b,cap],color,opacity*(.36+power*.50),radius*.63);
      line(c,[b-radius*.35,cap],[b+radius*.35,cap],'#fffffe',.8*opacity,1.5);
    }
    glow(c,x,y,54,54,'#fff5cf',opacity*.7);
    c.globalAlpha=opacity;
    c.strokeStyle='white';c.lineWidth=1.5;c.beginPath();c.arc(x,y,9,0,tau);c.stroke();
    c.font='500 11px Menlo,monospace';c.textAlign='center';c.fillStyle='#d3ccc2';
    c.fillText('380',width*.5-w/2,yBase+18); c.fillText('780',width*.5+w/2,yBase+18);
    c.fillStyle='#ffffff';
    c.fillText((380+peak*5)+' nm',width*.5+(peak-40)*radius,yBase-area*.215-12);
    c.restore();
  }

  function enlarger(cam,z,size,py){
    const c=front;
    c.save();c.globalCompositeOperation='lighter';
    const beam=(u,v,strength)=>{
      const a=cam.point(u,.32,z,size), b=cam.point(v,.32,z,size);
      const d=cam.point(u,.31,0,1,py),e=cam.point(v,.31,0,1,py);
      const tint=c.createLinearGradient(a[0],a[1],d[0],d[1]);
      tint.addColorStop(0,'#ffc66a11');tint.addColorStop(.25,'#ffd594');
      tint.addColorStop(.64,'#ffca74bb');tint.addColorStop(1,'#ffc27700');
      fill(c,[a,b,e,d],tint,strength);
    };
    beam(-.47,.47,.25);
    for(const [r,k,f] of rays){
      const u=(r-.5)*.87;
      beam(u,u+.025*k,.096*f);
    }
    const [x,y]=cam.point(-.22,.38,z,size);
    glow(c,x,y,180,87,'#ffb056',.5);
    glow(c,x,y,54,28,'#ffe0aa',.65);
    c.restore();
  }

  // Project the negative carrier and the easel in their respective planes.
  function mount(cam,z,scale,offset,paper) {
    const pt=(u,v)=>cam.point(u,v,z,scale,offset);
    const h=paper ? .418 : .58;
    const w=paper ? .54 : .62;
    const corners=[pt(-w,-h),pt(w,-h),pt(w,h),pt(-w,h)];
    const drop=paper?6:4;
    const edge=corners.map(([x,y])=>[x,y+drop]);
    back.save();
    back.globalCompositeOperation='source-over';
    back.shadowColor='#000b';
    back.shadowBlur=paper?26:12;
    back.shadowOffsetY=paper?15:4;
    fill(back,edge,'#0c0c0c',1);
    back.shadowColor='transparent';
    const metal=back.createLinearGradient(...corners[0].slice(0,2),...corners[2].slice(0,2));
    metal.addColorStop(0,'#252526');
    metal.addColorStop(.36,'#575451');
    metal.addColorStop(.65,'#32302e');
    metal.addColorStop(1,'#191918');
    fill(back,corners,metal,1);
    for(let i=0;i<4;i++)line(back,corners[i],corners[(i+1)%4],'#ffe0bc',i===0 ? .55 : .28);
    line(back,edge[2],edge[3],'#ffe0bc',.25);
    for(const side of [-1,1]){
      // Registration marks on the easel and two retaining rails on the carrier.
      if(paper){
        for(let i=-20;i<=20;i++){
          line(back,pt(i/40,side*.407),pt(i/40,side*(i%5 ? .397 : .389)),'#d4cebb',.71);
        }
      }else{
        line(back,pt(side*.569,-.48),pt(side*.569,.48),'#121315',1,4);
        line(back,pt(side*.562,-.48),pt(side*.562,.48),'#c8b9a3',.56);
        for(const end of [-1,1]){
          const [x,y]=pt(side*.569,end*.4);
          back.beginPath();back.ellipse(x,y,3.8,2.55,0,0,tau);
          back.fillStyle='#ada699';back.fill();
          line(back,[x-2,y+1],[x+2,y-1],'#111',.9);
        }
      }
    }
    back.restore();
  }

  // Each shot has a fixed lens position. Emulsion and Dyes share a composition
  // so a given record stays registered with the dye it produces.
  const shots=[
    // pitch, roll, curvature, width relative to the stage, vertical offset
    [.38,-.062,.51,1.045,0],
    [.26,-.04,.29,.58,-.255],
    [1.01,-.105,.22,.89,0],
    [1.01,-.105,.22,.89,0],
    [.92,0,0,.95,-.012],
    [0,0,0,1.34,0]
  ];
  function render(){
    const [angle,roll,bend,scale,dy]=shots[chapter];
    const area=height-top-bottom-(chapter===0?0:52);
    const center=top+area/2;
    const pitch=Math.min(1.31,Math.max(-.09,angle+elevation));
    const spin=roll+orbit;
    const widthLimit=chapter===4 ? .8 : .92;
    const maxWidth=width*(widthLimit-.18*Math.abs(Math.sin(spin)));
    const size=Math.min(area*scale,maxWidth)/(1+Math.abs(orbit)*.55);
    const cam=ribbon.camera({x:width/2,y:center+area*dy,size,pitch,roll:spin,bend,yaw:orbit*.4});
    front.clearRect(0,0,width,height);
    ribbon.clear();
    atmosphere([1,.48,.77,.77,.53,.28][chapter]);
    const span=Math.min(2,Math.ceil(width/(size*2)));
    const strip=(name,params,extent)=>{
      for(let i=-span;i<=span;i++){
        const edge=i!==0;
        const opacity=edge?params.alpha*extent:params.alpha;
        if(opacity<.001)continue;
        let image=name;
        if(edge&&name==='coast') image='negative'+Math.sign(i);
        cam.sheet(image,{...params,id:i,alpha:opacity,light:edge ? .8 : 1});
      }
    };

    if(chapter===5){
      cam.sheet('print'+ev,{paper:true});
      const coverage=Number($('#compare').value)/100;
      if(coverage<1){
        const extent=.031+.938*(1-coverage);
        cam.sheet('before',{paper:true,extent});
        if(coverage>.005){
          const bound=extent-.5;
          line(front,cam.point(bound,-.347),cam.point(bound,.347),'white',1,2);
        }
      }
      return;
    }
    if(chapter===4){
      const z=.337, scale=.58, offset=.238*size;
      mount(cam,0,1,offset,true);
      mount(cam,z,scale,0,false);
      cam.sheet('print'+ev,{paper:true,offset});
      cam.sheet('negative'+ev,{z,scale});
      rim(cam,z,.5,.72,scale);
      enlarger(cam,z,scale,offset);
      return;
    }
    if(chapter===2||chapter===3){
      const dyes=chapter===3;
      const separation=dyes?Number($('#separate').value)/100:1;
      const layers=smooth(separation*2.55);
      if(layers<1){
        strip('negative0',{alpha:1-layers},1);
        rim(cam,0,1.5,1-layers,1);
      }
      const colors=dyes?['#ffef7a','#ff85c4','#75e4ff']:['#6d99ff','#6bffc5','#ff7552'];
      for(let j=2;j>=0;j--){
        const z=(1-j)*.302*separation;
        const alpha=layers*(record<0||j===record?1:.09);
        strip((dyes?'YMC':'BGR')[j],{z,alpha},.77);
        rim(cam,z,1.5,alpha,1,0,colors[j],j===0||record===j);
      }
    }else{
      strip('coast',{alpha:1},chapter===0?1:.26);
      rim(cam,0,1.5,chapter===0?1:.55,1);
      if(chapter===1)spectrum(cam,center+area*.425,area,1,time%10);
    }
    // A dark gate keeps reflected light off the neighboring frames.
    const vignette=front.createLinearGradient(0,0,width,0);
    const side=Math.max(.03,(1-size/width)*.48);
    for(const [u,alpha] of [[0,'b0'],[side,'00'],[1-side,'00'],[1,'b0']])
      vignette.addColorStop(u,'#08090a'+alpha);
    front.fillStyle=vignette;front.fillRect(0,0,width,height);
  }

  // Take a single still immediately after drawing the outgoing WebGL frame.
  // Manual seeks and reduced motion always cut directly to the selected view.
  function clearDissolve(){
    if(still.width)still.width=still.height=0;
  }
  function capture(){
    render();
    still.width=glass.width;still.height=glass.height;
    for(const layer of [studio,$('#stock'),glass]){
      snapshot.drawImage(layer,0,0,still.width,still.height);
    }
  }

  function pressed(group,index){
    [...$('#'+group).children].forEach((button,j)=>{
      if(button.getAttribute('aria-pressed')!==String(j===index))
        button.setAttribute('aria-pressed',j===index);
    });
  }
  function update(){
    const index=Math.floor(time/10), t=time%10;
    if(index!==chapter){
      if(playing && chapter>=0 && !reduced.matches && t<.6)capture();
      else clearDissolve();
      chapter=index;
      dirty=true;
      inspect=false; record=-1;
      nav.forEach((el,j)=>{
        el.style.setProperty('--played',j<index?1:0);
        el.setAttribute('aria-current',j===index);
        if(controls[j]) $('#'+controls[j]).hidden=j!==index;
      });
      glass.setAttribute('aria-label',[
        '35 mm filmstrip. Drag to rotate.',
        'Estimated daylight spectrum from a sampled area of the photograph.',
        'Separated blue, green and red exposures.',
        'Yellow, magenta and cyan dyes combine into a negative.',
        'Filtered light projects the negative onto Endura paper.',
        'Original on the left, Portra 400 print on the right.'
      ][index]);
      pressed('records',-1);
      pressed('bracket',ev+1);
    }
    if(!inspect) {
      if(chapter===1)patch=Math.min(2,Math.floor(t/2.7));
      if(chapter===3)$('#separate').value=Math.round(100*(1-smooth((t-1.1)/5.4)));
      if(chapter===5)$('#compare').value=Math.round(100*(1-smooth((t-1)/2.4)*(1-smooth((t-4)/3))));
    }
    if(chapter===1) pressed('points',patch);
    nav[chapter].style.setProperty('--played',t/10);
    $('#position').value=time;
    const stamp='00:'+String(Math.floor(time)).padStart(2,'0');
    if($('time').textContent!==stamp)$('time').textContent=stamp;
  }

  // During a hold only the transport advances. A gesture, resize or
  // chapter change invalidates the image even when playback is paused.
  let dirty=true;
  function refresh(redraw=true){
    if(redraw)dirty=true;
    if(!request) request=requestAnimationFrame(tick);
  }
  function tick(now){
    request=0;
    if(!ribbon||document.hidden)return;
    if(playing&&!drag&&previous)time=(time+(now-previous)*rate/1000)%60;
    previous=now;
    update();
    if(dirty || still.width || chapter===1 || chapter===3 || chapter===5)render();
    dirty=false;
    if(still.width){
      const t=time%10;
      if(t>=.6 || !playing || drag)clearDissolve();
      else{
        front.globalAlpha=1-smooth(t/.6);
        front.drawImage(still,0,0,width,height);
        front.globalAlpha=1;
      }
    }
    sound.update(time,playing&&!drag);
    if(playing&&!drag)refresh(false);
  }
  function toggle(value){
    playing=value;
    if(value){inspect=false;record=-1;pressed('records',-1);}
    $('#play35').setAttribute('aria-label',value?'Pause':'Play');
    const icon=$('#play35 path');
    icon.setAttribute('d',value?'M6 4v12M14 4v12':'M5 3l12 7-12 7Z');
    icon.setAttribute('stroke-width',value?4:1);
    icon.setAttribute('fill',value?'none':'currentColor');
    previous=0; sound.update(time,value);refresh();
  }
  function seek(value){
    time=(value+60)%60;
    previous=0;chapter=-1;refresh();
  }
  function pause(){
    toggle(false);
    inspect=true;
  }
  nav.forEach((el,i)=>el.onclick=()=>seek(i*10));
  $('#next35').onclick=()=>seek((chapter+1)*10);
  $('#previous').onclick=()=>seek((chapter-1)*10);
  $('#play35').onclick=()=>toggle(!playing);
  $('#position').oninput=e=>{toggle(false);seek(Number(e.target.value));};
  $('#rate').onclick=e=>{
    rate=({1:1.5,1.5:2,2:.5,.5:1})[rate];
    e.currentTarget.textContent=rate+'×';
  };
  $('#compare').oninput=$('#separate').oninput=pause;
  for(const group of ['records','points','bracket']){
    [...$('#'+group).children].forEach((button,i)=>button.onclick=()=>{
      pause();
      if(group==='records')record=record===i?-1:i;
      if(group==='points')patch=i;
      if(group==='bracket')ev=i-1;
      pressed(group,group==='records'?record:i);
    });
  }
  glass.onpointerdown=e=>{
    if(drag||e.button!==0)return;
    glass.setPointerCapture(e.pointerId);
    drag={x:e.clientX,y:e.clientY,orbit,elevation,id:e.pointerId};refresh();
  };
  glass.onpointermove=e=>{
    if(drag?.id!==e.pointerId)return;
    orbit=Math.max(-.64,Math.min(.64,drag.orbit+(e.clientX-drag.x)/width*1.9));
    elevation=Math.max(-.54,Math.min(.55,drag.elevation+(e.clientY-drag.y)/height*1.6));
    $('#reset').hidden=false;refresh();
  };
  glass.onlostpointercapture=e=>{
    if(drag?.id===e.pointerId){drag=null;previous=0;refresh();}
  };
  $('#reset').onclick=()=>{orbit=elevation=0;$('#reset').hidden=true;refresh();};
  $('#sound').onclick=async e=>{
    const button=e.currentTarget,on=button.getAttribute('aria-pressed')==='true';
    if(on)sound.mute();
    button.setAttribute('aria-pressed',!on&&await sound.enable());
    sound.update(time,playing);
  };
  $('#full').hidden=!document.fullscreenEnabled;
  $('#full').onclick=async()=>{
    try {
      if(document.fullscreenElement) await document.exitFullscreen();
      else await root.requestFullscreen();
    }catch{$('#full').hidden=true;}
  };
  document.addEventListener('keydown',e=>{
    if(e.altKey||e.ctrlKey||e.metaKey||e.target.tagName==='INPUT')return;
    if(e.code==='Space'&&e.target.tagName!=='BUTTON'){e.preventDefault();toggle(!playing);}
    if(e.key==='ArrowRight')$('#next35').click();
    if(e.key==='ArrowLeft')$('#previous').click();
  });
  document.addEventListener('visibilitychange',()=>{
    previous=0;sound.update(time,playing);if(!document.hidden)refresh();
  });
  reduced.addEventListener('change',()=>{if(reduced.matches)toggle(false);});
  const maps={};
  const names=['coast','records','dyes','negative-1','negative0','negative1','print-1','print0','print1'];
  await Promise.all(names.map(async name=>{
    const img=new Image();
    img.src=name+'.webp';
    await img.decode();
    maps[name]=img;
  }));
  ribbon=makeRibbon($('#stock'),maps);
  new ResizeObserver(resize).observe(root);
  resize();toggle(playing);
})().catch(error=>{
  const out=document.getElementById('fc35').querySelector('#failure');
  out.hidden=false;
  out.textContent='Could not load film textures.';
  console.error(error);
});
