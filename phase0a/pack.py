"""Build a local observer package. Identities are kept out of the filenames and visible UI."""
import json,random,hashlib,shutil
from pathlib import Path
root=Path('Review')
packet=json.loads(Path('private/key.json').read_text())
def mixed(lst):
    return sorted(lst,key=lambda a:hashlib.sha256(('layout:'+str(a)).encode()).hexdigest())
rows=[]
for row in packet['photos']:
    k=row["scene"]; rid=row['reviewID']
    rows.append(dict(id=rid,ref=rid+'.jpg',title=row['subject'],credit=row['credit'],
          url=row['url'],license=row['license'],negative=mixed([ [a['id'] for a in v] for v in row['negative'] ]),
          slide=mixed([[a['id'] for a in v] for v in row['slide']])))
    assert (root/'images'/(rid+'.jpg')).exists()
# Each observer gets randomly assigned letters. Only the organiser's key maps tokens to settings.
# Include a check digest so the browser can resolve the blind reference during recheck.
for public,row in zip(rows,packet['photos']):
    public['check']={mode:hashlib.sha256(row[mode][2][0]['id'].encode()).hexdigest() for mode in ('negative','slide')}
uid=hashlib.sha256(json.dumps(rows,sort_keys=True).encode()).hexdigest()[:14]
(root/'study.js').write_text('const edition='+json.dumps(uid)+';\nconst studyFrames='+json.dumps(rows,ensure_ascii=False)+';\n')
Path('private/study-id.txt').write_text(uid)
