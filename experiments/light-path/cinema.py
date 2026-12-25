"""Build the offline film and its two portable models in the ignored output folder."""
import base64
import json
from pathlib import Path

import cinema_data
import film_model

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / 'output'


def build():
    OUT.mkdir(exist_ok=True)
    images = {}
    for name in ('coast', 'negative0', 'print0', 'dyes', 'records'):
        encoded = base64.b64encode((HERE / (name + '.webp')).read_bytes()).decode('ascii')
        images[name] = 'data:image/webp;base64,' + encoded

    page = (HERE / 'cinema.html').read_text()
    items = {
        '__STYLE__': (HERE / 'cinema.css').read_text(),
        '__MODEL__': json.dumps(cinema_data.parameters(), separators=(',', ':'), allow_nan=False),
        '__SOURCES__': json.dumps(images),
        '__GATE__': (HERE / 'gate.js').read_text(),
        '__LIGHT__': (HERE / 'light.js').read_text(),
        '__PAINT__': (HERE / 'paint.js').read_text(),
        '__PAPER__': (HERE / 'paper.js').read_text(),
        '__PLAY__': (HERE / 'cinema.js').read_text(),
    }
    for token, contents in items.items():
        if page.count(token) != 1:
            raise ValueError(f'Expected exactly one {token}')
        page = page.replace(token, contents)
    target = OUT / 'Film-Computer-Cinema.html'
    target.write_text(page)
    print(target)
    for name, developed in [('Cinema-Portra', False), ('Cinema-Portra-Dyes', True)]:
        target = OUT / (name + '.glb')
        film_model.build(HERE, target, developed)
        print(target)


if __name__ == '__main__':
    build()
