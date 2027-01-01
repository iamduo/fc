"""Assemble local development sources. Never read private collections or reserved test rolls."""
import csv, json, os
from pathlib import Path
from filmcomputer.photo import load, sha256, Photo
import numpy as np

HOME = Path(__file__).resolve().parents[1]
LAB = Path(os.environ.get('FC_LAB', HOME / '.work/lab'))
NOTES = LAB.parent/'Docs/RD/Notes'
CACHE = HOME/'.work/cache'
def roll():
    pilot={r['sha256'] for r in json.loads((HOME/'phase0a/private/sources.json').read_text())}
    selected={}
    for study,file,folder in (
        ('2026-12-14-rendering-prototype','PublicScenes.tsv','FilmComputerPublicRAWs'),
        ('2026-12-14-project-emulsion','Roll.tsv','FilmComputerPublicRAWs'),
        ('2026-12-14-original-color','MoreScenes.tsv','OriginalColor-III/raw'),
        ('2026-12-15-inverse-transparency','fresh.tsv','InverseTransparency/fresh/raw')):
        for r in csv.DictReader((NOTES/study/file).open(),delimiter='\t'):
            key=r['scene']
            path=LAB/folder/r['input']
            if key[0]=='n': path=next((LAB/folder).glob(key+'.*'))
            if not path.exists():raise FileNotFoundError(path)
            selected[key]=dict(id=key,path=str(path),title=r['subject'],source=r['url'],
                               credit=r['credit'],license=r['license'],sha256=r['sha256'],pilot=r['sha256'] in pilot)
    seen={r['sha256'] for r in selected.values()}
    topics={r['source'].rstrip('/').split('/')[-1] for r in selected.values()}
    audit=LAB/'AuditRAWs'
    for r in json.loads((audit/'manifest.json').read_text()):
        if len(selected)>=60:break
        p=audit/Path(r['file']).name
        if not p.exists():continue
        digest=sha256(p)
        if digest in seen or str(r['topic_id']) in topics:continue
        key='a'+r['slot'][:2]
        selected[key]=dict(id=key,path=str(p),title=r['title'],source=r['thread_url'],
                          credit=None,license=r['license'],sha256=digest,pilot=False)
        seen.add(digest)
    assert len(seen)==len(selected)==60,(len(seen),len(selected))
    assert sum(r['pilot'] for r in selected.values())==12
    return selected

def cached(entry,edge=960):
    name=CACHE/(entry['sha256']+f'-{edge}')
    archive=name.with_suffix('.npy')
    details=name.with_suffix('.json')
    if archive.exists() and details.exists():
        stored=json.loads(details.read_text())
        if not stored['info'].get('bayer_chroma_clean'):
            return Photo(Path(entry['path']),entry['sha256'],np.load(archive,mmap_mode='r'),stored['info'],stored['anchor'])
    # Historical study inputs and legacy sample recipes use metered, unfiltered RAWs.
    photo=load(entry['path'],edge=edge,expected=entry['sha256'],auto_exposure=True,
               bayer_chroma_clean_enabled=False)
    np.save(archive,photo.rgb)
    details.write_text(json.dumps({'info':photo.info,'anchor':photo.anchor}))
    return photo

def prepare(entry):
    p=cached(entry)
    return entry['id'],round(p.anchor,2),list(p.rgb.shape)

if __name__=='__main__':
    import concurrent.futures
    images=roll()
    CACHE.mkdir(exist_ok=True,parents=True)
    (CACHE/'sources.json').write_text(json.dumps(images,indent=2,ensure_ascii=False))
    with concurrent.futures.ProcessPoolExecutor(max_workers=3) as pool:
        for desc in pool.map(prepare,images.values()):print(*desc,flush=True)
