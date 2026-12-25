// Violet and far red are lifted into display gamut for legibility.
const pigments=[
  [380,81,36,245],[412,105,49,255],[448,48,93,255],[478,12,172,255],
  [499,5,245,216],[527,35,245,103],[551,176,245,27],[574,255,215,30],
  [594,255,130,20],[618,255,50,14],[652,255,20,12],[700,173,8,22],[780,75,5,11]
];
const tones=Array.from({length:81},(_,idx)=>{
  const n=380+idx*5;
  const i=Math.max(1,pigments.findIndex(p=>p[0]>=n)), a=pigments[i-1], b=pigments[i];
  return a.slice(1).map((v,k)=>Math.round(mix(v,b[k+1],(n-a[0])/(b[0]-a[0]))));
});
function color(k,a=1) {return 'rgba('+tones[k].join(',')+','+clamp(a)+')';}

function spread(g,x,y,w,h,ink,opacity,angle=0) {
  if (opacity<.002) return;
  g.save();g.translate(x,y);g.rotate(angle);g.scale(w,h);
  g.globalAlpha=clamp(opacity);
  const spot=g.createRadialGradient(0,0,0,0,0,1);
  spot.addColorStop(0,ink);spot.addColorStop(.26,ink+'88');
  spot.addColorStop(.56,ink+'29');spot.addColorStop(1,ink+'00');
  g.fillStyle=spot;g.fillRect(-1,-1,2,2);g.restore();
}
const hex=k=>'#'+tones[k].map(v=>v.toString(16).padStart(2,'0')).join('');


const samples=[14,32,52]; // 450, 540 and 640 nm
const trap=[.39,.018,.24];
const entry=[-.19,.012,-.16];
const blend=(a,b,t)=>a.map((x,i)=>mix(x,b[i],t));
const gaussian=x=>Math.exp(-x*x);

function glint(g,x,y,r,ink,a) {
  spread(g,x,y,r*2.0,r*1.45,ink,a*.45);
  spread(g,x,y,r*.8,r*.49,ink,a*.85);
  spread(g,x,y,r*2.4,r*.024,ink,a*.87);
  spread(g,x,y,r*.19,r*.119,'#fff9ed',a);
}

// A bundle of rays with a moving bright envelope. Its width and duration
// are magnified. The sensitivity of a whole record controls the glow only.
function shaft(g,a,b,k,size,power,time) {
  const n=random(183);
  const x=b[0]-a[0],y=b[1]-a[1],d=Math.hypot(x,y);
  g.save();g.translate(a[0],a[1]);g.rotate(Math.atan2(y,x));
  const core=hex(k);
  for (const [r,strength] of [[.174,.07],[.084,.15],[.030,.48],[.012,.83],[.004,.9]]) {
    const v=r*size, f=g.createLinearGradient(0,-v,0,v);
    f.addColorStop(0,core+'00');f.addColorStop(.5,r<.005?'#fffaff':core);f.addColorStop(1,core+'00');
    g.globalAlpha=clamp(power*strength);
    g.fillStyle=f;g.fillRect(0,-v,d,2*v);
  }
  for(let i=0;i<42;i++) {
    const y=(n()-.5)*size*.102;
    g.strokeStyle=color(k,.12+n()*.42);
    g.globalAlpha=clamp(power*.55);g.lineWidth=(n()*.002+.0002)*size;
    g.beginPath();g.moveTo(0,y);g.lineTo(d,y*.27);g.stroke();
  }
  if(time>=0 && time<=1) {
    const dx=d*time;
    spread(g,dx,0,size*.238,size*.053,core,1);
    spread(g,dx,0,size*.087,size*.008,'#efefff',1);
  }
  g.restore();
}

// Surface dye groups are enlarged locator marks, not structural formulas.
function dye(g,p,size,k) {
  g.save();
  g.translate(p[0],p[1]);g.rotate(-.33);
  spread(g,0,4,size*.151,size*.083,'#090812',.88);
  for(let j=-2;j<=2;j++) for(let i=-3;i<=3;i++) {
    const x=size*(i*.021+j*.009),y=size*(j*.019+.007*(i&1));
    bead(g,[x,y],size*.0115,3);
    g.fillStyle=color(k,.73);g.fillRect(x-size*.005,y-size*.004,size*.009,size*.004);
  }
  g.restore();
}
function electron(g,p,r,k) {
  g.save();g.globalCompositeOperation='lighter';
  spread(g,p[0],p[1],r*8,r*8,hex(k),.74);
  spread(g,p[0],p[1],r*3.9,r*3.9,'#88ddff',.94);
  spread(g,p[0],p[1],r*1.6,r*1.6,'#fffef8',1);
  g.fillStyle='#ffffff';g.beginPath();g.arc(p[0],p[1],r*.49,0,Math.PI*2);g.fill();
  g.restore();
}
function illuminate(g,cam,t,k,response,tuned) {
  const {layer,project,scale}=cam;
  const a=project(...entry),b=project(...trap);
  const source=project(-1.32+(layer===0?1.60:1.42)*cam.portrait,1.81,-.63);
  const outgoing=project(.69-(layer===0?1.26:1.13)*cam.portrait,-1.8,.03);
  const absorbed=response>=.01;
  const strength=Math.sqrt(response);
  const touch=gaussian((t-1.64)/.34);
  const incident=absorbed ? .06+.94*(1-smooth(1.68,2.50,t)) : 1;
  if(layer>0)dye(g,a,scale,k);
  bead(g,b,scale*.024,3);
  g.save();g.globalCompositeOperation='lighter';
  if(!tuned) {
    // Fainter paths provide a comparison to the selected wavelength.
    for (let i=0;i<3;i++) if(i!==layer) {
      const side=(i+1)%3===layer?-1:1;
      const x=side*.66;
      const p=project(x,.005,.01);
      shaft(g,project(x-.86+.73*cam.portrait,1.75,-.31),p,samples[i],scale,.21,-1);
      shaft(g,p,project(x+.68-.64*cam.portrait,-1.55,.31),samples[i],scale,.12,-1);
      glint(g,p[0],p[1],scale*.10,hex(samples[i]),.27);
    }
  }
  const travel=.72+.28*smooth(0,1.64,t);
  shaft(g,source,a,k,scale,incident,t<=1.64?travel:-1);
  const out=(1-strength)*.88*incident;
  shaft(g,a,outgoing,k,scale,out,absorbed?-1:smooth(1.64,3,t));
  const level=(.56+.28*touch)*strength*incident*(k>=26 && k<=39 ? .68 : 1);
  spread(g,a[0],a[1],scale*.82,scale*.49,hex(k),level*.85,-.25);
  spread(g,a[0],a[1],scale*.41,scale*.16,hex(k),level,-.15);
  glint(g,a[0],a[1],scale*.231,hex(k),level*1.2);
  if(absorbed){
    const r=random(49);
    for(let i=0;i<125;i++){
      const x=(r()-.5)*scale*.59, y=(r()-.5)*scale*.22;
      const size=r()*scale*.0043;
      g.fillStyle=color(k,level*r()*.68);
      g.fillRect(a[0]+x,a[1]+y,size,size);
    }
  }
  g.restore();
  if(!absorbed || t<1.65)return;
  const u=smooth(1.65,4.30,t);
  const p=blend(entry,trap,u);
  p[0]+=.034*Math.sin(u*36)*Math.sin(u*Math.PI);
  p[1]-=.09*Math.sin(u*Math.PI);
  p[2]+=.056*Math.sin(u*21)*Math.sin(u*Math.PI);
  const point=project(...p);
  g.save();g.globalCompositeOperation='lighter';
  spread(g,point[0],point[1],scale*.16,scale*.10,hex(k),.9);
  g.restore();
  electron(g,point,scale*.019,k);
  symbol(g,cam,point,'e⁻',-.065,smooth(1.85,2.4,t));
}

function symbol(g,cam,point,name,xOffset,alpha) {
  if(alpha<=0)return;
  const font=Math.max(cam.w*.019,cam.h*.026);
  const x=point[0]+cam.scale*xOffset,y=point[1]-Math.max(font*1.62,cam.scale*Math.abs(xOffset));
  if(x<font*1.5 || x>cam.w-font*1.5 || y<font*2.5)return;
  if(Math.abs(xOffset)>.1) {
    const start=name==='Ag⁺' ? .46 : .14;
    g.save();g.strokeStyle='#f3fcff';g.globalAlpha=alpha*.68;
    g.lineWidth=Math.max(1,font*.045);
    g.beginPath();
    g.moveTo(mix(point[0],x,start),mix(point[1],y,start));
    g.lineTo(mix(point[0],x,.78),mix(point[1],y,.78));g.stroke();
    g.restore();
  }
  spread(g,x,y,font*2.2,font*1.44,'#000511',alpha*.95);
  g.save();
  g.textAlign='center';g.textBaseline='middle';g.globalAlpha=alpha;
  g.font='500 '+font+'px -apple-system,BlinkMacSystemFont,Arial,sans-serif';
  g.fillStyle='#fff';g.fillText(name,x,y);
  g.restore();
}

function silver(g,cam,t,k) {
  const {project,scale}=cam;
  const sites=[[0,.28,.31],[-.27,.28,-.156],[.27,.28,-.156],[0,.72,0]];
  const stops=[6.50,7.97,9.08,10.19];
  const cluster=[];
  for(let i=0;i<4;i++) {
    const local=t-stops[i];
    if(local<-(i===0?1.6:1.08)) continue;
    const site=sites[i],p=project(...site);
    const seed=project(...blend([-1.9,1.28,-.35],site,i===0?1:smooth(-1.08,-.57,local)));
    if(local<0) {
      const progress=smooth(i===0?-1.35:-.62,0,local);
      const start=[[1.24,.06,-.35],[-1.12,-.13,.25],[1.16,-.02,.28],[-.88,.03,-.4]][i];
      const pos=blend(start,site,progress);
      pos[1]+=.23*Math.sin(Math.PI*progress);
      const ion=project(...pos);
      const r=scale*.257*(i===0?1:smooth(-.89,-.65,local));
      if(r>0)bead(g,ion,r,0);
      electron(g,seed,.065*scale,k);
      if(i===0 && local<-.24) {
        const alpha=smooth(-.24,-.48,local);
        symbol(g,cam,seed,'e⁻',-.38,alpha);
        symbol(g,cam,ion,'Ag⁺',.44,alpha);
      }
    } else {
      cluster.push(p);
    }
  }
  cluster.sort((a,b)=>a[2]-b[2]);
  for(const site of cluster)bead(g,site,scale*.285,2);
  g.save();g.globalCompositeOperation='lighter';
  const spot=project(...sites[0]);
  const flash=Math.max(...stops.map(s=>gaussian((t-s)/.21)));
  spread(g,spot[0],spot[1],scale*1.6,scale*1.38,hex(k),.14+.35*flash);
  for(let i=0;i<4;i++) {
    const p=project(...sites[i]);
    glint(g,p[0],p[1],scale*.38,hex(k),gaussian((t-stops[i])/.16));
  }
  g.restore();
}
