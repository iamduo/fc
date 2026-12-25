"""Check the published E100 patches with Film Computer and build a local offline sheet."""
import base64
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

import numpy as np

from filmcomputer import catalog, material, slide_view, spectra
from filmcomputer.darkroom import PLAIN, Settings
from filmcomputer.types import Controls

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
OUTPUT = ROOT / '.work' / 'e100'
STOCK = 'reversal'


def reference(rgb, ev, probe_nm):
    # One development, two observers. No RAW decoder, metering, spatial effects or Lab Tech.
    p = catalog.process(STOCK)
    controls = Controls(film_ev=ev)
    bias = np.zeros(2)
    x = spectra.expose(np.array([rgb], float), catalog.table(STOCK, 0))
    d = material._density(x, p, controls, bias)
    transmission = 10. ** -(p.film.base + d[0] @ p.film.dye)
    bands = [spectra.WAVELENGTH.tolist().index(nm) for nm in probe_nm]
    result = dict(dyes=d[0], transmission=transmission[bands])
    for view in slide_view.VIEWS:
        result[view] = material._finish(d, slide_view.for_view(p, view), controls, bias)[0]
    return result


def verify(spec):
    path = material._path('kodak_ektachrome_100')
    if hashlib.sha256(path.read_bytes()).hexdigest() != spec['profile']['sha256']:
        raise ValueError('E100 profile differs from the pinned Spektrafilm data')
    for view in slide_view.VIEWS:
        cfg = Settings('reversal', False, finish=PLAIN, slide_stock='ektachrome100', slide_view=view)
        if cfg.renderer != spec['renderers'][view]:
            raise ValueError(f'Film Computer {view} differs from the pinned reference')
    for test in spec['checks']:
        for field, actual in reference(test['rgb'], test['ev'], spec['probe_nm']).items():
            np.testing.assert_allclose(actual, test[field], atol=spec['tolerance'], rtol=0,
                                       err_msg=f"{test['rgb']} at {test['ev']} EV, {field}")
    print(f"Film Computer verified {len(spec['checks'])} patches in both views")


def parameters():
    p = catalog.process(STOCK)
    return dict(n=spectra.N, mesh=catalog.table(STOCK, 0).ravel(), offsets=p.offsets,
                strength=p.strength, knots=p.film.curves[0].x, curves=[c.c for c in p.film.curves],
                wave_nm=spectra.WAVELENGTH, dye=p.film.dye, base=p.film.base, luma=spectra.SRGB_TO_XYZ[1],
                views={v: slide_view.for_view(p, v).view for v in slide_view.VIEWS})


def build():
    spec = json.loads((HERE / 'e100.reference.json').read_text())
    verify(spec)
    OUTPUT.mkdir(parents=True, exist_ok=True)
    # Ship the model inputs with the local example. Keep profile-derived arrays out of Git.
    pack = json.dumps(dict(**spec, data=parameters()), default=lambda a: a.tolist(),
                      separators=(',', ':'), allow_nan=False)
    (OUTPUT / 'E100.json').write_text(pack)
    shutil.copyfile(HERE / 'model.js', OUTPUT / 'model.js')
    subprocess.run(['node', OUTPUT / 'model.js', OUTPUT / 'E100.json'], check=True)
    subprocess.run(['node', HERE / 'check.cjs', OUTPUT / 'E100.json'], check=True)
    sample = ROOT / 'experiments/light-path/coast.webp'
    if shutil.which('cwebp'):
        subprocess.run(['cwebp', '-quiet', '-resize', '960', '640', '-q', '83', str(sample),
                        '-o', str(OUTPUT / 'sample.webp')], check=True)
        sample = OUTPUT / 'sample.webp'
    html = (HERE / 'sheet.html').read_text()
    for token, value in [('__STOCK__', pack.replace('<', r'\u003c')),
                         ('__MODEL__', (HERE / 'model.js').read_text()),
                         ('__SHEET__', (HERE / 'sheet.js').read_text()),
                         ('__SAMPLE__', base64.b64encode(sample.read_bytes()).decode())]:
        if html.count(token) != 1:
            raise ValueError(f'Expected one {token} in sheet.html')
        html = html.replace(token, value)
    (OUTPUT / 'E100.html').write_text(html)
    print(OUTPUT / 'E100.html')


if __name__ == '__main__':
    build()
