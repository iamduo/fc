const sharp=require(process.env.HOME+'/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/sharp');
const data=require('../results/desktop.json'),sources=require('../results/credits.json');
const draw=(x,y,label,size=20,color='#ddd')=>'<text x="'+x+'" y="'+y+'" font-family="Helvetica Neue, Arial" font-size="'+size+'" fill="'+color+'">'+label+'</text>';
(async()=>{
 const pieces=[];
 let svg=draw(32,53,"Film Computer",32,"#f9f6f0")+draw(282,54,'Test strips',24)+draw(1110,51,'NEGATIVE    /    MANUAL FILM EXPOSURE',16,'#ffb171');
 for(const [row,id] of ['n10','p09'].entries()){
  const c=sources.find(r=>r.id===id);
  let y=117+row*410;
  svg+=draw(32,y-14,c.title+'   /   '+c.credit+'   ·   CC BY-SA 4.0',17);
  for(const [i,entry] of data.strips[id].entries()){
   const x=32+i*468;
   pieces.push({left:x,top:y,input:await sharp('.work/'+id+'-strip-'+i+'.png').resize(456,304,{fit:'contain',background:'#111'}).png().toBuffer()});
   svg+=draw(x,y+333,entry.delta===0?'Current':('+'+Number(entry.delta.toFixed(3))+' EV'),20,entry.delta===0?'#eee':'#ffb171')+
       draw(x+265,y+332,(100*entry.near_white).toFixed(1)+'% near white',17,'#bbb');
  }
 }
 svg+=draw(32,921,'These trials hold the other controls fixed. Near white measures the image area above 0.965 linear display luminance.',17,'#bbb');
 svg+=draw(32,949,'Developed from PIXLS.US RAWs. See credits.json for source links and licenses.',16,'#aaa');
 pieces.push({input:Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" width="1456" height="980">'+svg+'</svg>'),top:0,left:0});
 await sharp({create:{width:1456,height:980,channels:3,background:'#1e1e1f'}}).composite(pieces).jpeg({quality:97,chromaSubsampling:'4:4:4'}).toFile('results/Test-strips.jpg');
 await sharp('results/Test-strips.jpg').resize(960).jpeg({quality:90}).toFile('.work/strips.jpg')
})().catch(e=>{console.error(e);process.exitCode=1})
