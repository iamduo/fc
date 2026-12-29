// Local file URLs cannot reliably trigger downloads in Chromium. Each small
// script supplies the native JPEG and its own recipe, decoded only on demand.
'use strict';
const inSource = location.pathname.endsWith('/experiments/proof-standard/index.html');
const media = inSource ? '../../output/Film Computer/media/' : 'media/';
const proofURLs = new Map();
const requested = new Set();
function blobURL(data,type){
  const raw=atob(data), bytes=new Uint8Array(raw.length);
  for(let i=0;i<raw.length;i++)bytes[i]=raw.charCodeAt(i);
  return URL.createObjectURL(new Blob([bytes],{type}));
}
function registerProof(file,photo,recipe){
  proofURLs.set(file,blobURL(photo,recipe?'image/jpeg':'image/png'));
  if(recipe)proofURLs.set(file+'.film.json',blobURL(recipe,'application/json'));
  document.querySelectorAll('[data-file]').forEach(bindFile);
}
function bindFile(element){
  const file=element.dataset.file;
  if(!file)return;
  const url=proofURLs.get(file);
  if(url){
    const attr=element.tagName==='A'?'href':'src';
    if(element.getAttribute(attr)!==url)element.setAttribute(attr,url);
    return;
  }
  const path=file.replace(/\.film\.json$/,'');
  if(requested.has(path))return;
  requested.add(path);
  const node=document.createElement('script');
  node.src=media+path+'.js';
  node.onload=()=>node.remove();
  node.onerror=()=>{
    node.remove();requested.delete(path);
    document.getElementById('notice').textContent=inSource ? 'Build the offline study first. See experiments/proof-standard/README.md.' : 'Proof unavailable. Keep the media folder next to this page.';
  };
  document.head.append(node);
}
function assignFile(el,file){
  el.dataset.file=file;
  bindFile(el);
}
function loadAssets(){
  document.querySelectorAll('[data-file]').forEach(bindFile);
}
