// Orthographic microscope. X and Z span the habit plane, Y is its normal.
const mix=(a,b,t)=>a+(b-a)*t;
const clamp=v=>Math.min(1,Math.max(0,v));
const smooth=(a,b,t)=>{
  const f=clamp((t-a)/(b-a));
  return f*f*(3-2*f);
};
function surface(w,h) {
  const c=document.createElement('canvas');
  c.width=Math.max(1,Math.round(w));c.height=Math.max(1,Math.round(h));
  return c.getContext('2d');
}
function random(seed) {
  return ()=>{
    seed=(1664525*seed+1013904223)>>>0;
    return seed/4294967296;
  };
}

function microscope(w,h,layer,angle,close) {
  const portrait=clamp((1.42-w/h)/.87);
  const tilt=(close ? .35 : [.50,.43,.53][layer])+.15*portrait+angle[1];
  const azimuth=(close ? .35 : [.18,-.26,.41][layer])+angle[0];
  const sin=Math.sin(tilt), cos=Math.cos(tilt);
  const ax=Math.sin(azimuth), az=Math.cos(azimuth);
  const roll=(close ? -.133 : [-.135,.083,-.073][layer]);
  const cr=Math.cos(roll),sr=Math.sin(roll);
  const cx=w*(.515-portrait*.015);
  const cy=h*((close ? .54 : .41)-.027*portrait);
  const scale=close ? Math.min(w*.209,h*.27) : Math.min(w*(.334+portrait*.112),h*.576);
  function project(x,y,z) {
    const u=az*x-ax*z, d=ax*x+az*z, v=sin*d-cos*y;
    return [cx+scale*(cr*u-sr*v),cy+scale*(sr*u+cr*v),cos*d+sin*y];
  }
  return {w,h,layer,portrait,sin,cos,ax,az,cr,sr,cx,cy,scale,project};
}

// A plate cut by six growth planes. Extra bands of bevels approximate
// the rounded corners where each flank meets its two broad faces.
const outline=[[-.99,-.06],[-.53,-.77],[.54,-.79],[1,.02],[.5,.8],[-.55,.77]];
const sides=outline.map(([x,z],i)=>{
  const [u,v]=outline[(i+1)%outline.length];
  const s=Math.hypot(u-x,v-z),a=(v-z)/s,b=(x-u)/s;
  return {a,b,d:a*x+b*z};
});

const terrain=(()=>{
  const r=random(1729);
  const tex=new Float32Array(512*512);
  for(let size=8;size<=512;size*=2) {
    const field=Float32Array.from({length:size*size},()=>r()-.5);
    for(let y=0;y<512;y++){
      const q=y*size/512, iy=Math.floor(q), fy=smooth(iy,iy+1,q);
      const a=iy*size,b=(iy+1)%size*size;
      for(let x=0;x<512;x++){
        const p=x*size/512,ix=Math.floor(p),fx=smooth(ix,ix+1,p);
        const j=(ix+1)%size;
        tex[y*512+x]+=Math.sqrt(8/size)*mix(mix(field[a+ix],field[a+j],fx),
          mix(field[b+ix],field[b+j],fx),fy);
      }
    }
  }
  return tex;
})();
function noise(x,y) {
  return terrain[((y&511)<<9)+(x&511)];
}
const lobe=v=>1/(1+v*v);

function tabular(cam,quick) {
  const {w,h,cx,cy,sin,cos,ax,az,scale,cr,sr}=cam;
  const g=surface(w,h), img=g.createImageData(w,h), pixels=img.data;
  const dx=ax*cos/sin,dz=az*cos/sin;
  const walls=sides.map(({a,b,d})=>[a,b,d,a*dx+b*dz]);
  const rng=random(196);
  // Clip each ray to the front and rear faces and the lateral facets.
  const yMin=Math.max(0,Math.floor(cy-scale*(sin+.24)));
  const yMax=Math.min(h,Math.ceil(cy+scale*(sin+.37)));
  const xMin=Math.max(0,Math.floor(cx-scale*1.06));
  const xMax=Math.min(w,Math.ceil(cx+scale*1.06));
  for(let j=yMin;j<yMax;j++) {
    const sy=(j-cy)/scale;
    for(let i=xMin;i<xMax;i++) {
      const sx=(i-cx)/scale,u=cr*sx+sr*sy,v=(cr*sy-sr*sx)/sin;
      const x=u*az+v*ax,z=v*az-u*ax;
      let top=0, bottom=-.145, side=-1, rear=-1, edge=5, near=0;
      for(let k=0;k<6;k++){
        const m=walls[k],dist=m[2]-m[0]*x-m[1]*z;
        const hit=dist/m[3];
        if(m[3]>0 && hit<top){top=hit;side=k;}
        if(m[3]<0 && hit>bottom){bottom=hit;rear=k;}
        if(dist<edge){edge=dist;near=k;}
      }
      if(top<bottom || top<-.145 || bottom>0) continue;
      const X=x+dx*top,Z=z+dz*top;
      const a=(X*559+1100)|0,b=(Z*559+1400)|0;
      const coarse=noise(a>>2,b>>2),fine=noise(a,b);
      const rough=noise(a*4,b*4);
      const speck=rng()-.5;
      const veil=clamp((top-bottom)/.145);
      const wall=side!==-1, facet=wall?side:near;
      const grain=(coarse*.8+fine*.16+rough*.04);
      const tilt=walls[facet][3]*sin;
      const rim=wall?Math.min(-top,.145+top):edge;
      const corner=lobe((rim-.004+fine*.0007)*530);
      const lip=lobe((rim-.012+coarse*.001)*340);
      // Reflections of long studio lights, internal steps and growth islands.
      const env=X+.31*Z+.64*ax+grain*.033;
      const sky=lobe(3.8*(env+.47));
      const key=lobe(18*(env+.58)), fill=lobe(8.6*(env-.68));
      const vein=.012*grain+.00095*fine;
      const plane=edge+vein;
      const terrace=lobe((plane-.040)*700)+.54*lobe((plane-.071)*860)+
        .32*lobe((plane-.098)*1130)+.24*lobe((plane-.129)*1080);
      let warm,cold,white;
      if(!wall){
        const strata=.5+.5*Math.sin(322*plane+2.4*grain);
        const ledge=(.31+.69*strata)*Math.exp(-edge*15);
        const satin=lobe(29*(env+.27+Z*.06));
        const refl=.28+.76*sky+key*.46;
        white=17+47*refl+31*key+15*satin+11*grain+3*fine+4*rough;
        cold=(26+24*sky+37*key+27*ledge)*(.85+.21*grain);
        warm=(16+68*fill+16*terrace)*(.8+.3*grain);
        white+=refl*(76*ledge+126*terrace+35*lobe(plane*13));
        if(rear!==-1) {
          const bounce=lobe(24*(veil-.65));
          white+=bounce*56+20*(1-veil);
          warm+=19+33*(1-veil);
          cold*=.66;
        }
        // Fine regular inclusions suggest the ordered interior without
        // pretending that atomic positions are visible on this scale.
        if(!quick) {
          const row=Math.floor(Z*71);
          const px=(X*62+80+(row&1)*.5)%1-.5, pz=(Z*71+80)%1-.5;
          const dots=clamp(1-5*(px*px+pz*pz));
          white+=dots*(4+23*lobe((X-.36)*3)*lobe((Z-.2)*3));
        }
      } else {
        const t=-top/.145;
        const seam=lobe(144*(t-.27+fine*.017))+.65*lobe(154*(t-.72+fine*.013));
        const rib=.5+.5*Math.sin(t*132+2*grain);
        const window=lobe(14*(env+.4))+.8*lobe(17*(env-.13));
        const glaze=.06+.68*(1-tilt)**2+.3*window+.13*sky;
        white=3+glaze*(55+53*rib+103*seam+39*grain)+6*rough;
        warm=11+45*window+28*seam+9*rib+32*fill;
        cold=4+25*sky+25*key;
      }
      const glaze=corner*(133+96*key)+lip*(40+85*fill);
      white+=glaze+speck*8;
      const sparkle=clamp((speck-.48)*48);
      white+=sparkle*sparkle*(32+92*sky);
      const r=4*(j*w+i);
      pixels[r]=white+.99*warm+.28*cold;
      pixels[r+1]=white+.72*warm+.76*cold;
      pixels[r+2]=white+.31*warm+cold;
      pixels[r+3]=Math.round(255*(.84+.16*clamp(veil*7)));
    }
  }
  g.putImageData(img,0,0);
  return g.canvas;
}

// Sample a studio environment on each sphere normal. Reuse the shaded
// spheres at different depths in the cutaway. These colors identify species.
function spheres() {
  const sprites=[];
  const paints=[[62,126,175],[202,110,33],[241,239,229],[90,78,65]];
  const r=random(301);
  for(let type=0;type<4;type++) {
    const p=paints[type],g=surface(256,256),image=g.createImageData(256,256);
    for(let j=0;j<256;j++) for(let i=0;i<256;i++){
      const x=(i-127.5)/125,y=(j-127.5)/125,d=x*x+y*y;
      if(d>1)continue;
      const z=Math.sqrt(1-d),a=2*x*z,b=2*y*z;
      const broad=lobe((b+.7)*3)*clamp(1.1-a)*.6;
      const box=lobe((a+.53)*2.9)*lobe((b+.74)*14)*smooth(.56,.89,z);
      const rim=lobe((z-.25)*18)*(.92-.39*y);
      const glint=lobe((a-.83)*15)*lobe((b+.23)*3.9)*smooth(.4,.74,z);
      const soft=lobe((b-.79)*10);
      const point=lobe((a-.42)*26)*lobe((b+.36)*31)*smooth(.7,.95,z);
      const fine=(r()-.5)*9;
      const shade=clamp(.9-.66*y);
      // Peripheral reflections of neighboring spheres in the polished surface.
      const ring=(Math.atan2(b,a)+Math.PI)*1.59;
      const row=ring%1-.5, ds=(z-.51)*3.2;
      const arc=row*row+ds*ds;
      const contact=lobe((arc-.20)*21)*clamp(.74-.64*y);
      const occlusion=.87+.13*smooth(.1,.34,arc);
      const shell=type===2 ? .09+.70*broad+soft*.33+.42*rim+.12*contact :
        (.1+.29*z+.33*rim+.51*broad+soft*.2+.16*contact)*shade;
      const shine=type===2 ? 1.33 : .91;
      const light=shine*(369*box+182*glint+89*rim+90*(1-z)**3+279*point)+fine;
      const k=4*(j*256+i),face=occlusion*shell;
      image.data[k]=p[0]*face+light+36*soft+17*contact;
      image.data[k+1]=p[1]*face+light+12*contact;
      image.data[k+2]=p[2]*face+light*1.14+17*broad+25*rim;
      image.data[k+3]=255*clamp(72*(1-d));
    }
    g.putImageData(image,0,0);
    sprites.push(g.canvas);
  }
  return sprites;
}
const beads=spheres();
function bead(g,p,r,type) {
  g.drawImage(beads[type],p[0]-r,p[1]-r,2*r,2*r);
}

function backdrop(cam,photo,close) {
  const {w,h,layer}=cam;
  const g=surface(w,h),factor=Math.max(w/photo.width,h/photo.height);
  const iw=factor*photo.width,ih=factor*photo.height;
  g.fillStyle='#02060a';g.fillRect(0,0,w,h);
  g.globalAlpha=close ? .18 : .76;
  if(layer===1) {g.translate(w,0);g.scale(-1,1);}
  g.drawImage(photo,(w-iw)*.5,(h-ih)*.5,iw,ih);
  g.setTransform(1,0,0,1,0,0);
  g.globalAlpha=1;
  const shade=g.createLinearGradient(0,0,0,h);
  shade.addColorStop(0,'#020405b0');
  shade.addColorStop(.28,'#04111400');
  shade.addColorStop(.67,'#03060b21');
  shade.addColorStop(1,'#030508e0');
  g.fillStyle=shade;g.fillRect(0,0,w,h);
  return g;
}

// Schematic rock-salt arrangement. The larger amber spheres are bromide,
// the smaller cool spheres silver ions. Leave a step at the trapping site.
function lattice(cam,g) {
  const {w,h,scale,project}=cam;
  const sites=[];
  const r=random(293);
  for(let y=-3;y<=0;y++) for(let z=-7;z<=7;z++) for(let x=-10;x<=10;x++) {
    if(y===0 && x*x+z*z<1.5)continue;
    const p=project(x*.83,y*.83,z*.83);
    if(p[0]<-scale || p[1]<-scale || p[0]>w+scale || p[1]>h+scale)continue;
    const type=(x+z+y)&1;
    sites.push({p,type,y,radius:scale*(type ? .493 : .359)});
  }
  sites.sort((a,b)=>a.p[2]-b.p[2]);
  for(const {p,type,y,radius} of sites) {
    const q=Math.abs(p[2]);
    bead(g,p,radius,type);
    const shade=clamp(.16+.48*smooth(.3,4,q)-.14*y+.05*r());
    g.fillStyle='rgba(4,9,15,'+shade+')';
    g.beginPath();g.arc(p[0],p[1],radius*.985,0,Math.PI*2);g.fill();
  }
  // Defocus the distant rows as a continuous surface. The nearest lattice
  // sites stay crisp and the silver cluster is drawn on top at full resolution.
  for(const [blur,inner,outer] of [[5,.45,1.85],[14,1.1,2.8],[28,1.7,3.9]]) {
    const low=surface(w/blur,h/blur);
    low.imageSmoothingQuality='high';
    low.drawImage(g.canvas,0,0,low.canvas.width,low.canvas.height);
    const soft=surface(w,h);
    soft.drawImage(low.canvas,0,0,w,h);
    soft.globalCompositeOperation='destination-in';
    soft.save();soft.translate(cam.cx,cam.cy-.24*scale);soft.scale(1,.66);
    const mask=soft.createRadialGradient(0,0,inner*scale,0,0,outer*scale);
    mask.addColorStop(0,'#0000');mask.addColorStop(.88,'#000');
    soft.fillStyle=mask;
    soft.fillRect(-w,-2*h,2*w,4*h);
    soft.restore();
    g.drawImage(soft.canvas,0,0);
    // Release the large intermediate stores before rotating on iPad.
    low.canvas.width=soft.canvas.width=1;
  }
  const shade=g.createRadialGradient(cam.cx,cam.cy,scale*.24,cam.cx,cam.cy,scale*2.94);
  shade.addColorStop(0,'#02071451');
  shade.addColorStop(.59,'#02070d45');
  shade.addColorStop(1,'#01060ba0');
  g.fillStyle=shade;g.fillRect(0,0,w,h);
}
