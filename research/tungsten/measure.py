"""Optical and texture checks. All comparisons take place upstream of the display."""
from __future__ import annotations

import numpy as np
from scipy.signal import fftconvolve

from . import chemistry as chem, detail, grain
from .source import wedge, records


def rmse(error):
    return float(np.sqrt(np.mean(np.asarray(error)**2)))


def errors(error):
    return dict(rms=rmse(error), peak=float(np.max(abs(error))),
                rms_without_channel_offsets=rmse(error - np.mean(error, axis=0)))


def chart():
    # No fit sample shares a pixel column with any of these test strips.
    x = .5 * (chem.POSITIONS[:-1] + chem.POSITIONS[1:])
    target = wedge(x)
    trials = [wedge(x, cutoff=c, offset=dx) - target for dx in (-2, 0, 2) for c in (30, 50, 70)]
    stock = chem.film()
    output = stock.read(stock.develop(np.repeat(x[:, None], 3, axis=1)))
    cinema = np.column_stack([chem.trace(c, at=x) for c in records("5219.txt")["sensiometric_curve"]])
    paper = chem.paper()
    h = np.linspace(*paper.h[[0, -1]], 301)
    print_error = paper.read(paper.develop(np.repeat(h[:, None], 3, axis=1))) - chem.paper_curve(h)
    return dict(midpoints=target.size, jitter_peak=float(np.max(np.abs(trials))),
                cs41=errors(output-target), cs2=errors(wedge(x, "Cs2")-target),
                cinema=errors(cinema-target), paper_interpolation=errors(print_error))


def disc(pitch):
    """Integrate fractional boundary pixels of a 48 µm circular reader."""
    n = int(np.ceil(24. / pitch))
    x = np.arange(-n, n+1)
    dx = (np.arange(32) + .5) / 32 - .5
    xx = ((x[:, None] + dx[None, :]) * pitch)**2
    k = (xx[:, None, :, None] + xx[None, :, None, :] < 24.**2).mean(axis=(2, 3))
    return k / k.sum()


def read_patch(patch, pitch, *, dye=None, weighted=None):
    """Integrate actual transmission, not density or RGB, over the aperture."""
    if dye is None:
        stock = chem.film()
        dye, weighted = stock.dye, stock.weighted
    flat = patch.reshape(-1, 3)
    exposure = np.empty_like(flat, dtype=float)
    for i in range(0, len(flat), 4096):
        t = np.exp(-np.log(10.) * (flat[i:i+4096] @ dye))
        exposure[i:i+4096] = t @ weighted
    values = exposure.reshape(patch.shape)
    k = disc(pitch)
    apertures = fftconvolve(values, k[..., None], mode="valid", axes=(0, 1))
    return -np.log10(apertures), -np.log10(np.mean(exposure, axis=0))


def flat_field(pitch, ev, *, seed=137, side=512, texture=grain.granulate):
    film = chem.film()
    middle = film.develop(np.full(3, chem.REFERENCE + np.log10(2.) * ev))
    target = film.read(middle)
    test = np.broadcast_to(middle, (side, side, 3)).astype(np.float32)
    texture(test, pitch, seed, 1.)
    aperture, mean_density = read_patch(test, pitch)
    measured = aperture.std(axis=(0, 1))
    reference = grain.rms(target)
    return dict(pitch=pitch, ev=ev, target=reference.tolist(), actual=measured.tolist(),
                relative=(measured / reference - 1).tolist(),
                mean_shift=(mean_density-target).tolist())


def sharpness():
    out = {}
    for name, row, params, subset in zip("RGB", detail.targets(), detail.fit(),
                                         detail.fit(alternating=True), strict=True):
        f, measured = row
        fit = detail.model(f, params)
        cross = detail.model(f, subset)[1::2]
        out[name] = dict(rms=rmse(fit-measured), alternating_rms=rmse(cross-measured[1::2]),
                         at_80=float(detail.model(80., params)))
    return out


def crossover(side=768, population=False):
    """Unseen EVs and random seeds. Run the same finite-area test for both revisions."""
    from . import aperture, clusters
    methods = (("r6", clusters.granulate),) if population else (
        ("r1", grain.granulate), ("r2", aperture.granulate))
    return {name: [flat_field(pitch, ev, seed=seed+31*i, side=side, texture=method)
                   for pitch in (36000/11664, 36000/6016)
                   for i, ev in enumerate((-5., -3., -1., 1., 3.))
                   for seed in (58, 614, 87654)]
            for name, method in methods}


if __name__ == "__main__":
    import argparse
    import json

    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--grain", action="store_true")
    p.add_argument("--aperture", action="store_true", help="Test R2 compensation")
    p.add_argument("--crossover", action="store_true", help="New exposure steps and seeds")
    p.add_argument("--clusters", action="store_true", help="Evaluate the R6 population model")
    p.add_argument("--side", type=int, default=512)
    args = p.parse_args()
    report = dict(chart=chart(), sharpness=sharpness())
    if args.crossover:
        report["cross"] = crossover(args.side, args.clusters)
    if args.grain:
        from . import aperture, clusters
        texture = clusters.granulate if args.clusters else (
            aperture.granulate if args.aperture else grain.granulate)
        report["grain"] = [flat_field(pitch, ev, seed=137+i, side=args.side, texture=texture)
                           for pitch in (36000/11664, 36000/6016)
                           for i, ev in enumerate((-6, -4, -2, 0, 2, 4))]
    print(json.dumps(report, indent=2, allow_nan=False))
