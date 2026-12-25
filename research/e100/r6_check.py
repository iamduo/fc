"""Audit the R6 blue cast without tuning to the combined dye trace or photographs."""
import argparse
import hashlib
from itertools import combinations
import json
from pathlib import Path

import colour
import numpy as np
from scipy.interpolate import LinearNDInterpolator
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from research import e100_spatial as spatial
from research.e100 import balance, emulsion, film, optics, r6, spectral as spec, targets
from research.e100.target_check import appearance

LEGACY = "9eaa5bd754a77c3d12b4b268e934361df53f54bdf83304f3653d1514904a5e76"


def readings(log_h):
    chart = spec.table("e100_status_a.csv")
    return np.stack([np.interp(log_h, chart[:, 0], a) for a in chart[:, 1:].T], axis=-1)


def combined():
    return spec.table(spec.charts.PATH.name)[:, 7]


def status(density):
    return -np.log10(10.**-density @ spec.status_a())


def rms(error, axis=None):
    return np.sqrt(np.mean(error**2, axis=axis))


def common_exposure():
    """Exact minimax gap for the piecewise-linear printed curves, independent of dyes.

    On each interval the maximum absolute residual is the upper envelope of
    six lines. Its minimum is at an endpoint or a crossing of two lines.
    """
    chart = spec.table("e100_status_a.csv")
    target = status(combined())
    x = chart[:, 0]
    if np.any(np.diff(x) <= 0):
        raise ValueError("Expected increasing exposure knots")
    delta = chart[:, 1:] - target
    lines = np.column_stack((delta, -delta))
    candidates = [x]
    for i, j in combinations(range(6), 2):
        d = lines[:, i] - lines[:, j]
        keep = d[1:]*d[:-1] < 0
        candidates.append(x[:-1][keep] - d[:-1][keep]*np.diff(x)[keep]/np.diff(d)[keep])
    trial = np.concatenate(candidates)
    error = readings(trial) - target
    worst = np.abs(error).max(axis=1)
    best = np.argmin(worst)
    matches = []
    for d in delta.T:
        k, = np.flatnonzero(d[1:]*d[:-1] < 0)
        matches.append(float(x[k] - d[k]*(x[k+1]-x[k])/(d[k+1]-d[k])))
    return dict(log_h_by_channel=matches, log_h=float(trial[best]), error=error[best].tolist(),
                lower_bound=float(worst[best]), target=target.tolist(), mid=readings(-1.).tolist())


def lab(slide, amounts):
    return appearance(slide.transmittance(amounts), "D50")


def measurements():
    model = r6.slide()
    chart = spec.table("e100_status_a.csv")
    mix = model.basis.sum(axis=0)
    # The drawings stop at 400 and 700 nm. Disregard the held tails in spectral RMS.
    drawn = (spec.NM >= 400) & (spec.NM <= 700)
    diff = (mix - combined())[drawn]
    separate = dict(sum_rms=float(rms(diff)), sum_peak=float(abs(diff).max()),
                    sum_lab=appearance(10.**-mix, "D50").tolist(),
                    printed_lab=appearance(10.**-combined(), "D50").tolist())
    # Check table knots and the interior separately. Inversion at a knot is a
    # numerical round trip, not an independent observation of a physical film.
    grid = np.linspace(chart[0, 0], chart[-1, 0], 8193)
    steps = film.GRAY_H * np.exp2(np.arange(-3, 4))[:, None] * np.ones(3)
    revisions = {}
    for key, slide, develop in (("r4", optics.slide(), optics.slide().develop),
                                ("r5", optics.slide(), balance.develop),
                                ("r6", model, model.develop)):
        def errors(h):
            return slide.measure(develop(np.repeat(10.**h[:, None], 3, axis=1))) - readings(h)

        knots = errors(chart[:, 0])
        dense = errors(grid)
        revisions[key] = dict(knot_rms=rms(knots, 0).tolist(), knot_peak=abs(knots).max(0).tolist(),
                              grid_peak=abs(dense).max(0).tolist(), steps=lab(slide, develop(steps)).tolist())
    # Sensitivity only. A neutral scene under D55 compared to hypothetical
    # chart light spectra. No alternative reference is applied in a proof.
    lamps = {}
    for name in ("D50", "D55", "D65", "D75"):
        h = film.GRAY_H / (spec.lamp(name) @ spec.film_weights())
        lamps[name] = lab(model, model.develop(h)).tolist()
    return dict(common=common_exposure(), page4=separate, knots=len(chart),
                models=revisions, hypothetical_chart_lamp=lamps)


def checks_k3():
    """An empirical Status A to Lab lookup, independent of both simulated dye bases."""
    batches = [targets.batch(key) for key in targets.HASHES if key not in optics.CALIBRATION]
    tests = np.stack((readings(-1.), status(combined())))
    lookup = {}
    for batch in batches:
        values = LinearNDInterpolator(batch.densities, batch.lab)(tests)
        if not np.isfinite(values).all():
            raise ValueError("Density outside measured hull")
        lookup[batch.name] = values.tolist()
    labels = np.vstack([b.densities for b in batches])
    measured = optics.interpolate(np.vstack([b.transmission for b in batches]))
    residual = status(measured) - labels
    # Same matched-lightness K3 GS test as R5, using all three models.
    grays = np.vstack([b.lab[np.char.startswith(b.ids, "GS")] for b in batches])
    h = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))[:, None] * np.ones(3)
    curves = dict(r4=lab(optics.slide(), optics.slide().develop(h)),
                  r5=lab(optics.slide(), balance.develop(h)),
                  r6=lab(r6.slide(), r6.slide().develop(h)))
    lo, hi = max(c[0, 0] for c in curves.values()), min(c[-1, 0] for c in curves.values())
    target = grays[(grays[:, 0] >= lo) & (grays[:, 0] <= hi)]
    stats = {}
    for key, c in curves.items():
        if np.any(np.diff(c[:, 0]) < -1.e-10):
            raise ValueError("Nonmonotone gray lightness")
        predicted = np.column_stack([np.interp(target[:, 0], c[:, 0], column) for column in c.T])
        error = colour.delta_E(predicted, target, method="CIE 2000")
        stats[key] = np.percentile(error, [50, 95]).tolist()
    return dict(lookup=lookup, count=len(labels), status_rms=rms(residual, 0).tolist(),
                status_max=abs(residual).max(0).tolist(), gray_total=len(grays), gray_count=len(target),
                gray_lightness=[lo, hi], gray_median_p95=stats)


def transfer():
    """Recheck the R5 spectral data with each revision's own development law.

    These comparisons probe information lost at camera input. They do not
    tell us which revision renders a real slide most faithfully.
    """
    from research.e100 import evidence, field, field_data

    lamp = spec.lamp("D55")
    groups = dict(sky=film.GRAY*field.radiance_unit_y(field_data.cornell().reshape(-1, 401)),
                  surfaces=np.vstack(list(evidence.held_out().values()))*lamp,
                  skin=evidence.cie_skin()*lamp)
    result = {}
    for cam in ("x2d", "q1"):
        sensor = spec.sensor_weights(cam)
        result[cam] = {}
        for group, rows in groups.items():
            truth, _, predicted = field.exposure(sensor, rows, lamp, 5500, known=True)
            stats = dict(count=len(rows))
            for rev, slide, develop in (("r4", optics.slide(), optics.slide().develop),
                                        ("r5", optics.slide(), balance.develop),
                                        ("r6", r6.slide(), r6.slide().develop)):
                exact = lab(slide, develop(film.exposures(truth)))
                estimate = lab(slide, develop(film.exposures(predicted)))
                stats[rev] = np.percentile(colour.delta_E(estimate, exact, method="CIE 2000"),
                                          [50, 95, 100]).tolist()
            result[cam][group] = stats
    return result


def legacy(path):
    """Compare the 2005 E100GX plot to E-4000. Use only measured frame coordinates."""
    import pdfplumber
    if hashlib.sha256(path.read_bytes()).hexdigest() != LEGACY:
        raise ValueError("Expected Kodak E-4024, September 2005")
    with pdfplumber.open(path) as document:
        pieces = document.pages[4].curves
    errors = []
    for i, (start, stop) in enumerate(((5, 24), (24, 41), (41, 59))):
        xy = []
        for piece in pieces[start:stop]:
            pts = [p[-1] for p in piece["path"]]
            if xy and np.max(np.abs(np.subtract(pts[0], xy[-1]))) > .005:
                raise ValueError("Discontinuous historical figure")
            xy.extend(pts[1:] if xy else pts)
        x, y = np.array(xy).T
        x = -3 + 4 * (x - 95.774) / (280.966 - 95.774)
        y = 4 * (573.572 - y) / (573.572 - 389.201)
        grid = np.union1d(x, spec.table("e100_status_a.csv")[:, 0])
        errors.append(float(np.max(abs(np.interp(grid, x, y) - readings(grid)[:, i]))))
    return dict(max_absolute_error=errors)


def grain(edge=1024, seeds=(11, 41, 137, 809, 3011)):
    """Verify the consequences of leaving R5's grain calibration untouched."""
    model = r6.slide()
    weights = balance.visual()

    def at(x):
        return model.develop(np.full(3, 10.**x))

    def error(x):
        return -np.log10(model.transmittance(at(x)) @ weights) - 1.

    amount = at(brentq(error, model.log_h[0], model.log_h[-1]))
    result = {}
    for width in (11664, 6016):
        pitch = spatial.pitch_um(width)
        values = []
        for seed in seeds:
            z = emulsion.fields((edge, edge), pitch, seed=seed).reshape(-1, 3)
            pixels = np.empty(len(z))
            for i in range(0, len(z), 4096):
                block = z[i:i+4096]
                t = r6.transmit(np.broadcast_to(amount, block.shape), pitch, block)
                pixels[i:i+len(block)] = t @ weights
            reading = fftconvolve(pixels.reshape(edge, edge), spatial._aperture(pitch), mode="valid")
            values.append(float(np.log10(reading).std()*1000))
        result[str(width)] = dict(mean=float(np.mean(values)), seeds=values)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--k3", action="store_true", help="Use all six held-out reference batches")
    parser.add_argument("--legacy", type=Path, help="Optional Kodak E-4024 comparison")
    parser.add_argument("--grain", action="store_true", help="Five native fields per camera")
    parser.add_argument("--colors", action="store_true", help="Check camera reconstruction")
    args = parser.parse_args()
    report = measurements()
    if args.legacy:
        report["legacy"] = legacy(args.legacy)
    if args.k3:
        report["k3"] = checks_k3()
    if args.colors:
        report["transfer"] = transfer()
    if args.grain:
        report["grain"] = grain()
    print(json.dumps(report, indent=2, allow_nan=False))
