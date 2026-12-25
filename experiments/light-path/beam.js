// Project the optical cutaway and its wavelengths on the same coordinate system.
// Glass is a schematic for dispersion. Only the data controls the plot heights.
function makeBeam(canvas,photo) {
  const ctx = canvas.getContext('2d');
  const tau = 2*Math.PI;
  const primaries = ['#ff6954','#66edac','#599eff'];
  const hues = [
    [380,'#7845f6'],[420,'#855aff'],[460,'#4083ff'],[490,'#2edffe'],
    [520,'#25ee99'],[550,'#97f152'],[575,'#ffe65c'],[600,'#ff9b39'],
    [635,'#ff4738'],[680,'#f12246'],[725,'#c41351'],[780,'#831d49']
  ];
  const color = Array.from({length:81},(_,i)=>{
    const nm = 380+5*i;
    const k = hues.findIndex(([n])=>n>=nm);
    const [lo,a] = hues[Math.max(0,k-1)], [hi,b] = hues[k];
    const f = (nm-lo)/(hi-lo||1);
    return '#'+[1,3,5].map(j=>Math.round((1-f)*parseInt(a.slice(j,j+2),16)+
      f*parseInt(b.slice(j,j+2),16)).toString(16).padStart(2,'0')).join('');
  });
  let w,h,mobile,left,right,axis,top,cx,cy,radius;
  const clamp = x => Math.min(1,Math.max(0,x));
  const px = i => left+(right-left)*i/80;
  const py = v => axis-(axis-top)*v;
  const peak = a => Math.max(1e-18,...a);
  const norm = (a,m=peak(a))=>a.map(v=>v/m);

  function layout() {
    w = canvas.clientWidth; h = canvas.clientHeight;
    const dpr = Math.min(2,devicePixelRatio,3000/w);
    canvas.width = Math.round(w*dpr); canvas.height = Math.round(h*dpr);
    ctx.setTransform(dpr,0,0,dpr,0,0);
    mobile = w<621 && (w<=435 || h>w*.82);
    left = .055*w; right = w-left;
    const pw = mobile ? Math.min(.465*w,.43*h) : Math.min(.347*w,.59*h);
    const ph = pw*2/3;
    const ry = Math.max(mobile ? Math.max(60,ph/2+30) : 64,h*(mobile ? .19 : .24));
    const rect = {x:left,y:Math.max(4,ry-ph/2-6),w:pw,h:ph};
    cx = mobile ? .5*w : .514*w;
    cy = mobile ? Math.max(h*.435,ph+28+h*.105) : h*.28;
    radius = Math.min(w*(mobile ? .144 : .101),h*(mobile ? .113 : .184));
    axis = h-Math.min(36,Math.max(24,h*.056));
    top = Math.max(rect.y+rect.h+49,cy+radius*.85,h*(mobile ? .604 : .53));
    if (mobile) top=Math.max(top,cy+1.12*radius+26);
    top = Math.min(top,axis-h*.20);
    const section = canvas.parentElement;
    section.classList.toggle('compact',mobile);
    for (const [key,v] of Object.entries({px:rect.x,py:rect.y,pw,ph,ry,chart:top-12}))
      section.style.setProperty('--'+key,v+'px');
    return rect;
  }
  function path(points, close=false) {
    ctx.beginPath();
    for (const p of points) ctx.lineTo(p[0],p[1]);
    if (close) ctx.closePath();
  }
  function line(a,b,ink,width=1,alpha=1) {
    path([a,b]);ctx.lineWidth=width;ctx.strokeStyle=ink;
    ctx.globalAlpha=clamp(alpha);ctx.stroke();
  }
  function face(points,paint,alpha=1,edge=null) {
    path(points,true);ctx.fillStyle=paint;ctx.globalAlpha=clamp(alpha);ctx.fill();
    if (edge) {ctx.lineWidth=.9;ctx.strokeStyle=edge;ctx.stroke();}
  }
  function gradient(a,b,stops) {
    const g=ctx.createLinearGradient(a[0],a[1],b[0],b[1]);
    stops.forEach((s,i)=>g.addColorStop(i/(stops.length-1),s));
    return g;
  }
  function glow(x,y,rx,ry,ink,alpha) {
    ctx.save();
    ctx.translate(x,y);ctx.scale(rx,ry);
    ctx.globalAlpha=clamp(alpha);
    const g=ctx.createRadialGradient(0,0,0,0,0,1);
    g.addColorStop(0,ink);g.addColorStop(.32,ink+'64');g.addColorStop(1,ink+'00');
    ctx.fillStyle=g;ctx.fillRect(-1,-1,2,2);ctx.restore();
  }

  function prism() {
    // A triangular glass prism with polished facets and internal reflections.
    const p = (x,y)=>[cx+radius*x,cy+radius*y];
    const a=p(-.9,.49), b=p(-.07,-.89), c=p(.7,.49);
    const d=p(.97,.29), e=p(.22,-1), f=p(-.53,.24);
    face([a,f,d,c],gradient(a,d,['#7a92bb','#0c1729','#75829a','#162336','#99929a']),.92,'#8292a4');
    face([b,e,d,c],gradient(b,d,['#e2f4ff','#293950','#0e1926','#223249','#bdcbd7']),.87,'#dae7fa');
    face([a,b,e,f],gradient(a,e,['#abcaff','#344456','#15222e','#718599','#16263b']),.82,'#dae9f7');
    face([a,b,c],gradient(p(-.7,-.35),p(.35,.62),
      ['#415374','#0b1724','#09101a','#111923','#283540']),.82,'#cad8ec');
    face([p(-.85,.455),p(-.067,-.81),p(-.105,.25)],gradient(a,b,['#b5e8ff89','#d5eeff00','#daeafd40']),.58);
    face([f,p(.31,-.17),c],gradient(f,c,['#44678c33','#19334700','#79a1d654']));
    face([p(-.82,.45),p(.05,.26),p(.65,.45)],gradient(a,c,['#9faeff3b','#5695d927','#9bd7ff46','#fff5c868']),.8);
    line(p(-.86,.468),p(.65,.468),'#f2fbff',1,.76);
    line(p(-.842,.44),p(-.067,-.81),'#aff2ff',.95,.88);
    line(p(.64,.448),p(-.061,-.82),'#afc7ff',.85,.6);
    line(e,d,'#e2edf7',1.6,.56);
    line(p(.175,-.93),p(.885,.28),'#dae3ff',.8,.45);
    glow(...b,9,9,'#ebf8ff',.78);
  }

  function layers(stage,records) {
    const inks = stage===1 ? [...primaries].reverse() :
      stage===2 ? ['#ffe460','#ff5497','#2eddf2'] : ['#fffdf7','#d3c39d','#706757'];
    const spacing = [0,.52,.28,.084][stage];
    const thickness=stage===3 ? .06 : .095;
    function project(x,y,z) {
      const depth=.41*x+.75*y+.5*z;
      const k=radius/(stage===3?1:1-.10*depth);
      return [cx+k*(x*.92-y*.42),cy+k*(y*.49+x*.2-z*.92)];
    }
    for (let i=2;i>=0;i--) {
      const z=(1-i)*spacing;
      const v=(x,y,d=0)=>project(x,y,z+d);
      const [a,b,c,d]=[v(-.79,-.6),v(.79,-.6),v(.79,.6),v(-.79,.6)];
      const ink=inks[i];
      const [bb,cc,dd]=[v(.79,-.6,-thickness),v(.79,.6,-thickness),v(-.79,.6,-thickness)];
      face([b,c,cc,bb],gradient(b,c,[ink+'a8','#141d27',ink]),1,ink);
      face([c,d,dd,cc],gradient(d,c,[ink,'#131821',ink+'aa',ink]),1,ink);
      const tint=stage===3 ? ['#f4f0df','#fffef6','#d6cdb8'] :
        [ink+'f7',ink+'40','#121520c2',ink+'9f',ink+'e3'];
      face([a,b,c,d],gradient(a,c,tint),.95,ink);
      line(d,c,'#fff9e7',.86,.9);
      if (stage!==3) {
        for (const side of [-1,1]) for (let j=0;j<7;j++){
          const x=-.672+j*.211,y=side*.513;
          face([v(x,y),v(x+.084,y),v(x+.084,y+.048),v(x,y+.048)],'#060910',.85);
        }
        glow(...c,21,7,ink,.7);
        if (stage===1) {
          const weight=records[2-i];
          glow(...v(0,0),radius*.60,radius*.30,ink,.86*weight);
          line(c,d,ink,1+2*weight,.3+.7*weight);
        }
      } else if (i===0) {
        // An affine projection keeps the current print inside its white margin.
        const [x,y]=v(-.72,-.53), b=v(.72,-.53), d=v(-.72,.53);
        ctx.save();
        ctx.globalAlpha=1;
        ctx.transform(b[0]-x,b[1]-y,d[0]-x,d[1]-y,x,y);
        ctx.drawImage(photo,0,0,1,1);
        ctx.restore();
      }
    }
  }

  function projectLight(source,levels,stage,selected,records,isolated) {
    const origin=[cx,cy+radius*.46];
    ctx.save();
    ctx.globalCompositeOperation='lighter';
    for (let i=0;i<81;i++) {
      const x=px(i),y=py(levels[i]),strength=levels[i];
      if (isolated && i!==selected) continue;
      const a=[cx+(i-40)*radius*.014,origin[1]];
      const b=[x,y];
      const ink=color[i], t=(right-left)/160;
      const paint=gradient(a,[x,axis],[ink+'72',ink+'ce',ink+'8b',ink+'15']);
      face([[a[0]-.8,a[1]],[a[0]+.8,a[1]],[x+t*1.10,y],[x-t*1.10,y]],paint,.09+.26*strength);
      line(a,b,paint,.8,.095+.285*strength);
      glow(x,y,4*t,Math.min(60,h*.10),ink,.081*strength);
    }
    line([cx+(selected-40)*radius*.014,origin[1]],[px(selected),py(levels[selected])],
      color[selected],isolated?2.8:1.15,.92);
    ctx.restore();
    if (stage===0 || stage===4) prism();
    else layers(stage,records);
    ctx.save();
    ctx.globalCompositeOperation='lighter';
    const focus=stage===3 ? [cx-radius*.96,cy+radius*.055] : [cx-radius*.14,cy+radius*.02];
    const tint=isolated ? color[selected] : gradient(source,focus,['#fbfdff19','#fff8e0b0','#fffcf7']);
    line(source,focus,tint,7,.07);
    line(source,focus,tint,2,.38);
    line(source,focus,tint,.85,.98);
    if (stage===3) {ctx.restore();return;}
    for(let i=0;i<81;i++) {
      const end=[cx+(i-40)*radius*.014,origin[1]];
      if (isolated && i!==selected) continue;
      line(focus,end,color[i],isolated?2.8:1,isolated?1:.05+.17*levels[i]);
    }
    glow(...focus,radius*.43,radius*.34,'#d7edff',.65);
    glow(...focus,13,6,'#ffffff',1);
    glow(...focus,radius*.49,1.2,'#ffffff',.74);
    glow(...origin,radius*.61,radius*.12,'#c2e2ff',.38);
    ctx.restore();
  }
  function profile(data,paint,fillOpacity,alpha=1,width=1.5) {
    const pts=Array.from(data,(v,i)=>[px(i),py(v)]);
    if(fillOpacity) face([[left,axis],...pts,[right,axis]],paint,fillOpacity);
    path(pts);
    ctx.lineWidth=width;ctx.lineJoin='round';ctx.globalAlpha=alpha;ctx.strokeStyle=paint;ctx.stroke();
  }

  function draw({stage,current,other,source,band,sensitivity,bandMode}) {
    ctx.clearRect(0,0,w,h);
    const {power,contributions,transmission,reflected}=current;
    const maxSensitivity=sensitivity.map(row=>norm(row));
    const maxContribution=peak(contributions.map(row=>peak(row)));
    const response=contributions.map(row=>norm(row,maxContribution));
    const data=[power,power,transmission,reflected,power][stage];
    const maximum=stage===4 ? Math.max(peak(data),peak(other.power)) : peak(data);
    const levels=norm(data,maximum);
    const x=px(band);
    const rainbow=ctx.createLinearGradient(left,0,right,0);
    for(const [nm,ink] of hues) rainbow.addColorStop((nm-380)/400,ink);

    glow(cx,cy,radius*2.8,radius*1.9,'#5678b9',.115);
    const rays=stage===1 ? levels.map((_,k)=>Math.max(...response.map(row=>row[k]))) : levels;
    const records=stage===1 ? response.map(row=>row[band]/Math.max(1e-18,rays[band])) : null;
    projectLight(source,rays,stage,band,records,bandMode);
    ctx.save();
    const font=Math.max(11,Math.min(14,w*.013));
    ctx.font='500 '+font+'px ui-monospace,Menlo,monospace';
    ctx.textBaseline='middle';
    for(let i=0;i<=80;i++){
      if(i%10===0)line([px(i),top],[px(i),axis],'#cfe5fa',.65,.095);
      line([px(i),axis+3],[px(i),axis+(i%10===0?10:6)],'#e1e7f5',1,i%10===0?.6:.23);
      if(i%(mobile?20:10)===0){
        ctx.fillStyle='#b6b9c2';ctx.globalAlpha=1;
        ctx.textAlign=i===0?'left':i===80?'right':'center';
        ctx.fillText((380+i*5)+(i===80?' nm':''),px(i),axis+19);
      }
    }
    for(const value of [0,.5,1])line([left,py(value)],[right,py(value)],'#b5cfee',.65,value===0?.3:.12);
    if (stage===1) {
      ctx.setLineDash([3,4]);
      maxSensitivity.forEach((row,j)=>profile(row,primaries[j],0,.60,1.2));
      ctx.setLineDash([]);
      ctx.globalCompositeOperation='lighter';
      response.forEach((row,j)=>profile(row,primaries[j],.26,1,2));
    } else {
      ctx.globalCompositeOperation='lighter';
      for(let i=0;i<81;i++){
        const k=px(i),v=py(levels[i]);
        const bar=gradient([k,v],[k,axis],[color[i],color[i]+'95',color[i]+'46']);
        line([k,v],[k,axis],bar,Math.max(1.3,(right-left)/103),bandMode && i!==band ? .35 : .85);
      }
      profile(levels,rainbow,.11,.88,1.65);
      if (stage===4) {
        ctx.setLineDash([4,4]);profile(norm(other.power,maximum),'#eaf5ff',0,.88,1.6);ctx.setLineDash([]);
      }
    }
    ctx.restore();

    // Crosshair and selection label above the chart.
    ctx.save();
    const y=py(levels[band]);
    line([x,top-2],[x,axis],'#ffffff',.95,.72);
    const marks=stage===1?response.map((row,i)=>[py(row[band]),primaries[i]]):[[y,color[band]]];
    for(const [cy,ink] of marks) {
      ctx.globalAlpha=1;ctx.beginPath();ctx.arc(x,cy,3.6,0,tau);
      ctx.fillStyle=ink;ctx.fill();ctx.strokeStyle='#ffffff';ctx.lineWidth=1.3;ctx.stroke();
    }
    ctx.font='500 '+(font+1)+'px ui-monospace,Menlo,monospace';
    const label=(380+band*5)+' nm', width=ctx.measureText(label).width+12;
    const dx=Math.min(right-width/2,Math.max(left+width/2,x));
    ctx.fillStyle='#08090bed';
    ctx.beginPath();ctx.roundRect(dx-width/2,top-font-13,width,font+8,4);ctx.fill();
    ctx.fillStyle='#fff';ctx.textAlign='center';ctx.textBaseline='middle';
    ctx.fillText(label,dx,top-font/2-9);
    ctx.restore();
    // A fixed high-contrast sight remains legible over both sky and shadows.
    ctx.globalAlpha=1;
    const size=mobile?7:9;
    for(const [width,ink] of [[3.6,'#0009'],[1.55,'#fff']]){
      ctx.beginPath();ctx.arc(...source,size,0,tau);
      ctx.lineWidth=width;ctx.strokeStyle=ink;ctx.stroke();
    }
    ctx.beginPath();ctx.arc(...source,1.6,0,tau);ctx.fillStyle='#fff';ctx.fill();
  }
  return {layout,draw,color};
}
