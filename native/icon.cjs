const sharp=require(process.env.HOME+'/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/sharp');
const fs=require('node:fs');
fs.mkdirSync('.work/Icon.iconset',{recursive:true});
(async()=>{for (const size of [16,32,128,256,512])for(const scale of [1,2]){
 const path='.work/Icon.iconset/icon_'+size+'x'+size+(scale>1?'@2x':'')+'.png';
 await sharp("native/Icon.svg").resize(size*scale).png().toFile(path)
}
// ICNS chunks contain the PNG rasters above. Retina equivalents have distinct tags.
function chunk(type,data){
 const head=Buffer.alloc(8);head.write(type,0,'ascii');head.writeUInt32BE(data.length+8,4);
 return Buffer.concat([head,data])
}
const chunks=[]
for (const [size,a,b] of [[16,'icp4','ic11'],[32,'icp5','ic12'],[128,'ic07','ic13'],[256,'ic08','ic14'],[512,'ic09','ic10']]){
 const base='.work/Icon.iconset/icon_'+size+'x'+size
 chunks.push(chunk(a,fs.readFileSync(base+'.png')),chunk(b,fs.readFileSync(base+'@2x.png')))
}
fs.writeFileSync('native/Icon.icns',chunk('icns',Buffer.concat(chunks)))
})().catch(e=>{console.error(e);process.exitCode=1})
