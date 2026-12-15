"""Use only licensed, previously registered development scenes."""
import json, csv, hashlib, os
from pathlib import Path
root = Path(os.environ['LAB_ROOT'])
cache = root/'.pocketlab-local'
study = root/'Docs/RD/Notes/2026-12-14-rendering-prototype'
index={}
for source in (study/'PublicScenes.tsv',study/'OrdinaryScenes.tsv',study.parent/'2026-12-14-project-emulsion/Roll.tsv'):
    for row in csv.DictReader(source.open(), delimiter='\t'):
        index[row['scene']]=row
selection="p09 p05 p03 n07 p02 p26 p21 n10 p22 p12 p28 p31".split()
assert len({index[k]['url'] for k in selection})==12
rows=[];inputs=[]
for k in selection:
    r=index[k]
    original=cache/('FilmComputerPublicRAWs' if k.startswith('p') else 'OriginalColor-III/raw')/r['input']
    assert r['license']=='https://creativecommons.org/licenses/by-sa/4.0/', (k,r['license'])
    assert hashlib.sha256(original.read_bytes()).hexdigest()==r['sha256'],k
    rows.append({name:r[name] for name in ('scene','subject','input','credit','license','url','sha256','width','height')})
    inputs.append(dict(id=k,path=str(original)))
assert len({r['sha256'] for r in rows})==12
Path('private/sources.json').write_text(json.dumps(rows,indent=2,ensure_ascii=False))
Path('.work/inputs.json').write_text(json.dumps(inputs))
