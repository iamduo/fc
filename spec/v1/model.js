// Independent executable example of Model.md. Coefficients come only from the stock.
(function () {
"use strict";
const node = typeof module === "object" && module.exports;
const validation = node ? require("./validate.js") : globalThis;
const spatial = node ? require("./spatial.js") : globalThis;
const defaults = Object.freeze({gate_mm:36, film_ev:0, warmth:0, tint:0, filter:null,
                                diffusion:1, halation:1, grain:1, seed:137});
const luma = [0.2126390059, 0.7151686788, 0.0721923154];
const sum = x => x.reduce((a,b) => a+b, 0);

// Solve once per chromaticity node. Input reconstruction is independent of the stock.
function reconstruct(observer) {
  const s = observer.map(sum);
  const q = observer.map(([r,g],k) => [r/s[k], g/s[k]]);
  const nodes = [];
  for (let i=0; i<=36; i++) for (let j=0; i+j<=36; j++) {
    let r=i/36, g=j/36;
    if (i+j === 0 || i >= 35 && i+j === 36) {
      r = .99*r+.01/3;
      g = .99*g+.01/3;
    }
    const p = new Float64Array(81);
    let a=0, b=0;
    for (let step=0; ; step++) {
      if (step >= 60) throw new Error("No spectrum for this adapter");
      let high=-Infinity;
      for (let k=0; k<81; k++) high=Math.max(high, p[k]=a*q[k][0]+b*q[k][1]);
      let total=0;
      for (let k=0; k<81; k++) total += p[k]=s[k]*Math.exp(p[k]-high);
      let x=0, y=0, xx=0, xy=0, yy=0;
      for (let k=0; k<81; k++) {
        const [u,v]=q[k], t=p[k]/=total;
        x+=t*u; y+=t*v; xx+=t*u*u; xy+=t*u*v; yy+=t*v*v;
      }
      const dx=r-x, dy=g-y;
      if (Math.max(Math.abs(dx),Math.abs(dy)) < 1e-12) break;
      xx-=x*x; xy-=x*y; yy-=y*y;
      const det=xx*yy-xy*xy;
      const da=(yy*dx-xy*dy)/det, db=(xx*dy-xy*dx)/det;
      const limit=Math.max(1, Math.abs(da)/5, Math.abs(db)/5);
      a+=da/limit; b+=db/limit;
    }
    nodes.push([i,j,p.map((x,k) => x/s[k])]);
  }
  return nodes;
}

function response(x, y) {
  const w=x.slice(1).map((v,i) => v-x[i]);
  const m=w.map((width,i) => (y[i+1]-y[i])/width);
  function edge(i,j) {
    const b=((2*w[i]+w[j])*m[i]-w[i]*m[j])/(w[i]+w[j]);
    if (Math.sign(b)!==Math.sign(m[i])) return 0;
    if (Math.sign(m[i])!==Math.sign(m[j]) && Math.abs(b)>3*Math.abs(m[i])) return 3*m[i];
    return b;
  }
  const slopes=x.map((_,i) => {
    if (!i) return edge(0,1);
    if (i===w.length) return edge(i-1,i-2);
    if (!m[i-1] || !m[i] || Math.sign(m[i-1])!==Math.sign(m[i])) return 0;
    const a=2*w[i]+w[i-1], b=w[i]+2*w[i-1];
    return (a+b)/(a/m[i-1]+b/m[i]);
  });
  return h => {
    let i=0, j=x.length-1;
    if (h<=x[0]) return y[0];
    if (h>=x[j]) return y[j];
    while (i+1<j) {
      const k=(i+j)>>1;
      if (h<x[k]) j=k;
      else i=k;
    }
    const t=(h-x[i])/w[i];
    return (1+2*t)*(1-t)**2*y[i]+t*(1-t)**2*w[i]*slopes[i]+
           (3-2*t)*t*t*y[j]+(t-1)*t*t*w[i]*slopes[j];
  };
}

function createModel(stock) {
  validation.validateStock(stock);
  const {adapter, process, optic}=stock;
  const curves=process.curves.map(y => response(process.knots,y));
  const maximum=process.curves.map(row=>row[0]);
  const weights=stock.sensitivity.map(row => {
    const w=row.map((value,k) => value*adapter.d55[k]), total=sum(w);
    return w.map(v => v/total);
  });
  function exposeSpectrum(S, filter, out, offset=0) {
    if (filter!==null && (typeof filter!=="string" || !Object.hasOwn(adapter.filters,filter)))
      throw new Error("Unknown filter");
    const gain=filter===null ? null : adapter.filters[filter];
    if (S.length!==81) throw new Error("Invalid spectral input");
    for (let c=0; c<3; c++) {
      let value=0;
      for (let k=0; k<81; k++) {
        if (!Number.isFinite(S[k]) || S[k]<0) throw new Error("Expected nonnegative spectral exposure");
        value+=S[k]*weights[c][k]*(gain ? gain[k] : 1);
      }
      if (!Number.isFinite(value)) throw new RangeError("Spectral exposure overflow");
      out[offset+c]=value;
    }
  }

  const nodes=reconstruct(adapter.observer);
  const tables=new Map();
  function table(filter) {
    if (!tables.has(filter)) {
      const field=new Float64Array(38*38*3);
      for (const [i,j,spectrum] of nodes) exposeSpectrum(spectrum,filter,field,3*(38*i+j));
      tables.set(filter,field);
    }
    return tables.get(filter);
  }
  function expose(r,g,b,out,offset=0,filter=null) {
    if (!Number.isFinite(r) || !Number.isFinite(g) || !Number.isFinite(b))
      throw new Error("Expected finite RGB");
    const mesh=table(filter);
    r=Math.max(0,r); g=Math.max(0,g); b=Math.max(0,b);
    const power=r+g+b;
    if (!Number.isFinite(power)) throw new Error("Expected finite RGB");
    const scale=36/Math.max(power,1e-30);
    const u=r*scale, v=g*scale, i=Math.floor(u), j=Math.floor(v);
    const x=u-i, y=v-j;
    for (let c=0; c<3; c++) {
      const k=(38*i+j)*3+c;
      const a=mesh[k], right=mesh[k+114], up=mesh[k+3], opposite=mesh[k+117];
      out[offset+c]=power*(a+x*(right-a)+y*(up-a)-Math.min(0,1-x-y)*(opposite+a-right-up));
    }
  }

  function develop(H, i, settings, out) {
    const ev=settings.film_ev*Math.log10(2);
    const r=Math.log10(Math.max(H[i]/.18,1e-12))+ev;
    const g=Math.log10(Math.max(H[i+1]/.18,1e-12))+ev;
    const b=Math.log10(Math.max(H[i+2]/.18,1e-12))+ev;
    const mean=(r+g+b)/3;
    for (let c=0; c<3; c++) {
      const h=c===0 ? r : c===1 ? g : b;
      const [w,t]=process.correction[c];
      out[i+c]=curves[c](h+process.offsets[c]+process.strength*.7*Math.tanh((h-mean)/.7)+
                          w*settings.warmth+t*settings.tint);
    }
  }

  function processFrame(H,width,height,settings,trace=null) {
    validation.validateSettings(settings);
    if (!(Number.isInteger(width)&&width>0&&Number.isInteger(height)&&height>0&&H.length===width*height*3))
      throw new Error("Inconsistent frame size");
    const effects=settings.diffusion || settings.halation || settings.grain;
    const field=effects ? new Float32Array(H) : new Float64Array(H);
    if (effects) spatial.spatialExposure(field,width,height,optic,settings);
    if (!field.every(Number.isFinite)) throw new RangeError("Invalid exposure");
    if (trace) trace.scattered=field.slice();
    for (let i=0; i<field.length; i+=3) develop(field,i,settings,field);
    if (effects) spatial.spatialDyes(field,width,height,optic,settings,maximum);
    if (!field.every(Number.isFinite)) throw new RangeError("Invalid dye values");
    return field;
  }
  return {expose,exposeSpectrum,develop,processFrame,...createViewer(stock)};
}

function developFrame(stock,rgb,width,height,settings=defaults) {
  const model=createModel(stock), H=new Float64Array(rgb.length);
  for (let i=0; i<rgb.length; i+=3) model.expose(rgb[i],rgb[i+1],rgb[i+2],H,i,settings.filter);
  return model.processFrame(H,width,height,settings);
}
// A developed slide can be viewed without the exposure mesh or film curves.
function createViewer(data) {
  "use strict";
  const [cyan, magenta, yellow] = data.dye.map(row => new Float64Array(row));
  const base = new Float64Array(data.base);
  const lightbox = new Float64Array(data.views.lightbox.flat());
  const labScan = new Float64Array(data.views.lab_scan.flat());

  function transmission(dyes, i, band) {
    const d = dyes[i] * cyan[band] + dyes[i + 1] * magenta[band] + dyes[i + 2] * yellow[band];
    return Math.exp(-Math.LN10 * (base[band] + d));
  }

  const clip = x => Math.min(1, Math.max(0, x));
  function gamut(r, g, b, out, i) {
    const y = clip(r * luma[0] + g * luma[1] + b * luma[2]);
    r -= y;
    g -= y;
    b -= y;
    const edge = Math.max(Math.max(r, g, b) / Math.max(1 - y, 1e-12),
                         -Math.min(r, g, b) / Math.max(y, 1e-12));
    const excess = Math.max(0, edge - 0.85);
    const scale = 1 - excess * excess / Math.max((0.15 + excess) * edge, 1e-24);
    out[i] = clip(y + r * scale);
    out[i + 1] = clip(y + g * scale);
    out[i + 2] = clip(y + b * scale);
  }

  // Both D50 observers include base transmission. Only the dyes remain.
  function integrate(dyes, i, weights, out, scan) {
    const c = dyes[i], m = dyes[i + 1], y = dyes[i + 2];
    let r = 0, g = 0, b = 0, sr = 0, sg = 0, sb = 0;
    for (let j = 0; j < base.length; j++) {
      const t = Math.exp(-Math.LN10 * (c * cyan[j] + m * magenta[j] + y * yellow[j]));
      const k = j * 3;
      r += t * weights[k];
      g += t * weights[k + 1];
      b += t * weights[k + 2];
      if (scan) {
        sr += t * labScan[k];
        sg += t * labScan[k + 1];
        sb += t * labScan[k + 2];
      }
    }
    gamut(r, g, b, out, i);
    if (scan) gamut(sr, sg, sb, scan, i);
  }

  function view(dyes, i, mode, out) {
    if (mode !== "lightbox" && mode !== "lab_scan") throw new RangeError("Unknown slide view");
    integrate(dyes, i, mode === "lightbox" ? lightbox : labScan, out);
  }

  function viewPair(dyes, i, box, scan) {
    integrate(dyes, i, lightbox, box, scan);
  }

  return { transmission, view, viewPair };
}

const api={createModel,createViewer,developFrame,defaults,luma};
if (node) module.exports=api;
else Object.assign(globalThis,api);
})();
