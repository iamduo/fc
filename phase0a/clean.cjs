// Preserve embedded preview orientation while removing EXIF, IPTC and GPS from research copies.
const sharp=require(process.env.HOME+'/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/sharp')
sharp(process.argv[2]).rotate().resize({width:1440,height:1440,fit:"inside",withoutEnlargement:true}).toColourspace('srgb').jpeg({quality:95,chromaSubsampling:'4:4:4'}).toFile(process.argv[3]).catch(err=>{console.error(err);process.exitCode=1})
