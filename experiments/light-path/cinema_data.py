"""Precompute three Portra 400 exposures for a self-contained 81-band animation."""
import json
from pathlib import Path
import subprocess

import numpy as np
from PIL import Image

import optics

HERE = Path(optics.__file__).resolve().parent
POINTS = [('Sea', .14, .54), ('Paint', .562, .69), ('Sky', .79, .09)]


def _compact(values):
    """Preserve small but nonzero bands while trimming the inline payload."""
    if isinstance(values, list):
        return [_compact(v) for v in values]
    if isinstance(values, dict):
        return {k: _compact(v) for k, v in values.items()}
    return float(f'{values:.6g}') if isinstance(values, float) else values


def parameters():
    """Use the exact source pixels, neutral shoulder and D55 prior of spectrum.js."""
    with Image.open(HERE / 'coast.webp') as source:
        photo = source.convert('RGB')
        probes = [photo.getpixel((int(.5+x*(photo.width-1)), int(.5+y*(photo.height-1))))
                  for _, x, y in POINTS]
    model = optics.parameters()
    script = """
    const {model, probes} = JSON.parse(require('node:fs').readFileSync(0, 'utf8'));
    const film = require('./optics.js')(model);
    process.stdout.write(JSON.stringify(probes.map(rgb => film.trace(rgb, 0))));
    """
    result = subprocess.run(['node', '-e', script], cwd=HERE, check=True, text=True,
                            input=json.dumps(dict(model=model, probes=probes)), stdout=subprocess.PIPE)
    traces = json.loads(result.stdout)
    film = model['film']
    data = dict(wave=list(range(380, 781, 5)), lamp=model['lamp'], sensitivity=film['sensitivity'],
                base=(10. ** -np.array(film['base'])).tolist(), samples=[], credit=model['credit'])
    for (label, x, y), trace in zip(POINTS, traces, strict=True):
        # The engine uses CMY coefficients. Here light meets Y, M, C, then the base.
        # Factors can exceed one because fitted spectra are relative to the base.
        density = np.array(trace['dyes'])[:, None] * film['absorption']
        layers = (10. ** -density[::-1]).tolist()
        sample = {k: trace[k] for k in ('input', 'power', 'contributions', 'exposure', 'dyes',
                                         'transmission', 'transmitted', 'paperExposure',
                                         'negative', 'print')}
        sample.update(label=label, x=x, y=y, layers=layers)
        data['samples'].append(sample)

    data = _compact(data)
    # Check the compact numbers that the browser will actually multiply.
    for sample, trace in zip(data['samples'], traces, strict=True):
        transmission = np.prod(sample['layers'], axis=0) * data['base']
        received = transmission * data['lamp']
        response = np.array(data['sensitivity']) * sample['power']
        response /= (np.array(data['sensitivity']) @ model['d55'])[:, None]
        paper = np.array(model['paper']['sensitivity']) @ received
        for key, actual in [('transmission', transmission), ('transmitted', received),
                            ('contributions', response), ('exposure', response.sum(axis=1)),
                            ('paperExposure', paper)]:
            np.testing.assert_allclose(actual, trace[key], rtol=2e-5, atol=1e-14, err_msg=key)
    return data


if __name__ == '__main__':
    print(json.dumps(parameters(), separators=(',', ':'), allow_nan=False))
