import json,rawpy
from pathlib import Path
from PIL import Image
from io import BytesIO
for item in json.loads(Path('.work/inputs.json').read_text()):
    k=item['id']
    with rawpy.imread(item['path']) as r:
        try:
            thumb=r.extract_thumb()
            if thumb.format==rawpy.ThumbFormat.JPEG:
                im=Image.open(BytesIO(thumb.data))
                print(k,im.size,r.sizes.flip,im.getexif().get(274),len(thumb.data))
                Path('.work/'+k+'.jpg').write_bytes(thumb.data)
            else:print(k,'bitmap')
        except Exception as e:print(k,e)
