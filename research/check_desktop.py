"""Measure real CPU work including I/O through a local worker, excluding the window."""
import json
from time import monotonic
import subprocess
from pathlib import Path
import tempfile
import numpy as np
import tifffile
from research.library import HOME, roll
from filmcomputer.darkroom import Settings,freeze
from filmcomputer.photo import sha256

def measure():
    entries=roll()
    with tempfile.TemporaryDirectory() as tmp:
        process=subprocess.Popen(['bash',str(HOME/'native/worker.sh')],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
        def req(subject='p02',mode='current',cfg=None,**kwargs):
            payload={'source':entries[subject]['path'],'mode':mode,'linear_surface':mode!='strips','settings':cfg or {},**kwargs}
            start=monotonic()
            process.stdin.write(freeze(payload)+'\n')
            process.stdin.flush()
            reply=json.loads(process.stdout.readline())
            if not reply['ok']:raise ValueError(reply.get('error'))
            assert reply['preview_accelerated']
            for filename in reply.get('paths',[]):assert Path(filename).is_file()
            return reply,round((monotonic()-start)*1000,3)
        try:
            reply,cold=req()
            sliders=[]
            for off in np.linspace(-1,1,11):
                _,t=req(cfg=dict(manual={'film_ev':float(off)}))
                sliders.append(t)
            print('cold',cold,'worker',sliders,flush=True)
            _,four=req(mode='compare')
            dark={}
            for name in ('p09','n10'):
                r,t=req(subject=name,mode='strips')
                assert len(r['strips'])==3 and len(r['paths'])==3
                dark[name]=r['strips']
                for idx,path in enumerate(r['paths']):
                    (HOME/'.work'/f'{name}-strip-{idx}.png').write_bytes(Path(path).read_bytes())
            dest=Path(tmp)/'photo.tif'
            _,t=req('p13',mode='export',target=str(dest),accelerated=True)
            saved=json.loads(Path(str(dest)+'.film.json').read_text())
            assert saved['export']['accelerated'] and sha256(dest)==saved['export']['sha256']
            a=tifffile.memmap(dest,mode='r')
            print('export',a.shape,t,flush=True)
            stat={'shape':list(a.shape),'export_ms':t,'new_preview_ms':cold,'warmed_previews_ms':sliders,
                  'warmed_p50_ms':float(np.median(sliders)),'four_views_ms':four,'strips':dark}
            dest2=Path(tmp)/'replay.tif'
            start=monotonic()
            subprocess.run([str(HOME/'film'),entries['p13']['path'],str(dest2),'--replay',str(dest)+'.film.json'],check=True)
            stat['replay_ms']=round((monotonic()-start)*1000,3)
            b=tifffile.memmap(dest2,mode='r')
            stat['replay_matches']=bool(np.array_equal(a,b))
            assert stat['replay_matches']
            (HOME/'results/desktop.json').write_text(json.dumps(stat,indent=2)+'\n')
            print('Accelerated TIFF replay',stat['replay_matches'],flush=True)
        finally:
            process.stdin.close()
            process.wait(timeout=15)

if __name__=='__main__':measure()
