"""Revision 1 spatial diagnostics. Existing controls, no changes to stock defaults."""
import argparse
import json

import numpy as np
from scipy.optimize import brentq

from filmcomputer import material, optics, spectra
from filmcomputer.photo import REC709_TO_2020
from filmcomputer.types import Controls, SLIDES, STOCKS
from filmcomputer.versions import stock_revision
from research import stock_versions

GATE_MM = 36
PITCH = 6
SEED = 137
# Diffuse granularity, reported as 1000 times the density standard deviation.
# See Stock-texture.md for the test conditions and sources.
GRANULARITY = {'reversal': 8, 'provia100f': 8, 'velvia100': 8, 'kodachrome64': 10}
# Fixed slider values for the archived experiment. Never used by the renderer as defaults.
GRAIN_TRIAL = {'reversal': .79, 'provia100f': .75, 'velvia100': .91, 'kodachrome64': 1.16}


def record_trial():
    from research import visual_log
    stock_versions.check()
    for stock in GRAIN_TRIAL:
        if not stock_revision(stock, material.fingerprint(stock)).endswith('-v1'):
            raise ValueError('This experiment is for revision 1')
    return visual_log.record(
        visual_log.PRIVATE, 'Priority 2 · Slide grain settings',
        'Unreleased recipe experiment. Compare Grain 0.70 with E100 0.79, Provia 0.75, '
        'Velvia 0.91 and Kodachrome 1.16. Estimates from a 48 µm aperture simulation. '
        'Use native crops. Diffusion, halation and the stock profiles stay fixed.',
        grain_trial=GRAIN_TRIAL)


def aperture(pitch):
    """48 µm circular aperture. Area average the transmission before taking log."""
    n = 48 // pitch
    if n * pitch != 48:
        raise ValueError('Pitch must divide 48 µm')
    samples = 16
    axis = (np.arange(n * samples) + .5) * pitch / samples - 24
    disk = axis[:, None]**2 + axis**2 <= 24**2
    weights = disk.reshape(n, samples, n, samples).mean(axis=(1, 3))
    return weights / weights.sum()


def density_setup(stock):
    # A D50/CIE Y readout is a proxy for diffuse visual densitometry. Keep base.
    p = material._process(stock)
    film = p.film
    cmf, _, d50 = spectra._cie()
    weights = cmf[:, 1] * d50
    weights = weights / weights.sum() * 10.**(-film.base)
    maximum = film.develop(np.full((1, 3), film.hi if p.paper else film.lo))[0]

    def dye(ev):
        incident = np.full((1, 3), .18 * 2**ev)
        return material._density(incident, p, Controls(), np.zeros(2))[0]

    def density(values):
        return -np.log10(10.**(-values @ film.dye) @ weights)

    minimum = density(dye(-16 if p.paper else 16))
    target = 1. + (minimum if stock == 'provia100f' else 0.)
    ev = brentq(lambda stop: density(dye(stop)) - target, -16, 16)
    return dye(ev), maximum, weights, target


def flat_field(stock, pitch=PITCH, seed=SEED, amount=1., count=64):
    """Read a count × count array of non-overlapping apertures, excluding borders."""
    dye, maximum, weights, target = density_setup(stock)
    kernel = aperture(pitch)
    n = len(kernel)
    size = (count + 2) * n
    field = np.broadcast_to(dye, (size, size, 3)).astype('f')
    optics._granulate(field, pitch, optics.PROPERTIES[stock], seed, amount, maximum)
    sample = field[n:-n, n:-n].reshape(-1, 3)
    clipped = np.mean((sample < 0) | (sample > maximum))
    film = material._process(stock).film
    transmission = np.empty(len(sample))
    for i in range(0, len(sample), 16384):
        a = np.clip(sample[i:i+16384], 0, maximum)
        transmission[i:i+len(a)] = 10.**(-a @ film.dye) @ weights
    reads = np.einsum('ijkl,jl->ik', transmission.reshape(count, n, count, n), kernel)
    densities = -np.log10(reads)
    return dict(target=float(target), rms=float(1000 * np.std(densities, ddof=1)),
                drift=float(densities.mean() - target), clipped=float(clipped))


def edge(stock):
    """Small neutral step at the meter reading. Include the development response."""
    width = GATE_MM * 1000 // PITCH
    line = np.where(np.arange(width) < width//2, .18 * .92, .18 * 1.08)
    rgb = np.broadcast_to(line[None, :, None], (3, width, 3))
    output = material.render(rgb, stock, gate_mm=GATE_MM, diffusion=1., seed=SEED)
    y = output[1] @ spectra.SRGB_TO_XYZ[1]
    step = (y-y[0]) / (y[-1]-y[0])
    center = width // 2
    def crossing(level):
        i = int(np.flatnonzero(step >= level)[0])
        return i - 1 + (level-step[i-1]) / (step[i]-step[i-1])
    return dict(width_um=float(PITCH*(crossing(.9)-crossing(.1))),
                retained=float(step[center]-step[center-1]),
                overshoot=float(max(0, step.max()-1, -step.min())))


def colored_lights(stock):
    """Unclipped sources in a dark field. Measure excess display light in a ring."""
    width = GATE_MM * 1000 // PITCH
    mid = 160
    sites = np.arange(1, 5) * (width // 5)
    colors = np.vstack((np.eye(3), np.ones(3))) @ REC709_TO_2020.T
    rgb = np.full((2*mid+1, width, 3), .18/32, dtype='f')
    rgb[mid, sites] += colors * (.18 * 512)
    output = material.render(rgb, stock, halation=1., gate_mm=GATE_MM, seed=SEED)
    baseline = material.forward(rgb[0, 0], stock)
    y, x = np.mgrid[-16:17, -16:17]
    radius = np.hypot(x, y) * PITCH
    ring = (radius >= 24) & (radius <= 96)
    return {name: (100*(output[mid+y[ring], site+x[ring]].astype(float).mean(axis=0)
                        - baseline)).tolist()
            for name, site in zip(('red', 'green', 'blue', 'white'), sites)}


def measure():
    stock_versions.check()
    result = {}
    for stock in sorted(STOCKS):
        revision = stock_revision(stock, material.fingerprint(stock))
        if not revision.endswith('-v1'):
            raise ValueError('This comparison requires the revision 1 baseline')
        row = result[stock] = dict(revision=revision, edge=edge(stock), rings=colored_lights(stock))
        if stock == 'neutral':
            continue
        row['flat'] = flat_field(stock)
        if stock in SLIDES.values():
            row['published'] = GRANULARITY[stock]
            fit = [flat_field(stock, pitch=3, seed=s)['rms'] for s in (137, 138, 139)]
            row['fit'] = fit
            row['setting'] = round(float(.7 * GRANULARITY[stock] / np.mean(fit)), 2)
            for pitch in (2, 6):
                row[f'check_{pitch}um'] = {
                    name: flat_field(stock, pitch, seed=140, amount=amount)
                    for name, amount in (('standard', .7), ('trial', GRAIN_TRIAL[stock]))}
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--record-trial', action='store_true',
                        help='Append standard crops plus the four experimental slider settings')
    if parser.parse_args().record_trial:
        print(record_trial())
    else:
        print(json.dumps(measure(), indent=2, allow_nan=False))
