// Exposure travels across the sky, turns at the headland and comes back
// across the car. Calculations live in film coordinates so the marks stay
// attached to the curled surface when the viewer turns the camera.
function stroke(t) {
  if(t<.39) {
    const u=.02+.96*t/.39;
    return [u,.255+.056*Math.sin(6*u-.75)+.055*u];
  }
  if(t<.47) {
    const a=Math.PI*(t-.39)/.08;
    return [.98+.036*Math.sin(a),.49-.225*Math.cos(a)];
  }
  const u=.98-.96*(t-.47)/.39;
  return [u,.736+.066*Math.sin(6*u+.07)];
}

function arrival(u,v) {
  const a=v-(.255+.056*Math.sin(6*u-.75)+.055*u);
  const b=v-(.736+.066*Math.sin(6*u+.07));
  const fold=v+.049*Math.sin(9*u-.6)+.017*Math.sin(24*u+6*v);
  return mix(.39*u+.54*a*a,.47+.39*(1-u)+.54*b*b,smooth(.437,.615,fold));
}

// A fixed grain pattern reveals highlights first. The irregular edge is
// anchored to the emulsion, independent of the frame rate and playback order.
function textureTime(u,v,value,noise) {
  const ridge=Math.sin(11*u+16*v)+.44*Math.sin(47*u-34*v)+.23*Math.sin(124*v+27*u);
  return arrival(u,v)+.033+.009*ridge+.037*(.5-value)+.046*(noise-.5);
}

// Rasterize once per camera pose. Keep the actual three renderer records
// alongside the arrival map so pausing, seeking and replay are deterministic.
function exposurePlate(cam) {
  const {w,h}=cam;
  const positions=new Uint32Array(w*h), times=new Float32Array(w*h);
  const channels=new Uint8Array(3*w*h);
  let count=0, original, image, ctx;
  let left=w,top=h,right=0,bottom=0;
  function register(x,y,u,v,index,textures) {
    left=Math.min(left,x);right=Math.max(right,x);
    top=Math.min(top,y);bottom=Math.max(bottom,y);
    positions[count]=y*w+x;
    let sum=0;
    for(let i=0;i<3;i++) {
      const value=textures[i][index];
      channels[count*3+i]=value;
      sum+=value;
    }
    const grain=(Math.imul(index>>>2,0x9e3779b1)>>>0)/4294967296;
    times[count]=textureTime(u,v,sum/765,grain);
    count++;
  }
  function prepare(base) {
    ctx=base.getContext('2d');
    image=ctx.getImageData(0,0,w,h);
    original=new Uint8Array(image.data);
  }
  function draw(g,step,phase,k,sample,isolated) {
    const pixels=image.data;
    const ink=tones[k??36];
    const weight=[1,1,1];
    if(isolated && k!==null) {
      // A single probe weights the display of the three full-frame records.
      const peak=Math.max(...sample.contributions.flat());
      for(let i=0;i<3;i++)weight[i]=Math.sqrt(sample.contributions[2-i][k]/peak);
    }
    const t=phase*1.16-.086;
    const beam=isolated ? 0 : smooth(-.025,.045,t)*(1-smooth(.838,.908,t));
    for(let i=0;i<count;i++) {
      const j=positions[i]*4,p=i*3;
      const target=channels[p+step]/255;
      const d=t-times[i]+.055*(target-.5);
      const q=isolated || phase>=.996 ? 1 : smooth(-.019,.078,d);
      const blue=channels[p]*weight[0]*(isolated||step>0?1:q);
      const green=channels[p+1]*weight[1]*(isolated||step>1?1:step===1?q:0);
      const red=channels[p+2]*weight[2]*(isolated||step===2?q:0);
      const flash=beam*(.22+.82*target)/(1+2800*d*d);
      const sparkle=flash*flash*105;
      pixels[j]=original[j]+.99*red+.09*blue+ink[0]*flash+sparkle;
      pixels[j+1]=original[j+1]+.87*green+.21*blue+ink[1]*flash+sparkle;
      pixels[j+2]=original[j+2]+1.03*blue+.05*green+ink[2]*flash+sparkle;
    }
    if(count)ctx.putImageData(image,0,0,left,top,right-left+1,bottom-top+1);
    g.drawImage(ctx.canvas,0,0);
    if(beam>0)brush(g,cam,t-.014,k,beam);
  }
  return {register,prepare,draw};
}

// Light converges into a broad, feathered footprint.
// Each ray ends on the actual curved film at the leading edge of the record.
function brush(g,cam,t,k,power) {
  const {onFilm,scale}=cam;
  const randomRay=random(213);
  const ink=hex(k), [x,y]=stroke(clamp(t/.86)*.86);
  const [cx,cy]=onFilm(x,y);
  const [ox,oy]=onFilm(.24,-.36,1.38);
  g.save();g.globalCompositeOperation='lighter';
  const haze=g.createLinearGradient(ox,oy,cx,cy);
  haze.addColorStop(0,ink+'00');haze.addColorStop(.69,ink+'70');
  haze.addColorStop(1,ink);
  g.strokeStyle=haze;
  for(let i=0;i<232;i++){
    const a=(randomRay()+randomRay()-1);
    const q=randomRay()*.048;
    const [u,v]=stroke(clamp((t-q)/.86)*.86);
    const [x1,y1]=onFilm(u+.028*(randomRay()-.5),v+a*.29);
    g.lineWidth=scale*(.00028+randomRay()**4*.0021);
    g.globalAlpha=power*(.027+.42*randomRay()**6);
    g.beginPath();g.moveTo(ox+.36*(x1-cx),oy+.25*(y1-cy));
    g.lineTo(x1,y1);g.stroke();
    if(i%5===0) {
      g.lineWidth=scale*.047;g.globalAlpha=power*.019;g.stroke();
    }
    spread(g,x1,y1,scale*.021,scale*.004,ink,power*.13,-.28);
  }
  spread(g,cx,cy,scale*.32,scale*.22,ink,power*.43,-.24);
  spread(g,cx,cy,scale*.13,scale*.079,ink,power*.69);
  spread(g,cx,cy,scale*.224,scale*.002,ink,power*.68);
  spread(g,cx,cy,scale*.060,scale*.014,'#fffcf4',power*.81);
  spread(g,cx,cy,scale*.021,scale*.006,'#ffffff',power);
  g.restore();
}
