function make(tag,label){const el=document.createElement(tag);if(label)el.textContent=label;return el;}
function split(x){
 const v=Math.min(100,Math.max(0,Number(x)));$("split").value=v;
 $("value").textContent=sides[0]+"  "+v.toFixed(1)+"%   ·   "+sides[1]+"  "+(100-v).toFixed(1)+"%";
 for(const [name,pos] of [["old",100],["half",50],["new",0]])
  $(name).setAttribute("aria-pressed",String(v===pos));
 for(const w of document.querySelectorAll(".wipe")){
  w.style.setProperty("--cut",v+"%");w.classList.toggle("full",v===0||v===100);
 }
}
function dragHandle(w) {
 function drag(e) {
  const box=w.getBoundingClientRect();
  split(100*(e.clientX-box.left)/box.width);
 }
 w.onpointerdown=e=>{w.setPointerCapture(e.pointerId);drag(e);};
 w.onpointermove=e=>{if(w.hasPointerCapture(e.pointerId))drag(e);};
}
function slider() {
 $("old").onclick=()=>split(100);$("half").onclick=()=>split(50);$("new").onclick=()=>split(0);
 $("split").oninput=e=>split(e.target.value);$("split").value=50;
}
