"""Verify the double-precision model and package a single offline spectral tour."""
import base64
import json
from pathlib import Path

import optics

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / 'output' / 'Film-Computer-Spectrum.html'


def build():
    optics.verify()
    html = (HERE / 'spectrum.html').read_text()
    replacements = {
        '__STYLE__': (HERE / 'spectrum.css').read_text(),
        '__OPTICS__': (HERE / 'optics.js').read_text(),
        '__DRAW__': (HERE / 'beam.js').read_text(),
        '__TOUR__': (HERE / 'spectrum.js').read_text(),
        '__PARAMETERS__': json.dumps(optics.parameters(), allow_nan=False, separators=(',', ':')),
        '__PICTURE__': 'data:image/webp;base64,' + base64.b64encode((HERE / 'coast.webp').read_bytes()).decode(),
    }
    for token, value in replacements.items():
        if html.count(token) != 1:
            raise ValueError(f'Expected exactly one {token} in the HTML template')
        html = html.replace(token, value)
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(html)
    print(OUT)


if __name__ == '__main__':
    build()
