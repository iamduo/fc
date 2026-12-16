"""Fit and independently check the opt-in film grain experiment."""
import argparse
import json
from statistics import mean

import numpy as np
from scipy.optimize import brentq

from filmcomputer import grain_sampling, grain_v2, material, optics
from filmcomputer.types import Controls
from research.stock_texture import GRANULARITY, aperture, density_setup


def measure(stock, pitch, seed, amount, *, density=None, count=48, legacy=False, unscaled=False):
    """Bin transmission onto a common 6 µm grid, then read 48 µm circular apertures."""
    dye, maximum, weights, target = density_setup(stock)
    process = material._process(stock)
    if density is not None:
        def dye_at(ev):
            incident = np.full((1, 3), .18 * 2.**ev)
            return material._density(incident, process, Controls(), np.zeros(2))[0]

        def error(ev):
            return -np.log10(10.**(-dye_at(ev) @ process.film.dye) @ weights) - density

        dye = dye_at(brentq(error, -16, 16))
        target = density
    n, factor = 48 // pitch, 6 // pitch
    size = (count + 2) * n
    field = np.broadcast_to(dye, (size, size, 3)).astype('f')
    if legacy:
        optics._granulate(field, pitch, optics.PROPERTIES[stock], seed, amount, maximum)
    else:
        renderer = grain_sampling if unscaled else grain_v2
        renderer.add_noise(field, (0, 0), field.shape[:2], stock, seed, amount, pitch, maximum)
    sample = field[n:-n, n:-n].reshape(-1, 3)
    clipped = np.mean((sample < 0) | (sample > maximum))
    transmission = np.empty(len(sample))
    for i in range(0, len(sample), 16384):
        a = np.clip(sample[i:i+16384], 0, maximum)
        transmission[i:i+len(a)] = 10.**(-a @ process.film.dye) @ weights
    grid = transmission.reshape(count*8, factor, count*8, factor).mean(axis=(1, 3))
    reads = np.einsum('ijkl,jl->ik', grid.reshape(count, 8, count, 8), aperture(6))
    densities = -np.log10(reads)
    return dict(rms=float(1000*np.std(densities, ddof=1)),
                drift=float(densities.mean()-target), clipped=float(clipped))


def fit_scales():
    return {s: round(g / mean(measure(s, 3, seed, 1., unscaled=True, count=80)['rms']
                              for seed in (137, 138, 139)), 5)
            for s, g in GRANULARITY.items()}



def compare(stock, amount, density, legacy=False, *, unscaled=False):
    results = []
    for pitch in (2, 6):
        samples = [measure(stock, pitch, seed, amount, density=density, legacy=legacy, unscaled=unscaled)
                   for seed in (141, 142, 143)]
        results.append({key: mean(s[key] for s in samples) for key in samples[0]})
    fine, coarse = results
    return dict(stock=stock, amount=amount, density=density, legacy=legacy,
                fine=fine, coarse=coarse, change=coarse['rms']/fine['rms']-1.)


def check():
    rows = []
    for stock in GRANULARITY:
        for amount, density, legacy in ((.7, None, True), (.7, None, False), (1., None, False),
                                        (.7, .4, False), (.7, 2., False)):
            row = compare(stock, amount, density, legacy)
            print(json.dumps(row), flush=True)
            if not legacy:
                rows.append(row)
    for stock in ('negative', 'original'):
        row = compare(stock, .7, None)
        print(json.dumps(row), flush=True)
        rows.append(row)
    if max(abs(row['change']) for row in rows) >= .05:
        raise ValueError('Grain differs by at least 5% between resolutions')
    for amount in (.7, 1.):
        for pitch in ('fine', 'coarse'):
            ratios = [row[pitch]['rms'] / (amount*GRANULARITY[row['stock']]) for row in rows
                      if row['density'] is None and row['amount'] == amount and row['stock'] in GRANULARITY]
            if max(abs(v-1) for v in ratios) >= .05 or max(ratios)/min(ratios) >= 1.05:
                raise ValueError('Absolute or relative slide granularity misses its target')


def check_sampling():
    """Check the new default in isolation, without experimental strength fits."""
    for stock in (*GRANULARITY, 'negative', 'original'):
        for density in ((.4, None, 2.) if stock in GRANULARITY else (None,)):
            row = compare(stock, .7, density, unscaled=True)
            print(json.dumps(row), flush=True)
            if not abs(row['change']) < .05:
                raise ValueError('Area sampling differs by at least 5% between resolutions')


def compare_preview(stock_params, gate, edge, *, ev=0., seed=137, stock_grain=False, area_grain=True):
    """Compare the interactive render to the same native patch resized for proof."""
    from dataclasses import replace
    from pathlib import Path
    from filmcomputer import grain_preview, photo, spectra
    from filmcomputer.darkroom import Darkroom, Finish, Settings

    source = photo.Photo(Path('gray'), 'gray', np.full((180, 6000, 3), .18, dtype='f'),
                          dict(native_width=6000, native_height=180), 0.)
    small = replace(source, rgb=photo.resize(source.rgb, edge))
    cfg = Settings(**stock_params, assist=False, stock_grain=stock_grain, area_grain=area_grain,
                   manual=Controls(film_ev=ev), finish=Finish(gate_mm=gate, seed=seed))
    recipe = Darkroom(source).resolve(cfg)
    native = recipe.render(source, accelerated=True)
    proof = photo.resize(native, edge)
    preview = grain_preview.for_display(recipe, small).render(small, accelerated=True)

    def luminance(frame):
        return frame[6:-6, 6:-6] @ spectra.SRGB_TO_XYZ[1]

    reference, quick = luminance(proof), luminance(preview)
    rms = float(reference.std())
    if not rms > 0 or not np.isfinite(reference).all() or not np.isfinite(quick).all():
        raise ValueError('Cannot compare grain without a finite signal')
    return dict(stock=cfg.stock, gate=gate, edge=edge, ev=ev, seed=seed, stock_grain=stock_grain, area_grain=area_grain,
                proof_rms=rms, mean_shift=float(quick.mean()-reference.mean()),
                change=float(quick.std())/rms-1.)


def check_previews():
    from research.visual_log import materials
    for stock in materials():
        if stock['material'] == 'neutral':
            continue
        for gate in (12, 16, 36, 56, 90):
            for edge in (1440, 2000):
                for calibrated in (False, True):
                    row = compare_preview(stock, gate, edge, stock_grain=calibrated)
                    print(json.dumps(row), flush=True)
                    if abs(row['change']) >= .05:
                        raise ValueError('Preview RMS differs from resized proof by at least 5%')


def check_exposures():
    """Compare each preview with its own resized native render at the same exposure."""
    from research.visual_log import materials
    errors = {'legacy': [], 'default': [], 'experiment': []}
    for stock in materials():
        if stock['material'] == 'neutral':
            continue
        for ev in (-2, -1, 0, 1, 2):
            for mode in errors:
                for seed in (913, 2901, 11729):
                    row = compare_preview(stock, 36., 2000, ev=ev, seed=seed,
                                          area_grain=mode!='legacy', stock_grain=mode=='experiment')
                    print(json.dumps(row), flush=True)
                    errors[mode].append(abs(row['change']))
    for mode in ('default', 'experiment'):
        if max(errors[mode]) >= .05 or mean(errors[mode]) >= mean(errors['legacy']):
            raise ValueError(f'{mode} must improve mean preview agreement and stay within 5% at every exposure')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_mutually_exclusive_group()
    actions.add_argument('--previews', action='store_true', help='Check interactive and resized native views')
    actions.add_argument('--sampling', action='store_true', help='Check default grain with unchanged strengths')
    actions.add_argument('--exposures', action='store_true', help='Compare all grain modes from −2 to +2 EV')
    actions.add_argument('--fit', action='store_true', help='Reproduce full-strength coefficients')
    args = parser.parse_args()
    if args.previews:
        check_previews()
    elif args.sampling:
        check_sampling()
    elif args.exposures:
        check_exposures()
    elif args.fit:
        print(json.dumps(fit_scales(), indent=2))
    else:
        check()
