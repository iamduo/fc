"""Describe within-sheet differences only. Do not interpret these as preferences."""
from pathlib import Path
import json
import numpy as np
import colour
import OpenImageIO as oiio

private = Path('private')
key = json.loads((private/'key.json').read_text())
def lab(cond):
    image = oiio.ImageBuf('Review/images/'+cond['id']+'.png')
    rgb = image.get_pixels(oiio.FLOAT)[2::5,2::5]
    assert not image.has_error
    return colour.XYZ_to_Lab(colour.sRGB_to_XYZ(rgb))

records = []
for row in key['photos']:
    baseline = lab(row['negative'][2][0])
    for group in row['negative']:
        c = group[0]
        if not c['ev']:
            continue
        change = colour.delta_E(baseline,lab(c),method='CIE 2000')
        assert np.isfinite(change).all()
        records.append(dict(scene=row['scene'],filmEV=c['ev'],median=float(np.median(change)),
                            p95=float(np.percentile(change,95))))
assert len(records)==48
summary = {'method':'CIEDE2000, D65, encoded sRGB PNG decoded to Lab. One pixel per 5 by 5 region. Each exposure against its untrimmed control.', 'records':records}
for mag in (.5,1):
    subset = [x for x in records if abs(x['filmEV'])==mag]
    stats = {k:[round(float(x),3) for x in np.percentile([x[k] for x in subset],[0,50,100])] for k in ('median','p95')}
    summary[str(mag)] = stats
    print(mag,'EV  min / median / max of 24 comparisons',stats,flush=True)
(private/'differences.json').write_text(json.dumps(summary,indent=2)+'\n')
