// Distances are in 8-perforation pitches. Cast a camera ray through each
// pixel onto the curled support z = height + bend*x*x. Light rays and film
// holes share these coordinates, including after a change of aspect ratio.
const clamp = a=>Math.max(0,Math.min(1,a));
const mix = (a,b,u)=>a+(b-a)*u;
const smooth = (a,b,t)=>{
  const x=clamp((t-a)/(b-a));
  return x*x*(3-2*x);
};
function surface(width,height) {
  const c=document.createElement('canvas');
  c.width=width; c.height=height;
  return c.getContext('2d');
}
function random(seed) {
  return ()=>{
    seed=(Math.imul(1664525,seed)+1013904223)>>>0;
    return seed/4294967296;
  };
}

function camera(w,h,shot,angle,windowY) {
  const portrait=clamp((1.5-w/h)/.87);
  // Three fixed camera positions, with a user-controlled orbit around each.
  // The emulsion view separates the sheets along the direction of the light.
  const split=shot===1;
  const azimuth=[-.105,.03,.195][shot]+angle[0];
  const elevation=split ? .431+.137*portrait+.65*angle[1] : [.121,0,.435][shot]+.04*portrait+angle[1];
  const D=split?10:3.6, sin=Math.sin(elevation), cos=Math.cos(elevation);
  const ax=Math.sin(azimuth), ay=Math.cos(azimuth);
  const yaw=split ? .108 : .29, ca=Math.cos(yaw), sa=Math.sin(yaw);
  const roll=split ? -.127+.094*portrait : [-.078,0,-.047][shot]-.019*portrait, cr=Math.cos(roll), sr=Math.sin(roll);
  const bend=split ? .093 : .127;
  const shift=split ? .385-.306*portrait : 0;
  const gap=split ? (.978*sin+.029)/cos : .162+portrait*.052;
  let scale=split ? Math.min(w*(.53+.32*portrait),h*(.253-.062*portrait)/sin) :
    Math.min(w*(.69+portrait*.42),h*1.145)/(1+Math.max(0,elevation-.19)*.76);
  const cx=(split ? .50 : .52)*w;
  let cy=split ? (.45-.025*portrait)*h : (.416-.035*portrait)*h;
  const layers=[gap,0,-gap,-gap-(split ? .013 : .026)];
  function project(x,y,z) {
    z+=bend*x*x;
    const depth=x*ax+y*ay;
    x=x*ay-y*ax;
    const k=scale*D/(D-depth*cos-z*sin), v=depth*sin-z*cos;
    return [cx+(cr*x-sr*v)*k, cy+(sr*x+cr*v)*k];
  }
  // The strip banks away from the viewer. All rays cross near the front rail.
  function hit(q,t) {
    const x=(q-.5)*(.72-.03*portrait)-.014+(.51-.37*portrait)*t;
    const y=(.206-sa*x)/ca+.093*t;
    return project(x,y,layers[0]-t);
  }
  function onFilm(u,v,layer) {
    u=(u-.5)*.948;v=(v-.5)*.632;
    return project(u*ca+v*sa+(layer-1)*shift,v*ca-u*sa,(1-layer)*gap);
  }
  // A wrapped footer leaves less room than the landscape composition.
  // Fit the projected rails between that footer and the wordmark.
  if(split && windowY) {
    const [top,bottom]=windowY;
    const upper=Math.min(...[0,.5,1].map(u=>onFilm(u,-.226,0)[1]))-cy;
    const lower=Math.max(...[0,.5,1].map(u=>onFilm(u,1.226,2)[1]))-cy;
    const fit=Math.min(1,(bottom-top)/(lower-upper));
    scale*=fit;
    cy=(bottom+top-fit*(upper+lower))/2;
  }
  return {split,shift,onFilm,w,h,D,sin,cos,ax,ay,ca,sa,cr,sr,bend,scale,cx,cy,layers,portrait,hit};
}

function maps(images) {
  const W=1152,H=1056;
  function texture(image,layer,code) {
    const g=surface(W,H);
    g.fillStyle='#151515';g.fillRect(0,0,W,H);
    const sourceH=Math.floor(image.height/3);
    g.drawImage(image,0,layer*sourceH,image.width,sourceH,30,164,1092,728);
    g.font='600 35px Menlo,monospace';
    g.fillStyle='#e8e8e8';
    // Five strokes on the edge, aligned with the film's stock name.
    g.save();g.translate(31,7);g.scale(1.48,1.48);
    g.strokeStyle=g.fillStyle;
    g.lineWidth=3;g.lineCap='round';
    for(let i=0;i<5;i++){
      g.beginPath();g.moveTo(6*i,25);g.lineTo(14+3.2*i,2+i*4.4);g.stroke();
    }
    g.restore();
    g.fillText('FILM COMPUTER  400',94,39);
    g.fillText(code,753,39);
    g.fillText('12',1024,40);
    g.fillText('▶',1080,34);
    g.fillText('12 A',42,1041);
    g.fillText('135   36',384,1041);
    g.fillText(code,700,1041);
    g.fillText('◀  400',969,1041);
    g.font='600 22px Menlo,monospace';
    const rand=random(8);
    for(let i=0;i<126;i++) {
      g.fillRect(290+i*4,121,1+rand()*2,24);
      g.fillRect(109+i*2,909,.65+rand()*1.6,20);
    }
    g.fillText('12',970,932);
    return g.getImageData(0,0,W,H).data;
  }
  return [images.records,images.dyes].map((photo,dye)=>[0,1,2].map(i=>
    texture(photo,i,(dye?['YELLOW','MAGENTA','CYAN']:['BLUE','GREEN','RED'])[i])));
}

// Static surface radiance. Sample each emulsion's own recorded image, the
// shadow in the perforation wall and the thin specular return from the edges.
function photograph(cam,textures,negative,exposure) {
  const {w,h,D,sin,cos,ax,ay,ca,sa,cr,sr,bend,scale,cx,cy,layers}=cam;
  const result=surface(w,h), out=result.createImageData(w,h), pixels=out.data;
  const dyes=[[251,181,49],[241,48,113],[47,192,221],[242,94,22]];
  const records=[[58,136,253],[26,185,133],[239,70,37],[239,138,64]];
  const inks=negative?dyes:records;
  const glazes=[[78,159,255],[53,212,171],[255,97,53],[206,117,62]];
  const rng=random(46912);
  for(let j=0;j<h;j++) {
    const sy=(j-cy)/scale;
    for(let i=0;i<w;i++) {
      const sx=(i-cx)/scale, x0=cr*sx+sr*sy, y0=-sr*sx+cr*sy;
      const dx=x0*ay+(y0*sin-D*cos)*ax, dy=(y0*sin-D*cos)*ay-x0*ax;
      const mid=x0*ay+y0*sin*ax;
      const a=bend*dx*dx, b=D*sin+y0*cos+2*bend*mid*dx;
      const spot=1/(1+4*sx*sx+9*sy*sy);
      const ambient=17*spot*spot+1.6;
      let red=ambient*.83, green=ambient*.90, blue=ambient*1.14;
      let record=-1, filmX, filmY, texel;
      for(let l=3;l>=0;l--) {
        const c=layers[l]+y0*cos+bend*mid*mid;
        const delta=b*b-4*a*c;
        if (delta<=0) continue;
        const p=1-2*c/(b+Math.sqrt(delta));
        if (!(p>.54 && p<1.52)) continue;
        const x=D*cos*ax+p*dx, y=D*cos*ay+p*dy;
        const local=x-(Math.min(l,2)-1)*cam.shift;
        const u=local*ca-y*sa, v=local*sa+y*ca;
        const d=.45833-Math.abs(v);
        const thickness=l===3?.009:.0035;
        const slope=dx*sa+dy*ca;
        const thick=-slope*thickness/Math.sqrt(delta);
        if (d < -thick || (d<0 && v<0)) continue;
        const ink=cam.split?glazes[l]:inks[l], f=u+.5-Math.floor(u+.5);
        let wall=false, bevel=0;
        if(d>=.035 && d<.115) {
          // Rounded rectangular perforations. Shade the far cut wall separately.
          const du=Math.abs(f%.125-.0625)-.030;
          const dv=Math.abs(d-.074)-.018;
          const sdf=Math.hypot(Math.max(0,du),Math.max(0,dv))+Math.min(0,Math.max(du,dv))-.006;
          if(sdf<0) {
            const endU=Math.abs((f+(dx*ca-dy*sa)*thickness/Math.sqrt(delta))%.125-.0625)-.030;
            const endV=Math.abs(.38433-Math.abs(v-thick))-.018;
            if(Math.hypot(Math.max(0,endU),Math.max(0,endV))+Math.min(0,Math.max(endU,endV))<.006) continue;
            wall=true;
          }
          bevel=clamp(1-Math.abs(sdf)*375);
        }
        const mottle=(rng()+rng()-1);
        const rail=d<.142;
        const rim=clamp(1-Math.abs(d)*(d<0?125:290));
        const divider=clamp(1-Math.abs(d-.142)*300);
        const glint=1/(1+(x+.29-.04*l+.44*ax)**2*21)+.57/(1+(x-.44+.2*ax)**2*65);
        const strip=1/(1+(x-.16*y+.21+.35*ax)**2*160);
        const spec=(.1+.9*glint)*(.42+.58*spot);
        const coat=2.2*spec+.14;
        const index=4*(Math.floor(f*1152)+1152*Math.floor(clamp(.5+v*1.09)*1055));
        const tex=l===3?0:textures[l][index]/255;
        let tint=.10, white=0, opacity=.92;
        if(l===3) {
          tint=(.16+.23*spec)*(.95+mottle*.12);
          white=13*spec;
        } else if(rail) {
          tint=(.046+.081*glint+.07*strip)*coat;
          white=6*glint+16*strip;
          if(tex>.11) {tint+=tex*.31;white+=tex*(cam.split?165:105);}
        } else {
          const value=negative ? .61-.56*tex : .103+.041*strip;
          tint=(.05+value*.74)*(.27+.91*spec);
          white=(value*.34+.10)*54*spec+20*strip;
          opacity=.87;
        }
        // The nearest surface owns the pixel. Subsequent rails and the
        // opaque edges hide images on lower sheets when the camera turns.
        record=-1;
        if(cam.split && l<3 && !rail){
          opacity=.97;
          tint=.025+.065*spec;
          white=1+6*spec;
          if(Math.abs(u)<.474) {
            record=l;
            filmX=u/.948+.5;filmY=v/.632+.5;texel=index;
          }
        }
        if(d<0 || wall){
          tint=(wall ? .24 : .36)*coat;
          white=spec*21+strip*68;
          if (d<-.009) {tint*=.5;white*=.47;}
          opacity=.98;
        }
        const rimLight=(bevel*.62+rim*1.01+divider*.21)*coat;
        const reflection=(x+.125*ax-y*.18+.28);
        white+=32/(1+reflection*reflection*650)+18/(1+(reflection-.71)**2*760);
        tint+=rimLight*.27;
        white+=rimLight*(92+45*strip)+mottle*(rail?10:16);
        const attenuation=clamp((1.015-Math.abs(x))*1.30);
        if(cam.split){
          // The polished gelatin picks up a long, curved soft-box reflection.
          const gleam=local-.18*y+.28-.108*l+.42*ax;
          const soft=1/(1+gleam*gleam*57);
          const edge=1/(1+(gleam+.083)**2*1300);
          tint+=.104*soft+.051*edge;
          white+=(rail ? 7 : 3)*soft+8*edge;
          if(rail){
            white+=mottle*5+rim*(17+88*soft)+bevel*(18+60*edge);
            tint+=.04+.122*strip;
          }
        }
        const light=cam.split ? opacity*clamp(1.32-.96*Math.abs(local))*(rail?1.08:.73) :
          attenuation*opacity;
        red=red*(1-opacity)+light*(ink[0]*tint+white);
        green=green*(1-opacity)+light*(ink[1]*tint+white*.99);
        blue=blue*(1-opacity)+light*(ink[2]*tint+white*.97);
      }
      if(record>=0)exposure.register(i,j,filmX,filmY,texel,textures[record],record);
      const k=4*(j*w+i);
      const grain=(rng()-.5)*3;
      pixels[k]=red+grain;pixels[k+1]=green+grain;pixels[k+2]=blue+grain;pixels[k+3]=255;
    }
  }
  result.putImageData(out,0,0);
  // A shallow field leaves the central contact area in focus.
  const soft=surface(Math.round(w/4),Math.round(h/4));
  soft.drawImage(result.canvas,0,0,soft.canvas.width,soft.canvas.height);
  const fade=soft.createRadialGradient(w*.098,h*.09,w*.035,w*.098,h*.09,w*.119);
  fade.addColorStop(0,'#0000');fade.addColorStop(.4,'#0006');fade.addColorStop(1,'#000');
  soft.globalCompositeOperation='destination-in';
  soft.fillStyle=fade;soft.fillRect(0,0,w,h);
  if(cam.split)result.globalAlpha=.26;
  result.drawImage(soft.canvas,0,0,w,h);
  result.globalAlpha=1;
  if(cam.split) {
    // Scatter the bevel highlights into the adjacent air and soften distant rails.
    const bloom=surface(Math.round(w/15),Math.round(h/15));
    bloom.drawImage(result.canvas,0,0,bloom.canvas.width,bloom.canvas.height);
    result.globalAlpha=.45;
    result.globalCompositeOperation='lighter';
    result.drawImage(bloom.canvas,0,0,w,h);
    result.globalCompositeOperation='source-over';
    result.globalAlpha=1;
  }
  return result.canvas;
}
