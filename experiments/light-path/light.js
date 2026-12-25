// A slit spreads the 81 samples laterally so the eye can follow them.
// Violet and far red are lifted into display gamut for legibility.
const pigments=[
  [380,81,36,245],[412,105,49,255],[448,48,93,255],[478,12,172,255],
  [499,5,245,216],[527,35,245,103],[551,176,245,27],[574,255,215,30],
  [594,255,130,20],[618,255,50,14],[652,255,20,12],[700,173,8,22],[780,75,5,11]
];
const tones=model.wave.map(n=>{
  const i=Math.max(1,pigments.findIndex(p=>p[0]>=n)), a=pigments[i-1], b=pigments[i];
  return a.slice(1).map((v,k)=>Math.round(mix(v,b[k+1],(n-a[0])/(b[0]-a[0]))));
});
function color(k,a=1) {return 'rgba('+tones[k].join(',')+','+clamp(a)+')';}

function paths(sample,negative) {
  const peak=Math.max(...sample.power);
  const maximum=Math.max(...sample.contributions.flat());
  const lampPeak=Math.max(...model.lamp);
  return model.wave.map((nm,i)=>{
    let intensity=negative ? model.lamp[i]/lampPeak : sample.power[i]/peak;
    const energy=[intensity], scatter=[];
    for(let l=0;l<4;l++){
      if (negative) {
        // The colorant spectra are relative to the base. Preserve the product.
        const out=intensity*(l<3?sample.layers[l][i]:model.base[i]);
        scatter.push(Math.max(0,intensity-out));
        intensity=out;
      } else {
        // Sensitivities specify registered exposure, not transmittance. Fade
        // the path schematically as each emulsion records its share.
        const signal=l===3 ? 0 : sample.contributions[2-l][i]/maximum;
        scatter.push(signal);
        if (l===3) intensity=0;
        else intensity*=1-.925*Math.sqrt(signal);
      }
      energy.push(intensity);
    }
    return {energy,scatter};
  });
}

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

// Project four crossings along each shaft. Bloom softens the thin slit edges
// without blurring the shadows and perforations of the support underneath.
function lightField(cam,source,negative,focus=null) {
  const {w,h,layers,hit,scale}=cam;
  const g=surface(w,h), rng=random(817);
  const stops=[-1.4,...layers.map(z=>layers[0]-z),1.45];
  const projected=source.map((band,k)=>stops.map(t=>hit(k/80,t)));
  const gaussian=(x,s)=>Math.exp(-.5*(x/s)**2);
  const weights=source.map((_,k)=>focus===null ?
    .23+.86*gaussian(k-14,3.2)+.69*gaussian(k-30,3.6)+1.32*gaussian(k-51,4.6)
      +.3*gaussian(k-37,1.9)+.32*gaussian(k-6,1) :
    gaussian(k-focus,.84));
  g.globalCompositeOperation='lighter';
  for(let n=4;n>=0;n--) {
    for(let k=0;k<=80;k++){
      const weight=weights[k];
      if (weight<.0001) continue;
      const band=source[focus??k];
      const power=band.energy[n];
      const beam=weight*Math.pow(power,negative ? .45 : .58)*(focus===null ? .92 : 1.79);
      if (beam===0) continue;
      const [x,y]=projected[k][n], [x2,y2]=projected[k][n+1];
      const [u,v]=hit((k+.5)/80,stops[n]), [u2,v2]=hit((k+.5)/80,stops[n+1]);
      function ribbon(offset,width,strength) {
        const gain=strength*beam;
        const paint=g.createLinearGradient(x,y,x2,y2);
        const fade=n===0?[0,.05,.22,.97]:n===4?[.98,.02,0,0]:[.13,.24,.87,1];
        fade.forEach((s,j)=>paint.addColorStop(j/3,color(k,gain*s)));
        g.fillStyle=paint;
        g.beginPath();
        for(const s of [offset-width,offset+width]) g.lineTo(x+(u-x)*s,y+(v-y)*s);
        for(const s of [offset+width,offset-width]) g.lineTo(x2+(u2-x2)*s,y2+(v2-y2)*s);
        g.closePath();g.fill();
      }
      ribbon(0,1.12,.41);
      ribbon(0,6.6,.034);
      ribbon(.3-rng(),.03+rng()*.15,.23+rng()*.32);
      ribbon(rng(),.027,.87);
      if(n===0)continue;
      const response=band.scatter[n-1];
      const light=weight*(.08*Math.sqrt(band.energy[n-1])+1.31*Math.sqrt(response));
      const angle=Math.atan2(v-y,u-x);
      spread(g,x,y,scale*.074,scale*.050,hex(k),light*.14,angle);
      spread(g,x,y,scale*.218,scale*.0026,hex(k),light*.07);
      spread(g,x,y,scale*.034,scale*.019,hex(k),light*.16,angle);
      spread(g,x,y,scale*.019,scale*.0045,hex(k),light*.89,angle);
      spread(g,x,y,scale*.009,scale*.0018,'#fff4dc',light*.75,angle);
      spread(g,x,y,scale*.092,scale*.0011,hex(k),light*.10,angle);
      for(let j=0;j<20;j++){
        const xx=x+(rng()-.5)*scale*.045, yy=y+(rng()-.5)*scale*.022;
        g.fillStyle=color(k,rng()*light*.9);
        const d=scale*(.00035+.0028*rng()**3);
        g.fillRect(xx,yy,d,d*.66);
      }
    }
  }
  // The top surface also receives the incident light when no ray exits.
  for(let k=0;k<=80;k++) {
    const a=weights[k]*Math.sqrt(source[focus??k].energy[0]);
    const [x,y]=projected[k][1];
    spread(g,x,y,scale*.041,scale*.009,hex(k),a*.08,-.16);
  }
  g.globalCompositeOperation='source-over';
  return g.canvas;
}

function scatter(g,field,alpha) {
  const w=field.width,h=field.height;
  for (const scale of [24,9]) {
    const soft=surface(Math.max(1,Math.round(w/scale)),Math.max(1,Math.round(h/scale)));
    soft.imageSmoothingQuality='high';
    soft.drawImage(field,0,0,soft.canvas.width,soft.canvas.height);
    g.globalAlpha=alpha*(scale===24 ? .60 : .35);
    g.drawImage(soft.canvas,0,0,w,h);
  }
  g.globalAlpha=alpha;
  g.drawImage(field,0,0);
}

// Animate an illuminated section of the actual ray bundle. Travel time and
// spacing are exaggerated, with the steady beam underneath for orientation.
function passage(g,cam,source,k,travel,amount) {
  if(amount<=.001) return;
  const {hit,scale,layers}=cam;
  const stops=layers.map(z=>layers[0]-z);
  const width=k===null?40:1.65;
  const start=k===null?0:Math.max(0,k-5), end=k===null?80:Math.min(80,k+5);
  const path=[-.55,...stops,.94];
  g.save();g.globalCompositeOperation='lighter';
  for(let i=start;i<=end;i++){
    const w=k===null ? .33 : Math.exp(-.5*((k-i)/width)**2);
    const {energy,scatter}=source[k??i];
    const q=i/80, radius=.105;
    for (let s=0;s<5;s++) {
      const a=Math.max(path[s],travel-radius), b=Math.min(path[s+1],travel+radius);
      if (b<=a || energy[s]<=0) continue;
      const [x,y]=hit(q,a), [u,v]=hit(q,b);
      const stroke=g.createLinearGradient(x,y,u,v);
      for(let j=0;j<=6;j++){
        const f=j/6, d=(mix(a,b,f)-travel)/radius;
        stroke.addColorStop(f,color(i,(1-d*d)**2));
      }
      g.beginPath();g.moveTo(x,y);g.lineTo(u,v);
      g.strokeStyle=stroke;
      g.globalAlpha=clamp(w*amount*Math.sqrt(energy[s]));
      g.lineWidth=scale*.006;g.stroke();
      g.globalAlpha*=.22;g.lineWidth=scale*.022;g.stroke();
    }
    for(let l=0;l<4;l++){
      const reach=Math.exp(-(((travel-stops[l])/.065)**2));
      const strength=reach*Math.sqrt(scatter[l])*amount*w;
      if(strength<.01)continue;
      const [x,y]=hit(q,stops[l]);
      spread(g,x,y,scale*.111,scale*.063,hex(i),strength*.51);
      spread(g,x,y,scale*.165,scale*.003,hex(i),strength*.5);
      spread(g,x,y,scale*.021,scale*.01,'#fff7e7',strength*.73);
    }
  }
  g.restore();
}
