// Pointwise Portra 400 and Endura at 0 EV. Spectral arrays are sampled every
// 5 nm from 380 through 780 nm. All channel triples are R/G/B or C/M/Y.
function createOptics(data) {
  const {n, film, paper, d55, d50, lamp} = data;
  const size = d55.length;
  function dot(a,b) {
    let sum=0;
    for (let i=0;i<a.length;i++) sum+=a[i]*b[i];
    return sum;
  }
  const total = a => a.reduce((sum,v) => sum+v,0);
  const clip = x => Math.max(0,Math.min(1,x));
  const sensitivity = film.sensitivity;
  const paperSensitivity = paper.sensitivity;
  const response = sensitivity.map(row => {
    const white = dot(d55,row);
    return row.map(s => s/white);
  });

  // Restore the exact entropy family before interpolation. Cache its integral
  // against each emulsion for fast whole-frame previews.
  const tables = data.meshes.map(({coefs,reference}) => {
    const mesh = [];
    let index = 0;
    for (let i=0;i<=n;i++) {
      for (let j=0;j<=n-i;j++) {
        const [a,b,c] = coefs[index++];
        const power = data.uv.map(([u,v],k) => reference[k]*Math.exp(a*u+b*v+c));
        const id = i*(n+2)+j;
        mesh[id] = {id, power, exposure:response.map(row => dot(row,power))};
      }
    }
    return mesh;
  });

  function decode(byte) {
    const x = byte/255;
    return x<=.04045 ? x/12.92 : ((x+.055)/1.055)**2.4;
  }
  const linear = Array.from({length:256},(_,i) => decode(i));
  const [r,g,b] = data.rec2020;
  // Same inverse neutral shoulder as photo._rendered, in double precision.
  // Reuse the three corners and weights for a single band or a full trace.
  let left, right, top, wl, wr, wt;
  function locate(bytes, variant, index=0) {
    const R = linear[bytes[index]] ?? decode(bytes[index]);
    const G = linear[bytes[index+1]] ?? decode(bytes[index+1]);
    const B = linear[bytes[index+2]] ?? decode(bytes[index+2]);
    const y = data.inputY[0]*R + data.inputY[1]*G + data.inputY[2]*B;
    const gain = y>.18 ? (.18+(y-.18)*.82/Math.max(1-y,.14))/y : 1;
    const red = r[0]*R+r[1]*G+r[2]*B, green = g[0]*R+g[1]*G+g[2]*B;
    const sum = red+green+b[0]*R+b[1]*G+b[2]*B;
    const k = n/Math.max(sum,1e-30), u = red*k, v = green*k;
    const i = Math.floor(u), j = Math.floor(v), index0 = i*(n+2)+j;
    const x = u-i, z = v-j, upper = x+z>1, scale = sum*gain;
    const mesh = tables[variant];
    left = mesh[upper ? index0+n+3 : index0];
    right = mesh[index0+n+2];
    top = mesh[index0+1];
    wl = Math.abs(1-x-z)*scale;
    wr = (upper ? 1-z : x)*scale;
    wt = (upper ? 1-x : z)*scale;
  }
  const powerAt = i => wl*left.power[i] + wr*right.power[i] + wt*top.power[i];
  const exposureAt = i => wl*left.exposure[i] + wr*right.exposure[i] + wt*top.exposure[i];

  function band(rgb, variant, index) {
    locate(rgb,variant);
    return powerAt(index);
  }

  // Integration commutes with interpolation. Sum the first prior once at
  // each vertex, then animate a frame using three weighted reads per pixel.
  let cumulative;
  function integrate(bytes) {
    const mesh = tables[0], count = bytes.length/4;
    cumulative ??= response.map(row => {
      const bands = row.map(() => new Float64Array(mesh.length));
      mesh.forEach(({power,id}) => {
        let sum = 0;
        for (let k=0;k<size;k++) {
          sum += row[k]*power[k];
          bands[k][id] = sum;
        }
      });
      return bands;
    });

    // Both triangles share an edge: right.id is always top.id + n + 1.
    // Two indices and three scaled barycentric weights cost 16 bytes/pixel.
    const a = new Uint16Array(count), b = new Uint16Array(count);
    const wa = new Float32Array(count), wb = new Float32Array(count), wc = new Float32Array(count);
    const mass = new Float64Array(mesh.length), stride = n+1;
    for (let i=0;i<count;i++) {
      locate(bytes,0,4*i);
      a[i] = left.id; b[i] = top.id;
      wa[i] = wl; wb[i] = wt; wc[i] = wr;
      mass[left.id] += wl; mass[top.id] += wt; mass[right.id] += wr;
    }
    const sums = cumulative.map(bands => bands.map(row => dot(row,mass)));
    const values = new Float64Array(mesh.length);

    // Band zero includes 380 nm. A fractional index adds part of the next band.
    function at(channel,band,output) {
      const k = Math.max(0,Math.min(size-1,band)), lo = Math.floor(k), t = k-lo;
      const p = cumulative[channel][lo], q = cumulative[channel][Math.ceil(k)];
      for (let j=0;j<values.length;j++) values[j] = p[j]+t*(q[j]-p[j]);
      for (let i=0;i<count;i++) {
        output[i] = wa[i]*values[a[i]] + wb[i]*values[b[i]] + wc[i]*values[b[i]+stride];
      }
      return output;
    }

    function fraction(channel,band) {
      const k = Math.max(0,Math.min(size-1,band)), lo = Math.floor(k), t = k-lo;
      const row = sums[channel], full = row[size-1];
      return full ? (row[lo]+t*(row[Math.ceil(k)]-row[lo]))/full : 0;
    }
    return {at,fraction};
  }

  function density(layer, channel, h) {
    const knots = layer.knots, p = layer.cubic[channel];
    let lo = 0, hi = knots.length-1;
    h = Math.max(knots[lo],Math.min(h,knots[hi]));
    while (hi-lo>1) {
      const mid = (hi+lo)>>1;
      if (knots[mid]<=h) lo=mid;
      else hi=mid;
    }
    const t = h-knots[lo];
    return ((p[0][lo]*t+p[1][lo])*t+p[2][lo])*t+p[3][lo];
  }

  function develop(H) {
    const h = H.map(x => Math.log10(Math.max(1e-12,x/.18)));
    const mean = total(h)/3;
    return h.map((x,c) => density(film,c,x+data.offsets[c]+
      data.strength*.7*Math.tanh((x-mean)/.7)));
  }

  function gamut(rgb) {
    const y = clip(dot(rgb,data.luma));
    const edge = Math.max((Math.max(...rgb)-y)/Math.max(1-y,1e-12),
                          (y-Math.min(...rgb))/Math.max(y,1e-12));
    const excess = Math.max(edge-.85,0);
    const gain = 1-excess*excess/Math.max((.15+excess)*edge,1e-24);
    return rgb.map(x => clip(y+(x-y)*gain));
  }
  function encode(x) {
    return Math.round(255*clip(x<=.0031308 ? x*12.92 : 1.055*x**(1/2.4)-.055));
  }

  function attenuate(dyes,layer,base) {
    const [c,m,y] = layer.absorption;
    const result = new Array(size);
    for (let k=0;k<size;k++) {
      const d = dyes[0]*c[k]+dyes[1]*m[k]+dyes[2]*y[k]+(base ? layer.base[k] : 0);
      result[k] = Math.exp(-Math.LN10*d);
    }
    return result;
  }

  function finish(exposure) {
    const dyes = develop(exposure);
    const transmission = attenuate(dyes,film,true);
    const transmitted = lamp.map((x,i) => x*transmission[i]);
    const paperExposure = paperSensitivity.map(row => dot(row,transmitted));
    const paperDyes = paperExposure.map((x,c) => density(paper,c,Math.log10(Math.max(x,1e-15))));
    const tint = attenuate(paperDyes,paper,false);
    // The adapted viewing weights already include the paper base.
    const printLinear = gamut(data.view.map(row => dot(row,tint)));
    const negative = data.d50View.map(row => encode(1.31*dot(row,transmission)));
    return {dyes,transmission,transmitted,paperExposure,paperDyes,tint,printLinear,
            negative, print:printLinear.map(encode)};
  }

  function trace(rgb,variant=0) {
    locate(rgb,variant);
    const power = d55.map((_,k) => powerAt(k));
    const contributions = response.map(row => row.map((v,k) => v*power[k]));
    const exposure = contributions.map(total);
    const {tint,...result} = finish(exposure);
    const reflected = d50.map((v,k) => v*tint[k]*10**(-paper.base[k]));
    return {input:Array.from(rgb).slice(0,3),power,contributions,exposure,reflected,...result};
  }

  // Accept interleaved RGBA and preserve alpha in both output images.
  function render(bytes,variant=0) {
    const print = new Uint8ClampedArray(bytes.length);
    const negative = new Uint8ClampedArray(bytes.length);
    // The point model maps identical colors identically, even across rows.
    const seen = new Map();
    for (let i=0;i<bytes.length;i+=4) {
      const key = (bytes[i]<<16) | (bytes[i+1]<<8) | bytes[i+2];
      const previous = seen.get(key);
      if (previous===undefined) {
        locate(bytes,variant,i);
        const out = finish([exposureAt(0),exposureAt(1),exposureAt(2)]);
        print.set(out.print,i);
        negative.set(out.negative,i);
        if (seen.size<262144) seen.set(key,i);
      } else {
        for (let j=0;j<3;j++) {
          print[i+j] = print[previous+j];
          negative[i+j] = negative[previous+j];
        }
      }
      print[i+3] = negative[i+3] = bytes[i+3];
    }
    return {print,negative};
  }
  return {trace,band,render,integrate,sensitivity,paperSensitivity,lamp,d55};
}

if (typeof module !== 'undefined') module.exports = createOptics;
