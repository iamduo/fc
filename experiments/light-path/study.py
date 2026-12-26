"""Assemble the offline exposure study, keeping the profile tables out of Git."""
import base64
import json
from pathlib import Path

import optics

HERE = Path(__file__).resolve().parent
OUTPUT = HERE.parents[1] / 'output' / 'Film-Computer-Study.html'


def embedded(name):
    return 'data:image/webp;base64,' + base64.b64encode((HERE / name).read_bytes()).decode('ascii')


def build():
    model = optics.parameters()
    model['meshes'] = model['meshes'][:1]
    projection = json.loads((HERE / 'section.json').read_text())
    if len(projection) != 3 or any(len(points) != 4 for points in projection):
        raise ValueError('Expected four projected corners per emulsion')
    replacements = {
        '__STYLE__': (HERE / 'study.css').read_text(),
        '__STAGE__': embedded('section.webp'),
        '__SOURCE__': embedded('coast.webp'),
        '__MODEL__': json.dumps(model, separators=(',', ':'), allow_nan=False),
        '__FRAMES__': json.dumps(projection),
        '__OPTICS__': (HERE / 'optics.js').read_text(),
        '__STUDY__': (HERE / 'study.js').read_text(),
    }
    page = (HERE / 'study.html').read_text()
    for token, value in replacements.items():
        if page.count(token) != 1:
            raise ValueError(f'Expected exactly one {token}')
        page = page.replace(token, value)
    OUTPUT.parent.mkdir(exist_ok=True)
    OUTPUT.write_text(page)
    print(OUTPUT)


if __name__ == '__main__':
    build()
