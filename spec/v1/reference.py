"""Regenerate the normative E100 data and synthetic answers using frozen Film Computer."""
import argparse
from dataclasses import asdict
import hashlib
import json
from pathlib import Path
from unittest.mock import patch

import numpy as np
from filmcomputer import catalog, detail, filters, material, optics, slide_view, spectra
from filmcomputer.darkroom import Finish, Recipe, Settings
from filmcomputer.photo import Photo
from filmcomputer.types import Controls

HERE = Path(__file__).resolve().parent
PIN = json.loads((HERE.parent / 'e100.reference.json').read_text())
PLAIN = dict(film_ev=0, warmth=0, tint=0, filter=None, gate_mm=36, diffusion=0, halation=0, grain=0, seed=137)
CREDIT = ('E100 data adapted by Film Computer from Spektrafilm 0.3.3 © 2026 Andrea Volpato, '
          'https://github.com/andreavolpato/spektrafilm · CC BY-SA 4.0 '
          'https://creativecommons.org/licenses/by-sa/4.0/ · CIE data via Colour 0.4.7.')


def stock():
    path = material._path('kodak_ektachrome_100')
    if hashlib.sha256(path.read_bytes()).hexdigest() != PIN['profile']['sha256']:
        raise ValueError('Unexpected E100 input profile')
    for mode, digest in PIN['renderers'].items():
        if Settings('reversal', False, slide_view=mode).renderer != digest:
            raise ValueError(f'Unrecognized Film Computer reference for {mode}')
    p = catalog.process('reversal')
    knots = p.film.curves[0].x
    d55 = spectra._cie()[1]
    return dict(model='fc/slide-1', id='E100', revision=1, name='Kodak Ektachrome E100', iso=100,
                balance='daylight', credit=CREDIT, sensitivity=p.film.sensitivity.T,
                process=dict(id='E-6', revision=1, stock='E100', stock_revision=1,
                             knots=knots, curves=np.array([c(knots) for c in p.film.curves]),
                             offsets=p.offsets, correction=p.correction, strength=p.strength),
                optic=asdict(catalog.optic('reversal')), base=p.film.base, dye=p.film.dye,
                views={v: slide_view.for_view(p, v).view for v in slide_view.VIEWS},
                adapter=dict(d55=d55 / d55.sum(), observer=spectra.observer(d55, spectra.RGB_TO_XYZ),
                             filters={k: filters.transmission(k) for k in filters.CODES}))


def run(rgb, settings):
    '''Collect stage values, then compare every output with a normal recipe render.'''
    ctl = Controls(settings['film_ev'], 0., settings['warmth'], settings['tint'])
    bias = np.array([ctl.warmth, ctl.tint])
    flt = settings['filter']
    f = Finish(**{k: settings[k] for k in asdict(Finish())})
    photo = Photo(Path('Synthetic'), 'synthetic', rgb, {}, 0.)
    p = catalog.process('reversal')
    table = (filters.exposure(p.film.sensitivity, flt) if flt else catalog.table('reversal', 0))
    x = spectra.expose(np.maximum(rgb.reshape(-1, 3), 0.), table)
    sampled = any((f.diffusion, f.grain, f.halation))
    stages = {'exposure': x.copy()}
    if sampled:
        # Observe the actual reference path without reimplementing spatial operations.
        def record(original, key):
            def wrapper(a, *args):
                stages[key] = a.copy()
                return original(a, *args)
            return wrapper
        cfg = Settings('reversal', False, finish=f, manual=ctl, filter_81c=flt == '81C',
                       lens_filter=flt if flt != '81C' else None, slide_view='lightbox')
        recipe = Recipe(photo.digest, cfg.renderer, 0., cfg, Controls(), '{}')
        with patch.object(material, '_density', record(material._density, 'scattered')), \
             patch.object(catalog, 'paper_finish', record(catalog.paper_finish, 'dyes')):
            detail.native_crop(photo, recipe, 0, 0, rgb.shape[1], rgb.shape[0])
    else:
        stages['scattered'] = x
        stages['dyes'] = material._density(x, p, ctl, bias)
    d = stages['dyes']
    stages['transmission'] = 10. ** -(p.film.base + d @ p.film.dye)
    for mode in slide_view.VIEWS:
        cfg = Settings('reversal', False, finish=f, manual=ctl, filter_81c=flt == '81C',
                       lens_filter=flt if flt != '81C' else None, slide_view=mode)
        job = Recipe(photo.digest, cfg.renderer, 0., cfg, Controls(), '{}')
        actual = job.full_frame(photo).reshape(-1, 3)
        stages[mode] = material._finish(d, slide_view.for_view(p, mode), ctl, bias)
        np.testing.assert_allclose(actual, stages[mode], rtol=0, atol=1e-7)
    return stages


def chart(width, height):
    y, x = np.indices((height, width))
    rgb = np.stack((x % 17 / 32, y % 13 / 16, (x + y) % 11 / 16), axis=-1)
    rgb[:, width // 2:] *= .125
    rgb[height // 2, width // 2] = [32., 9., 2.]
    rgb[0, 0] = [4., 1., .2]
    return rgb


def vectors():
    cases = []
    def add(name, rgb, positions, **overrides):
        settings = PLAIN | overrides
        stages = run(rgb, settings)
        probes = []
        for x, y in positions:
            i = y * rgb.shape[1] + x
            samples = {k: np.round(v[i] if k != 'transmission' else v[i, [14,34,54]], 12)
                       for k, v in stages.items()}
            probes.append(dict(x=x, y=y, **samples))
        cases.append(dict(name=name, width=rgb.shape[1], height=rgb.shape[0],
                          input=rgb[0,0] if rgb.size == 3 else 'chart', settings=settings, probes=probes))
    def point(name, rgb, **kw):
        add(name, np.array([[rgb]], float), [(0,0)], **kw)
    for ev in range(-2, 3):
        point('Gray ' + str(ev), [.18]*3, film_ev=ev)
    point('Red', [.42,.09,.04])
    point('Blue', [.07,.25,.45])
    point('Black', [-.2,0,0])
    point('Shoulder', [1e5,1e5,1e5], film_ev=3)
    point('Toe', [1e-9,1e-9,1e-9], film_ev=-3)
    for name, rgb in [('R',[1,0,0]), ('G',[0,1,0]), ('B',[0,0,1]), ('Inset',[35,1,0]),
                      ('Upper',[.11,.17,.83]), ('Lower',[.23,.19,.61])]:
        point(name, rgb)
    for k in filters.CODES:
        point(k, [.16,.28,.49], filter=k, warmth=.09, tint=-.07, film_ev=-.35)
    for name, width, height, options in [
        ('Diffusion', 73, 19, dict(diffusion=1.8)),
        ('Return', 149, 5, dict(halation=2)),
        ('Grain', 37, 53, dict(grain=1, seed=0)),
        ('Together', 257, 9, dict(halation=.8, diffusion=1.1, grain=1.3, filter='81C',
                                 seed=4294967295, warmth=-.6, tint=.45, film_ev=.7)),
        ('Fine', 2049, 3, dict(grain=1, halation=1, diffusion=1)),
        ('Large', 4097, 1, dict(grain=2, halation=2, diffusion=2, filter='85B', seed=91)),
    ]:
        x, y = width//2, height//2
        add(name, chart(width, height), [(0,0),(1,0),(x-1,y),(x,y),(x+1,y),(x+5,y),(width-1,height-1)],
            gate_mm=8, **options)
    return dict(model='fc/slide-1', stock='E100', revision=1, reference=PIN['reference'],
                profile_sha256=PIN['profile']['sha256'], renderers=PIN['renderers'],
                cases=cases)


def encode(value):
    # Keep spectral rows and arrays easy to view in a text editor.
    def pretty(v, level=0):
        if isinstance(v, np.ndarray):
            v = v.tolist()
        if isinstance(v, tuple):
            v = list(v)
        if isinstance(v, (list, dict)) and v:
            if isinstance(v, list) and not isinstance(v[0], (list, dict)):
                items = [', '.join(json.dumps(x, allow_nan=False) for x in v[i:i+8]) for i in range(0,len(v),8)]
                if len(items) == 1:
                    return '[' + items[0] + ']'
            elif isinstance(v, list):
                items = [pretty(x, level+1) for x in v]
            else:
                items = [json.dumps(k)+': '+pretty(x, level+1) for k,x in v.items()]
            pad = '\n' + '  '*level
            sep = pad + '  '
            brackets = '[]' if isinstance(v, list) else '{}'
            return brackets[0]+sep+(','+sep).join(items)+pad+brackets[1]
        return json.dumps(v, ensure_ascii=False, allow_nan=False)
    return pretty(value) + '\n'


def compare(a, b):
    if isinstance(a, dict):
        if a.keys() != b.keys():
            raise ValueError('Fields differ')
        for key in a:
            compare(a[key], b[key])
    elif isinstance(a, list) and a and isinstance(a[0], dict):
        for x, y in zip(a, b, strict=True):
            compare(x, y)
    elif isinstance(a, list):
        np.testing.assert_allclose(a, b, atol=1e-11, rtol=1e-12)
    elif a != b:
        raise ValueError((a,b))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true', help='emit candidate data outside the frozen edition')
    args = parser.parse_args()
    for name, obj in [('E100.json',stock()), ('vectors.json',vectors())]:
        s = encode(obj)
        if args.write:
            out = HERE.parents[1] / '.work/slide1'
            out.mkdir(parents=True, exist_ok=True)
            (out/name).write_text(s)
            print('Wrote', out/name)
        else:
            compare(json.loads(s), json.loads((HERE/name).read_text()))
            print('Film Computer matches', name)
