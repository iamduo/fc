// Compose proof sheets only from the exported pixels, without tone or color changes.
const sharp=require(process.env.HOME+'/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/sharp');
const fs=require('node:fs'),root='results/',credits=require('../results/credits.json');
const data=require('../results/diagnostics.json').records;
const text=s=>s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
const rec=id=>data.find(r=>r.id===id), who=id=>credits.find(r=>r.id===id);
const title=(v,x,y,sz,fill='#c4c4c2',type='Helvetica Neue, Arial',w=400)=>'<text x="'+x+'" y="'+y+'" font-family="'+type+'" font-size="'+sz+'" font-weight="'+w+'" fill="'+fill+'">'+text(v)+'</text>';
async function page(name,rows,materials=false){
 const h=304,w=447,pad=30,gap=12,width=2*pad+4*w+3*gap,height=145+(h+72)*rows.length+63;
 let pieces=[],labels=title('Film Computer',pad,53,33,'#f4f2ed','Avenir Next',500);
 labels+=title(materials?'Material study':'Automatic development',pad+253,53,27,'#aaaaa9','Georgia');
 labels+=title(materials?'02   /   REFERENCE PROOFS':'01   /   REFERENCE PROOFS',width-266,49,15,'#ffb171','Menlo');
 const letters=materials?['C','D','reversal','original']:['A','B','C','D'];
 const heads=materials?['Neutral','Negative on paper','Direct reversal','Original positive']:['A    Neutral','B    Negative on paper','C    Assisted neutral','D    Assisted print'];
 for(let j=0;j<4;j++)labels+=title(heads[j],pad+(w+gap)*j,110,21,j===3?'#ffb171':'#eaeae8','Helvetica Neue',500);
 for(let i=0;i<rows.length;i++){
  const id=rows[i],r=rec(id),info=who(id),y=132+i*(h+72);
  for(let j=0;j<4;j++){
   let input=await sharp(root+'study/'+id+'/'+letters[j]+'.jpg').resize(w,h,{fit:'contain',background:'#101010'}).png().toBuffer();
   pieces.push({input,left:pad+(w+gap)*j,top:y});
  }
  const d=r.materials.negative.hybrid, val=x=>(Math.abs(x)<.005?'0.00':(x>0?'+':'')+x.toFixed(2));
  const l=info.license.includes('zero')?'CC0':'CC BY-SA 4.0';
  labels+=title(info.title+'   /   '+info.credit+'   ·   '+l,pad,y+h+29,17,'#c2c1bd');
  if(!materials)labels+=title(d.status==='apply'?'Film '+val(d.delta.film_ev)+' EV     Paper '+val(d.delta.print_ev)+' EV     Warmth '+val(d.delta.warmth)+'     Tint '+val(d.delta.tint):d.reason,pad+(w+gap)*2,y+h+29,16,'#e4ded6','Menlo');
  else labels+=title(['neutral','negative','reversal','original'].map(m=>({apply:'adjusted',hold:'held',abstain:'abstained'}[r.materials[m].hybrid.status])).join('    /    '),pad+(w+gap)*2,y+h+29,16,'#e4ded6','Menlo');
 }
 labels+=title(materials?'Each material uses its own automatic decision.':'A and B share the starting exposure. C and D use independent recommendations.',pad,height-33,17);
 labels+=title('Developed from PIXLS.US RAWs   ·   Full credits in credits.json',width-543,height-33,16);
 pieces.push({input:Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" width="'+width+'" height="'+height+'">'+labels+'</svg>'),left:0,top:0});
 await sharp({create:{width,height,channels:3,background:'#1c1c1c'}}).composite(pieces).jpeg({quality:96,chromaSubsampling:'4:4:4'}).toFile(root+name+'.jpg');
 await sharp(root+name+'.jpg').resize(1150).jpeg({quality:91}).toFile('.work/'+name+'.jpg')
}
(async()=>{
 await page('Prints',['p02','n10','p09','p05']);
 await page('Materials',['p16','p03','p27','n07'],true);
 const rows=[];
 for(const id of ['p08','p09','p12','p16','p25','p27','p29','n08','n10','p32']){
  for (const letter of ['B','D']){
   let n=rows.length;
   rows.push({input:await sharp(root+'study/'+id+'/'+letter+'.jpg').resize(302,190,{fit:'contain',background:'#111'}).png().toBuffer(),left:n%4*305,top:Math.floor(n/4)*194})
  }
 }
 await sharp({create:{width:1220,height:970,channels:3,background:'#333'}}).composite(rows).jpeg({quality:94}).toFile('.work/QA.jpg');
})().catch(e=>{console.error(e);process.exitCode=1});
