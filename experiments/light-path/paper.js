// On paper the strokes build density against a warm white base. The final
// pixels come directly from the reference Endura print. Only the order in
// which each part appears and the brush texture are illustrative.
function paperPrint(images) {
  const w=Math.min(1440,images.print0.width), h=Math.round(w/1.5);
  const photo=surface(w,h), mask=surface(w,h), paint=surface(w,h);
  photo.drawImage(images.print0,0,0,w,h);
  const image=photo.getImageData(0,0,w,h), pixels=image.data;
  const source=new Uint8Array(pixels), start=new Float32Array(w*h);
  const seed=random(382);
  // Stagger broad strokes along the horizon and let the shadows lead.
  for(let y=0;y<h;y++) for(let x=0;x<w;x++) {
    const u=x/w,v=y/h,i=y*w+x,j=4*i;
    const value=(source[j]+2*source[j+1]+source[j+2])/1020;
    const fiber=.017*Math.sin(104*v+3*Math.sin(12*u+4*v))+.007*Math.sin(527*v+31*u);
    const wash=.062*Math.sin(17*u-3*v)+.032*Math.sin(34*v+7*u)+.016*Math.sin(28*u+19*v);
    start[i]=.31*u+.62*v+.13*Math.sin(4.8*u+5*v)+wash+fiber+.14*(value-.5)+.062*(seed()-.5);
  }
  // A soft dab with a dry, fibrous perimeter. A normalized trail
  // keeps hand strokes in registration through orientation changes.
  const stamp=surface(256,256);
  const tip=stamp.createImageData(256,256);
  for(let j=0;j<256;j++) {
    const bristle=.9+.1*seed();
    for(let i=0;i<256;i++) {
      const d=Math.hypot(i-128,j-128)/128;
      tip.data[4*(256*j+i)+3]=255*smooth(1,.49,d/bristle-.14*(seed()-.5));
    }
  }
  stamp.putImageData(tip,0,0);
  // Compact the first 1,700 samples for optional restoration by the
  // embedding viewer. Unbounded painting continues on the mask itself.
  const trail=[];
  let last=null,frame,inked=false;
  function clear() {
    mask.clearRect(0,0,w,h);
    inked=false;
    trail.length=0;
    last=null;
  }
  function dab(u,v) {
    const x=Math.round(u*w), y=Math.round(v*h);
    const distance=last ? Math.hypot(last.x-x,last.y-y) : 0;
    if(last && distance<.007*w)return;
    const n=Math.max(1,Math.ceil(distance/(w*.029)));
    for(let i=1;i<=n;i++){
      const dx=last?mix(last.x,x,i/n):x,dy=last?mix(last.y,y,i/n):y;
      mask.drawImage(stamp.canvas,dx-w*.111,dy-w*.095,w*.222,w*.19);
    }
    last={x,y};
    if(trail.length<1700)trail.push((Math.round(1024*u)+256)*2048+Math.round(1024*v)+256);
    inked=true;
  }
  function end() {
    if(last && trail.length<1700)trail.push(0);
    last=null;
  }
  function point(x,y) {
    const {left,top,width,height}=frame;
    return [Math.min(1.2,Math.max(-.2,(x-left)/width)),Math.min(1.2,Math.max(-.2,(y-top)/height))];
  }
  function develop(t) {
    for(let i=0;i<w*h;i++) {
      const p=4*i,d=t-start[i];
      const fiber=(source[p+1]&3)-1;
      const opacity=smooth(-.025,.24,d);
      const edge=(1-opacity)*opacity*4;
      pixels[p]=mix(246+fiber,source[p],opacity)+edge*14;
      pixels[p+1]=mix(242+fiber,source[p+1],opacity)-edge*5;
      pixels[p+2]=mix(231+fiber,source[p+2],opacity)-edge*14;
    }
    paint.putImageData(image,0,0);
  }
  function draw(g,u,reduced,manual,above,below) {
    const {width:w0,height:h0}=g.canvas;
    const width=Math.min(w0*.875,h0*.88,(below-above)*1.32),height=width/1.5;
    const left=(w0-width)*.5,top=(above+below-height)*.5;
    frame={left,top,width,height};
    const mat=width*.021;
    const paper=manual||reduced?1:smooth(.089,.15,u);
    const progress=reduced?2:(u-.135)*2.49-.095;
    const fade=reduced||manual?0:smooth(.939,1,u);
    g.fillStyle='#0a0908';g.fillRect(0,0,w0,h0);
    if(paper<1)g.drawImage(images.negative0,left,top,width,height);
    if(paper>0){
      g.save();
      g.globalAlpha=paper;
      g.fillStyle='#f6f2e7';
      g.fillRect(left-mat,top-mat,width+2*mat,height+2*mat);
      if(!manual) {
        if(progress<1.65) {
          develop(progress);
          g.drawImage(paint.canvas,left,top,width,height);
        } else g.drawImage(images.print0,left,top,width,height);
      }
      if(inked) {
        photo.globalCompositeOperation='copy';
        photo.drawImage(images.print0,0,0,w,h);
        photo.globalCompositeOperation='destination-in';
        photo.drawImage(mask.canvas,0,0);
        photo.globalCompositeOperation='source-over';
        g.drawImage(photo.canvas,left,top,width,height);
      }
      if(last && manual) {
        g.strokeStyle='rgba(255,255,255,.84)';
        g.lineWidth=Math.max(1,width*.002);
        g.beginPath();
        g.arc(left+width*last.x/w,top+height*last.y/h,width*.075,0,Math.PI*2);
        g.stroke();
      }
      g.restore();
    }
    if(fade>0) {g.fillStyle='rgba(4,4,4,'+fade+')';g.fillRect(0,0,w0,h0);}
  }
  return {draw,point,dab,end,clear,trail};
}
