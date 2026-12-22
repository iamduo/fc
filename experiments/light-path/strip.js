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
  const clamp=n=>Math.min(1,Math.max(0,n));
  const mix=(a,b,t)=>a+(b-a)*t;
  const smooth=t=>.5-.5*Math.cos(Math.PI*clamp(t));
  const tau=2*Math.PI;
  let seed=123;
  const random=()=>((seed=Math.imul(seed,1664525)+1013904223>>>0)/4294967296);
  let width,height,top,bottom,dpr,ribbon;
  let time=0,chapter=-1,playing=!reduced.matches,rate=1,previous=0,request=0;
  let drag,orbit=0,elevation=0,ev=0,inspect=false,record=-1,patch=0;
  const motes=Array.from({length:240},()=>[random(),random(),random(),random()]);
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
    const x=width*(.36+.14*Math.sin(tau*time/30)),y=.47*height;
    const span=Math.min(width,height);
    back.globalCompositeOperation='source-over';
    back.globalAlpha=1;
    back.fillStyle='#090a0b';back.fillRect(0,0,width,height);
    back.globalCompositeOperation='lighter';
    glow(back,width*.72,height*.47,width*.75,height*.82,'#7c9daf',.26);
    glow(back,x,y,width*.67,height*.77,'#ff9645',.31*warm);
    glow(back,x,height*.42,span*.50,span*.47,'#ffd48a',.54*warm);
    glow(back,width*.8,height*.5,span*.48,span*.44,'#ff5e19',.29*warm);
    for(const [u,v,k,s] of motes){
      const h=(v+.032*Math.cos(tau*(u+time/30)))*height;
      const a=(u+.026*Math.sin(tau*(time/60+s)))*width;
      const f=clamp(1-Math.hypot((a-x)/width,(h-y)/height)*1.5);
      back.fillStyle='#ffedcf';
      back.globalAlpha=(.1+f*.46)*(.64+.35*Math.cos(tau*(time/10+u)));
      back.beginPath();back.arc(a,h,.26+k*k*1.15,0,tau);back.fill();
    }
  }

  // Long highlights travel along the curved edge as it turns past the light.
  function rim(camera,depth,span,opacity,size,offset=0,color='#ffd39b',exposed=true){
    if(opacity<.01)return;
    const c=front;
    c.save(); c.globalCompositeOperation='lighter';
    for(const side of exposed?[-1,1]:[1]){
      const v=side*.50;
      const hot=.33*Math.sin(time*tau/10+side*.45);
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

  // One ray and one measured height for each spectral sample.
  const hues=[264,242,211,178,125,81,54,35,17,7,2,0];
  const colors=Array.from({length:81},(_,i)=>{
    const p=i/8,j=Math.floor(p);
    return 'hsl('+mix(hues[j],hues[j+1],p-j)+' 98% 61%)';
  });
  function spectrum(camera,yBase,area,opacity,t){
    if(opacity<.001)return;
    const i=patch, sample=samples[i], prev=samples[(i+2)%3];
    const fade=inspect||t<2.7||t>8.1?1:smooth((t%2.7)/.4);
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

  function enlarger(cam,z,size,py,ps,opacity){
    if(opacity<.001)return;
    const c=front;
    c.save();c.globalCompositeOperation='lighter';
    const beam=(u,v,strength)=>{
      const a=cam.point(u,.32,z,size), b=cam.point(v,.32,z,size);
      const d=cam.point(u,.31,0,ps,py),e=cam.point(v,.31,0,ps,py);
      const tint=c.createLinearGradient(a[0],a[1],d[0],d[1]);
      tint.addColorStop(0,'#ffc66a11');tint.addColorStop(.25,'#ffd594');
      tint.addColorStop(.64,'#ffca74bb');tint.addColorStop(1,'#ffc27700');
      fill(c,[a,b,e,d],tint,strength*opacity);
    };
    beam(-.47,.47,.25);
    for(const [r,k,f] of motes.slice(0,70)){
      const u=(r-.5)*.87;
      beam(u,u+.025*k,.13*f*(.78+.2*Math.sin(time*tau/3+12*k)));
    }
    const [x,y]=cam.point(-.22,.38,z,size);
    glow(c,x,y,180,87,'#ffb056',opacity*.5);
    glow(c,x,y,54,28,'#ffe0aa',opacity*.65);
    c.restore();
  }

  const shots=[
    // pitch, roll, curvature, width relative to the stage, vertical offset
    [.48,-.14,.72,1.04,0],
    [.36,-.07,.41,.58,-.255],
    [1.04,-.19,.28,.86,0],
    [.98,-.13,.23,.89,0],
    [1.02,-.12,.032,.99,0],
    [.07,-.025,.005,1.24,0]
  ];
  function render(){
    const t=time%10;
    const phase=Math.floor(time/10);
    const next=(phase+1)%6;
    const move=smooth((t-8.15)/1.85);
    const weight=i=>(i===phase?1-move:i===next?move:0);
    const [angle,roll,bend,scale,dy]=shots[phase].map((v,i)=>mix(v,shots[next][i],move));
    const [frame,light,records,dyes,projection,paper]=shots.map((_,i)=>weight(i));
    const reserve=52*(1-frame);
    const area=height-top-bottom-reserve;
    const center=top+area/2;
    const separation=phase===3?Number($('#separate').value)/100:1;
    const pitch=Math.min(1.31,Math.max(-.09,angle-.42*dyes*(1-separation)+elevation+.063*Math.sin(time*tau/10)));
    const spin=roll+.056*Math.cos(tau*time/20)+orbit;
    const maxWidth=width*(.92-.18*Math.abs(Math.sin(spin)));
    const size=Math.min(area*scale,maxWidth)/(1+Math.abs(orbit)*.55);
    const cam=ribbon.camera({x:width/2,y:center+area*dy,size,pitch,roll:spin,bend,
      yaw:orbit*.4+.16*Math.sin(tau*time/20)*(1-.8*projection),time});
    front.clearRect(0,0,width,height);
    ribbon.clear();
    atmosphere(1+.55*projection-.52*light-.55*paper);
    const span=Math.min(2,Math.ceil(width/(size*2)));
    const strip=(name,params,extent)=>{
      for(let i=-span;i<=span;i++){
        const edge=i!==0;
        if(edge && extent<.001)continue;
        const opacity=edge?params.alpha*extent:params.alpha;
        if(opacity<.001)continue;
        let image=name;
        if(edge&&name==='coast') image='negative'+Math.sign(i);
        cam.sheet(image,{...params,id:i,alpha:opacity,light:edge ? .8 : 1});
      }
    };

    // The paper receives the projected image, then pivots to face the viewer.
    if(projection+paper>0){
      const a=projection+paper;
      const zPaper=projection*.256*size;
      cam.sheet('print'+ev,{alpha:a,offset:zPaper,paper:true});
      const coverage=phase===5?Number($('#compare').value)/100:1;
      if(coverage<1) {
        const extent=.031+.938*(1-coverage);
        cam.sheet('before',{alpha:paper,paper:true,offset:zPaper,extent});
        if(coverage>.005) {
          const bound=extent-.5;
          line(front,cam.point(bound,-.372,0,1,zPaper),cam.point(bound,.372,0,1,zPaper),'white',paper,2);
        }
      }
    }
    const developed=dyes*(1-smooth(separation*2.55));
    const negative=projection+developed;
    if(negative>0){
      const z=projection*.318;
      const s=1-.42*projection;
      strip('negative'+(phase===4||phase===3&&move>0?ev:0),{z,scale:s,alpha:negative},developed);
      rim(cam,z,.5+developed,negative,s);
      enlarger(cam,z,s,.256*size,1,projection);
    }
    const layers=records+dyes-developed;
    if(layers>.001){
      for(let j=2;j>=0;j--){
        const focus=record<0?1:j===record?1:.09;
        const z=(1-j)*(.302*records+.305*separation*dyes);
        const a=layers*focus;
        strip('BGR'[j],{z,alpha:a*records},.77);
        strip('YMC'[j],{z,alpha:a*dyes},.77);
        rim(cam,z,1.5,a,1,0,(dyes>.5?['#ffef7a','#ff85c4','#75e4ff']:['#6d99ff','#6bffc5','#ff7552'])[j],j===0||record===j);
      }
    }
    if(frame+light>.001){
      strip('coast',{alpha:frame+light},1-light*.74);
      rim(cam,0,1.5,frame+.55*light,1);
      spectrum(cam,center+area*.425,area,light,phase===1?t:0);
    }
    // A dark gate keeps reflected light off the neighboring frames.
    front.globalAlpha=(1-paper)*(1-projection);
    const vignette=front.createLinearGradient(0,0,width,0);
    const side=Math.max(.03,(1-size/width)*.48);
    for(const [u,alpha] of [[0,'b0'],[side,'00'],[1-side,'00'],[1,'b0']])
      vignette.addColorStop(u,'#08090a'+alpha);
    front.fillStyle=vignette;front.fillRect(0,0,width,height);
    front.globalAlpha=1;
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
      chapter=index;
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
      patch=chapter===1?Math.min(2,Math.floor(t/2.7)):0;
      $('#separate').value=Math.round(100*(1-smooth((t-1.1)/5.4)));
      $('#compare').value=Math.round(100*(1-smooth((t-1)/2.4)*(1-smooth((t-4)/3))));
    }
    if(chapter===1) pressed('points',patch);
    nav[chapter].style.setProperty('--played',t/10);
    $('#position').value=time;
    const stamp='00:'+String(Math.floor(time)).padStart(2,'0');
    if($('time').textContent!==stamp)$('time').textContent=stamp;
  }

  function refresh(){
    if(!request) request=requestAnimationFrame(tick);
  }
  function tick(now){
    request=0;
    if(!ribbon||document.hidden)return;
    if(playing&&!drag&&previous)time=(time+(now-previous)*rate/1000)%60;
    previous=now; update();render();
    sound.update(time,playing&&!drag);
    if(playing&&!drag)refresh();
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
    // Keep the selected material fully visible during a manual inspection.
    time=Math.min(time,chapter*10+8.1);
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
