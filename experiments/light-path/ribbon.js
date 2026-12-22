// A film frame is one unit wide. Draw the two rails of each ribbon along
// a curved spine, and project the same vertices for glints and sampled light.
const makeRibbon = (node, maps) => {
  const W=1680, H=1512, ratio=H/W, gate=[48,228,1584,1056];
  const tau=Math.PI*2;
  const clamp = n=>Math.min(1,Math.max(0,n));
  const ink=['#76acff','#65e5ae','#ff6252','#ffe95f','#ff62a0','#57d8ff'];
  const stock=['B','G','R','Y','M','C'];
  const cache=new Map();
  let width,height,dpr;

  function paint(name) {
    const c=document.createElement('canvas');
    const paper=name.startsWith('print')||name==='before';
    const record=name.length===1;
    const negative=name.startsWith('negative');
    const k=record?stock.indexOf(name):-1;
    c.width=record?1120:W;
    c.height=c.width*ratio;
    const g=c.getContext('2d');
    g.scale(c.width/W,c.width/W);
    if(paper) {
      g.fillStyle='#f3f0e7';
      g.fillRect(0,0,W,H);
      g.drawImage(maps[name==='before'?'coast':name],52,52,W-104,H-104);
      return c;
    }

    // Edge printing lies outside the exposed picture area.
    g.fillStyle=record?'#19181a':negative?'#b4592b':'#190e08';
    g.fillRect(0,0,W,H);
    if(record) {
      const img=maps[k<3?'records':'dyes'], h=img.height/3;
      g.drawImage(img,0,k%3*h,img.width,h,...gate);
      if(k>=3) {
        g.globalCompositeOperation='difference';
        g.fillStyle='white';
        g.fillRect(...gate);
      }
      g.globalCompositeOperation='multiply';
      g.fillStyle=ink[k];
      g.fillRect(...gate);
      g.globalCompositeOperation='screen';
      g.fillStyle=ink[k]+'35';
      g.fillRect(0,0,W,H);
      g.globalCompositeOperation='source-over';
    } else {
      g.drawImage(maps[name],...gate);
    }
    const fringe=g.createLinearGradient(0,0,0,H);
    const accent=record?ink[k]:'#f08036';
    for(const [v,a] of [[0,'82'],[.004,'46'],[.03,'05'],[.146,'20'],[.15,'51'],[.17,'00'],[.83,'00'],[.85,'45'],[.91,'0a'],[.98,'14'],[1,'94']]) fringe.addColorStop(v,accent+a);
    g.fillStyle=fringe; g.fillRect(0,0,W,H);
    g.strokeStyle='#31180485';g.lineWidth=4;g.strokeRect(...gate);
    g.fillStyle=record?ink[k]:negative?'#ffda86':'#e69b4b';
    g.shadowColor=accent;g.shadowBlur=3;
    const text=(s,x,y,z=36)=>{
      g.font='bold '+z+'px Menlo,monospace';
      g.fillText(s,x,y);
    };
    const number=negative ? 12+Number(name.slice(8)) : 12;
    for(const y of [54,H-18]) {
      text(record?name+'   KODAK PORTRA 400':'KODAK   PORTRA   400',62,y);
      text(number+'',1355,y,45);
      text('▶',1450,y,39);
      text('400',992,y);
    }
    text('▸',74,H-166,40);
    text(number+'A',146,H-166,34);
    text('◀',1510,205);
    text('35 mm',1309,205);
    for(let i=0;i<86;i++) g.fillRect(442+i*9,H-191,i%7===0 ? 8 : i%3===0 ? 5 : 2,28);
    g.shadowBlur=0;
    for(const y of [75,H-153]) for(let n=0;n<8;n++){
      g.beginPath();
      g.roundRect(53+n*210,y,104,78,14);
      g.globalCompositeOperation='destination-out';
      g.fill();
      g.globalCompositeOperation='source-over';
      g.strokeStyle=negative?'#ffbc7780':'#fac58250';
      g.lineWidth=3;g.stroke();
    }
    return c;
  }

  // The standalone file uses local textures. Some browsers disallow those
  // as WebGL sources, so use the same projected rails on a 2D canvas there.
  const gl=location.protocol==='file:' && !maps.coast.src.startsWith('data:') ? null :
    node.getContext('webgl2',{alpha:true,antialias:true,premultipliedAlpha:true,depth:false});
  const output=gl?null:node.getContext('2d');
  const ctx=gl?null:document.createElement('canvas').getContext('2d');
  let vertexBuffer,shader;
  const columns=192, stride=8;
  const vertices=new Float32Array((columns+1)*2*stride);

  if(gl) {
    const compile=(kind,source)=>{
      const part=gl.createShader(kind);
      gl.shaderSource(part,source); gl.compileShader(part);
      if(!gl.getShaderParameter(part,gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(part));
      return part;
    };
    shader=gl.createProgram();
    gl.attachShader(shader,compile(gl.VERTEX_SHADER,`#version 300 es
      layout(location=0) in vec4 point;
      layout(location=1) in vec4 surface;
      out vec2 uv;
      out vec3 light;
      void main() {
        gl_Position=vec4(point.x,-point.y,0.,1.)*point.z;
        uv=vec2(point.w,surface.x);
        light=surface.yzw;
      }`));
    gl.attachShader(shader,compile(gl.FRAGMENT_SHADER,`#version 300 es
      precision highp float;
      in vec2 uv;
      in vec3 light;
      uniform sampler2D image;
      uniform float opacity;
      out vec4 pixel;
      void main() {
        vec4 film=texture(image,uv);
        float edge=min(uv.y,1.-uv.y);
        float gleam=1.-smoothstep(.0001,.003,edge);
        vec3 color=film.rgb*light.x + light.y*vec3(1.,.82,.57);
        color+=light.z*vec3(.70,.86,1.)*(.42+.58*smoothstep(.32,.50,abs(uv.y-.5)));
        color+=gleam*vec3(.46,.34,.23);
        pixel=vec4(color*film.a,film.a)*opacity;
      }`));
    gl.linkProgram(shader);
    if(!gl.getProgramParameter(shader,gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(shader));
    gl.useProgram(shader);
    vertexBuffer=gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER,vertexBuffer);
    for(let i=0;i<2;i++) {
      gl.enableVertexAttribArray(i);
      gl.vertexAttribPointer(i,4,gl.FLOAT,false,4*stride,i*16);
    }
    gl.enable(gl.BLEND);
    gl.blendFunc(gl.ONE,gl.ONE_MINUS_SRC_ALPHA);
  }

  function texture(name) {
    if(cache.has(name)) return cache.get(name);
    const source=paint(name);
    if(!gl) {cache.set(name,source);return source;}
    const tex=gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D,tex);
    gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,source);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_S,gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_T,gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR_MIPMAP_LINEAR);
    gl.generateMipmap(gl.TEXTURE_2D);
    cache.set(name,tex);
    source.width=source.height=1;
    return tex;
  }

  function present(name,alpha,lastColumn) {
    const tex=texture(name);
    if(gl) {
      gl.bindTexture(gl.TEXTURE_2D,tex);
      gl.bufferData(gl.ARRAY_BUFFER,vertices,gl.DYNAMIC_DRAW);
      gl.uniform1f(gl.getUniformLocation(shader,'opacity'),alpha);
      gl.drawArrays(gl.TRIANGLE_STRIP,0,(lastColumn+1)*2);
      return;
    }
    // Subdivide each column to keep projection error below a screen pixel.
    const v=vertices,step=2*stride,w=tex.width/columns;
    ctx.clearRect(0,0,node.width,node.height);
    ctx.save();
    for(let j=0;j<lastColumn;j++) {
      const i=j*step;
      const dx=v[i+step]-v[i],dy=v[i+step+1]-v[i+1];
      const bx=v[i+step+stride]-v[i+stride],by=v[i+step+stride+1]-v[i+stride+1];
      const ex=(v[i+stride]-v[i]),ey=(v[i+stride+1]-v[i+1]);

      const rows=Math.max(1,Math.min(4,Math.ceil(Math.hypot(bx-dx,by-dy)*dpr)));
      for(let r=0;r<rows;r++) {
        const p=r/rows, m=(r+.5)/rows;
        ctx.setTransform((dx+(bx-dx)*m)*dpr,(dy+(by-dy)*m)*dpr,ex*dpr/rows,ey*dpr/rows,
          (v[i]+ex*p)*dpr,(v[i+1]+ey*p)*dpr);
        ctx.drawImage(tex,j*w,p*tex.height,w,tex.height/rows,0,0,1+Math.min(.6,.76/Math.max(.01,Math.hypot(dx,dy)*dpr)),1.004);
      }
    }
    ctx.restore();
    // Composite opacity once per frame so adjacent columns cannot form seams.
    output.globalAlpha=alpha;
    output.drawImage(ctx.canvas,0,0);
  }

  function resize(w,h,pixelRatio) {
    width=w;height=h;dpr=pixelRatio;
    node.width=Math.round(w*dpr);node.height=Math.round(h*dpr);
    if(gl) gl.viewport(0,0,node.width,node.height);
    else {ctx.canvas.width=node.width; ctx.canvas.height=node.height;}
  }
  function clear(){
    if(gl) gl.clear(gl.COLOR_BUFFER_BIT);
    else output.clearRect(0,0,node.width,node.height);
  }

  // Integrate unit tangents to preserve film length as it bows. All coordinates
  // below, including the light sources, rotate with the virtual camera.
  function camera({x,y,size,pitch,roll,bend,yaw,time}) {
    const ca=Math.cos(pitch),sa=Math.sin(pitch),cb=Math.cos(roll),sb=Math.sin(roll);
    const count=columns*3,curve=new Float32Array((count*2+1)*3);
    const phase=Math.sin(time*tau/20);
    function tangent(u) {
      const curl=.52+.48*clamp((Math.abs(u)-.24)*2.2);
      return yaw+bend*curl*(.86*Math.sin(u*3.8+.7+phase*.64)-.45*Math.sin(phase*.64+.7)-.30*u);
    }
    curve[count*3+2]=tangent(0);
    for(const sign of [-1,1]) for(let j=1;j<=count;j++){
      const i=(count+j*sign)*3,prev=i-3*sign;
      const a=tangent(sign*(j-.5)/columns);
      curve[i]=curve[prev]+sign*Math.cos(a)/columns;
      curve[i+1]=curve[prev+1]+sign*Math.sin(a)/columns;
      curve[i+2]=a;
    }
    function point(u,v,z=0,scale=1,offset=0) {
      const i=(count+Math.round(u*columns))*3;
      const X=curve[i]*scale, Z=curve[i+1]*scale+z;
      const Y=v*scale*ratio;
      const b=Y*ca-Z*sa;
      const d=1-(Z*ca+Y*sa)/4.6;
      return [x+size*(X*cb-b*sb)/d,y+offset+size*(X*sb+b*cb)/d,d,curve[i+2]];
    }
    function sheet(name,{z=0,alpha=1,scale=1,offset=0,id=0,extent=1,paper=false,light=1}={}) {
      if(alpha<.003 || extent<=0) return;
      const end=Math.max(1,Math.round(columns*extent));
      for(let j=0;j<=end;j++) {
        const u=j/columns, s=id+u-.5;
        const fade=paper ? 1 : 1-.95*clamp((Math.abs(s)-.45)*1.47);
        for(let k=0;k<2;k++){
          const [px,py,w,normal]=point(s,(k-.5)*(paper ? .787 : 1),z,scale,offset);
          const p=(2*j+k)*stride;
          const glint=normal+.34*s-.36-.34*phase+.09*k;
          vertices[p]=gl ? 2*px/width-1 : px;
          vertices[p+1]=gl ? 2*py/height-1 : py;
          vertices[p+2]=w; vertices[p+3]=u; vertices[p+4]=k;
          vertices[p+5]=fade*light;
          vertices[p+6]=paper?0:Math.exp(-32*(s+.55+.19*phase)**2)*.15;
          vertices[p+7]=paper?0:(.17*Math.exp(-glint*glint*62)+.09*Math.exp(-glint*glint*1100))*bend;
        }
      }
      present(name,alpha,end);
    }
    return {point,sheet};
  }
  return {resize,clear,camera};
};
