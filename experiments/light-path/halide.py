"""Bundle the grain close-up with the renderer's effective Portra record curves."""
import base64
import json
from pathlib import Path

import numpy as np

from filmcomputer import material, spectra

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / 'output' / 'Film-Computer-Halide.html'


def records():
    response = material._process('negative').film.sensitivity.T[::-1]
    # Isolated bands at equal incident power. Each record has its own peak.
    relative = response / response.max(axis=1, keepdims=True)
    np.testing.assert_array_equal(spectra.WAVELENGTH, np.arange(380, 781, 5))
    np.testing.assert_allclose(relative.max(axis=1), np.ones(3))
    assert relative.shape == (3, 81) and (relative >= 0).all()
    for layer, nm in enumerate([450, 540, 640]):
        assert relative[:, (nm-380)//5].argmax() == layer
    return dict(response=relative.tolist(), credit=(
        'Portra 400 sensitivities normalized per channel. Adapted from Spektrafilm 0.3.3 '
        '© 2026 Andrea Volpato https://github.com/andreavolpato/spektrafilm/tree/v0.3.3 '
        'under CC BY-SA 4.0 https://creativecommons.org/licenses/by-sa/4.0/'))


def build():
    page = (HERE / 'halide.html').read_text()
    chrome = (HERE / 'cinema.css').read_text().replace('#fc-emulsion', '#fc-halide')
    chrome = chrome.replace('#fc-shot', '#halide-shot')
    image = base64.b64encode((HERE / 'gelatin.webp').read_bytes()).decode('ascii')
    items = {
        '__STYLE__': chrome + (HERE / 'halide.css').read_text(),
        '__MODEL__': json.dumps(records(), separators=(',', ':'), allow_nan=False),
        '__IMAGE__': json.dumps('data:image/webp;base64,' + image),
        '__GRAIN__': (HERE / 'crystal.js').read_text(),
        '__EVENTS__': (HERE / 'photon.js').read_text(),
        '__PLAY__': (HERE / 'halide.js').read_text(),
    }
    for token, value in items.items():
        if page.count(token) != 1:
            raise ValueError(f'Expected exactly one {token}')
        page = page.replace(token, value)
    OUT.parent.mkdir(exist_ok=True)
    OUT.write_text(page)
    print(OUT)


if __name__ == '__main__':
    build()
