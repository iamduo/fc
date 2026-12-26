"""Independent tests of the illumination and readout in a reversal step-flash.

US6737229B2 Table 2, element 2-1. Its receiver densities refer to the dim
end of the donor step. Neither the exact light spectra nor the analytical
dye separation are specified for this coating. All apparatus choices here
are counterfactual tests. No quantity in this module enters the renderer.
"""
import numpy as np

from research.e100 import physical, reversal, r6, r8, r9, spectral as spec

DENSITIES = (.5, 1., 1.5, 2.)
OBSERVED = {(0, 1): [.12, .16, .27, .26], (1, 0): [.23, .24, .20, .15],
            (0, 2): [.16, .22, .20, .15], (1, 2): [0., -.08, -.14, -.22]}
# Table 3 of the same patent, unmodified control 3-1, different coating.
ALTERNATE = {(0, 1): [.14, .17, .25, .30], (1, 0): [.22, .18, .12, .08],
             (0, 2): [.18, .22, .22, .21], (1, 2): [.16, .18, .13, .05]}


def name(pair):
    return "RGB"[pair[0]]+"_to_"+"RGB"[pair[1]]


def rms(error):
    return float(np.sqrt(np.mean(np.square(error))))


def score(changes, reference=OBSERVED):
    errors = {name(pair): np.subtract(changes[name(pair)], observed)
              for pair, observed in reference.items()}
    return dict(pooled=rms(list(errors.values())), **{k: rms(e) for k, e in errors.items()})


def ideal(model):
    """R8 and R9, same intervention, two readings of each physical sample."""
    analytical, composite = {}, {}
    for pair in OBSERVED:
        probes = [model.probe(target, *pair) for target in DENSITIES]
        for out, key in ((analytical, "analytical"), (composite, "composite")):
            out[name(pair)] = [np.diff(p[key]).item() for p in probes]
    return dict(analytical=analytical, composite=composite,
                score=score(analytical), alternate=score(analytical, ALTERNATE))


def bands():
    """Rectangular 100 nm intervals in RGB order, following US4082553A."""
    return np.array([(spec.NM >= lo) & (spec.NM < lo+100) for lo in (600, 500, 400)])


def tungsten():
    nm = spec.NM.astype(float)
    return spec.light(1./(nm**5*np.expm1(14387768.77/(3000.*nm))))


def drives(filters, lamp):
    """Normalize each color beam to one unit in its intended record."""
    light = np.asarray(filters, float)*spec.light(lamp)
    if light.shape != (3, len(spec.NM)) or not np.isfinite(light).all() or np.any(light < 0):
        raise ValueError("Expected three nonnegative test spectra")
    d = light @ spec.film_weights()
    if np.any(d.diagonal() <= 0.):
        raise ValueError("A filter blocked its own record")
    return d/d.diagonal()[:, None]


def expose(develop, pair, beams, peak, *, cross=True, composite=False):
    """Illuminate both bands and solve for the initial density separately.

    Sketch of a 0–3 optical-density tablet. Hold the receiver illumination
    fixed between endpoints. For an ablation, remove only the donor beam's
    direct exposure of the receiver. Never change which receiver is read.
    """
    i, j = pair
    donor = beams[i].copy()
    if not cross:
        donor[j] = 0.
    low = peak*.001*donor
    high = peak*donor

    def read(h):
        dye = develop(h)
        if composite:
            return r6.slide().measure(dye)[..., j]
        return reversal.record_density(dye, j)

    # Parallel bisection for the four flash strengths. A baseline outside
    # the physical range is missing data, never a clipped comparison.
    target = np.asarray(DENSITIES)
    lo = np.zeros((len(target), 1))
    hi = np.ones_like(lo)*10.**r8.grid()[-1]
    ok = (read(low + hi*beams[j]) <= target) & (target <= read(low))
    for _ in range(40):
        mid = .5*(lo + hi)
        increase = (read(low + mid*beams[j]) > target)[:, None]
        lo, hi = np.where(increase, mid, lo), np.where(increase, hi, mid)
    base = low + hi*beams[j]
    end = high + hi*beams[j]
    initial, final = read(base), read(end)
    if np.any(ok & (abs(initial-target) > 1.e-7)):
        raise ArithmeticError("Starting flash density could not be matched")
    return [float(b-a) if exists else None for a, b, exists in zip(initial, final, ok, strict=True)]


def apparatus(beams, factor=1.):
    peak = float(10.**r8.grid()[-1])*factor
    data = dict(drive=beams.tolist(), peak=peak)
    for key, model in (("r8", r8), ("r9", r9)):
        changes = {name(p): expose(model.develop, p, beams, peak) for p in OBSERVED}
        fit = score(changes) if all(None not in a for a in changes.values()) else None
        data[key] = dict(changes=changes, score=fit,
                         blocked=expose(model.develop, (1, 2), beams, peak, cross=False),
                         through_filter=expose(model.develop, (1, 2), beams, peak, composite=True))
    return data


def run(*, filters=False):
    isolated = dict(r8=ideal(reversal), r9=ideal(physical))
    broad = drives(bands(), spec.lamp("D55"))
    scenarios = dict(daylight=apparatus(broad), tungsten=apparatus(drives(bands(), tungsten())),
                     half=apparatus(broad, .5), double=apparatus(broad, 2.))
    if filters:
        from research.e100.r9_filters import transmission
        for green in ("99", "58"):
            for suffix, tail in (("opaque", 0.), ("ceiling", .001)):
                spectra = np.array([transmission(i, floor=tail) for i in ("29", green, "98")])
                scenarios[f"w{green}_{suffix}"] = apparatus(drives(spectra, tungsten()))
    gob = dict(density=list(DENSITIES), kodak=OBSERVED[1, 2])
    for key, results in isolated.items():
        gob[key] = dict(yellow=results["analytical"]["G_to_B"],
                        blue_filter=results["composite"]["G_to_B"],
                        bands=scenarios["daylight"][key]["changes"]["G_to_B"])
    return dict(gob=gob, isolated=isolated, apparatus=scenarios)
