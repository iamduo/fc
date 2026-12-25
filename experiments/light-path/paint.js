// Exposure travels across the sky, turns at the headland and comes back
// across the car. Calculations live in film coordinates so the marks stay
// attached to the curled surface when the viewer turns the camera.
const beamReach=t=>mix(-1.3,3,smooth(-.104,.039,t));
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

// Soft white in the highlights, with the exposure color strongest in
// the midtones. Each emulsion has its own optical-spread record.
const stockColors=[[53,146,255],[34,236,168],[255,80,47]];
function exposurePlate(cam) {
  const {w,h}=cam;
  const positions=new Uint32Array(w*h), times=new Float32Array(w*h);
  const values=new Uint8Array(w*h), sheets=new Uint8Array(w*h);
  let count=0, original, image, ctx;
  let left=w,top=h,right=0,bottom=0;
  function register(x,y,u,v,index,texture,layer) {
    left=Math.min(left,x);right=Math.max(right,x);
    top=Math.min(top,y);bottom=Math.max(bottom,y);
    positions[count]=y*w+x;
    sheets[count]=layer;
    // Sample a short vertical footprint at the oblique viewing angle.
    const stride=4*1152;
    const value=.5*texture[index]+.25*(texture[index-stride]+texture[index+stride]);
    values[count]=value;
    const cell=Math.imul((index>>>2)+layer*10691,0x9e3779b1);
    const grain=(Math.imul(cell^(cell>>>16),0x85ebca6b)>>>0)/4294967296;
    times[count]=textureTime(u-(layer-1)*.049,v,value/255,grain);
    count++;
  }
  function prepare(base) {
    ctx=base.getContext('2d');
    image=ctx.getImageData(0,0,w,h);
    original=new Uint8Array(image.data);
  }
  function draw(g,phase,k,sample) {
    const pixels=image.data;
    const weight=[1,1,1];
    if(k!==null) {
      const peak=Math.max(...sample.contributions.flat());
      for(let i=0;i<3;i++)weight[i]=Math.sqrt(sample.contributions[2-i][k]/peak);
    }
    const t=phase*1.23-.092;
    const beam=smooth(-.111,-.046,t)*(1-smooth(.865,.95,t));
    // A sheet stays blank until the incident bundle has reached it.
    const front=beamReach(t);
    for(let l=0;l<3;l++)weight[l]*=smooth(l,l+.15,front);
    for(let i=0;i<count;i++) {
      const j=positions[i]*4,layer=sheets[i],ink=stockColors[layer];
      const value=values[i]/255;
      const d=t-times[i]-.007*layer;
      const q=weight[layer]*(phase===1?1:smooth(-.027,.066,d));
      const flash=beam*weight[layer]*(.12+.98*value)/(1+2450*d*d);
      const tint=q*value*.87+flash*.72;
      const shine=q*value*value*value*value*128+flash*flash*88;
      pixels[j]=original[j]+ink[0]*tint+shine;
      pixels[j+1]=original[j+1]+ink[1]*tint+shine;
      pixels[j+2]=original[j+2]+ink[2]*tint+shine;
    }
    if(count)ctx.putImageData(image,0,0,left,top,right-left+1,bottom-top+1);
    g.drawImage(ctx.canvas,0,0);
    if(beam>0)projectLight(g,cam,t,k,sample,beam);
  }
  return {register,prepare,draw};
}

// All 81 bands meet the three records in order. Each shaft runs between
// two projected intersections, so even a rotated view keeps the light on
// its own track. Absorption along the shaft is exaggerated for visibility.
function projectLight(g,cam,t,k,sample,beam) {
  const {onFilm,scale}=cam;
  const pathsAtPoint=paths(sample,false);
  const reach=beamReach(t);
  const focus=k!==null;
  const [u,v]=stroke(clamp((t-.018)/.86)*.86);
  const profile=(n,c,r)=>Math.exp(-(((n-c)/r)**2));
  g.save();
  g.globalCompositeOperation='lighter';
  for(let l=2;l>=0;l--){
    const extent=clamp(l===0?(reach+1.3)/1.3:reach-l+1);
    if(!extent)continue;
    for(let n=0;n<81;n++) {
      const seed=random(874+3907*n);
      const band=focus?k:n;
      const {energy,scatter}=pathsAtPoint[band];
      const prior=focus ? .064 : .116+1.14*profile(n,15,6)+.88*profile(n,31,6)+1.19*profile(n,50,7);
      const residual=focus || l===0 ? 1 :
        l===1 ? .026+.974*smooth(16,31,n) : .006+.994*smooth(33,50,n);
      const brightness=Math.sqrt(energy[l])*prior*beam*residual*(focus?1.8:[1.45,1.92,3.35][l]);
      const response=Math.sqrt(scatter[l])*prior*beam*residual;
      // Reuse the same coordinates on every sheet for this wavelength.
      const x=u+(focus ? (n-40)*.00065+.066*(2*clamp((k-16)/36)-1) : (n-33)*.0043);
      const y=v+.169*(seed()-.5);
      const [xb,yb]=onFilm(x,y,l);
      const [xa,ya]=onFilm(x+(l===0 ? .242 : 0),y,l===0?-1.8:l-1);
      const px=mix(xa,xb,extent),py=mix(ya,yb,extent);
      const beamColor=hex(band);
      const gradient=g.createLinearGradient(xa,ya,px,py);
      gradient.addColorStop(0,beamColor+(l===0?'00':'67'));
      gradient.addColorStop(.38,beamColor+'44');
      gradient.addColorStop(.71,beamColor+'6a');
      gradient.addColorStop(1,beamColor);
      g.strokeStyle=gradient;
      g.beginPath();g.moveTo(xa,ya);g.lineTo(px,py);
      for(const [width,alpha] of [[.162,.0052],[.055,.022],[.008,.24],[.00035+seed()*.0014,.58]]) {
        // Skip sub-byte strokes. WebKit can draw these gradient strokes
        // as opaque white under additive blending.
        if(brightness*alpha<.002)continue;
        g.lineWidth=scale*width;g.globalAlpha=clamp(brightness*alpha);g.stroke();
      }
      if(extent<1) {
        spread(g,px,py,scale*.068,scale*.041,beamColor,brightness*.19);
        continue;
      }
      spread(g,xb,yb,scale*.24,scale*.126,beamColor,response*.068);
      spread(g,xb,yb,scale*.26,scale*.006,beamColor,response*.081,-.16);
      spread(g,xb,yb,scale*.048,scale*.022,beamColor,response*.35,-.15);
      spread(g,xb,yb,scale*.016,scale*.006,'#fffaff',response*.83,-.18);
      for(let j=0;j<11;j++) {
        const xx=xb+(seed()-.5)*scale*.17,yy=yb+(seed()-.5)*scale*.07;
        g.fillStyle=beamColor;g.globalAlpha=clamp(seed()*response);
        const d=scale*(.0007+seed()**3*.0038);
        g.fillRect(xx,yy,d,d*.72);
      }
    }
  }
  g.restore();
}
