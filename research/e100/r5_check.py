"""Numerical checks for R5. No user photographs or released stock required."""
import argparse
import json

import colour
import numpy as np
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from research import e100_spatial as spatial
from research.e100 import balance, emulsion, film, grain, optics, r3, r5
from research.e100 import spectral as spec, target_check, targets


def neutral_curve(stops, develop):
    exposure = film.GRAY_H * np.exp2(np.asarray(stops))[:, None] * np.ones(3)
    amounts = develop(exposure)
    t = optics.slide().transmittance(amounts)
    return target_check.appearance(t, "D50")


def registration():
    """Separate the anchor, the other daylight steps and the sensitometry cost."""
    slide = optics.slide()
    ev = np.arange(-3, 4)
    before = neutral_curve(ev, slide.develop)
    after = neutral_curve(ev, balance.develop)
    chart = spec.table("e100_status_a.csv")
    h = np.repeat(10.**chart[:, :1], 3, axis=1)

    def errors(a):
        delta = slide.measure(a) - chart[:, 1:]
        return dict(rms=np.sqrt(np.mean(delta**2, axis=0)).tolist(),
                    peak=np.abs(delta).max(axis=0).tolist())

    return dict(stops=ev.tolist(), registration_stops=np.log2(balance.factors()).tolist(),
                r4_lab=before.tolist(), r5_lab=after.tolist(),
                max_change_L=float(np.max(np.abs(before[:, 0]-after[:, 0]))),
                chart_r4=errors(slide.develop(h)), chart_r5_same_H=errors(balance.develop(h)),
                chart_r5_instrument=errors(balance.develop(h/balance.factors())))


def grays(extra=None):
    """Compare chromaticity at measured lightness, never infer exposure from K3."""
    models = {"r4": optics.slide().develop, "r5": balance.develop}
    axis = np.linspace(-8, 6, 4097)
    curves = {k: neutral_curve(axis, v) for k, v in models.items()}
    if extra is not None:
        curves["current"] = extra(axis)
    low = max(v[0, 0] for v in curves.values())
    high = min(v[-1, 0] for v in curves.values())
    measured, groups = [], []
    for name in targets.HASHES:
        if name not in optics.CALIBRATION:
            batch = targets.batch(name)
            rows = batch.lab[np.char.startswith(batch.ids, "GS")]
            if len(rows) != 24:
                raise ValueError("Expected the full IT8 gray scale")
            measured.extend(rows)
            groups.extend([name]*len(rows))
    measured = np.array(measured)
    keep = (measured[:, 0] >= low) & (measured[:, 0] <= high)
    target = measured[keep]
    groups = np.array(groups)[keep]
    result = dict(total=len(measured), in_range=len(target), lightness_limits=[float(low), float(high)])
    for name, curve in curves.items():
        if np.min(np.diff(curve[:, 0])) < -1.e-10:
            raise ValueError("Non-monotone neutral slide")
        guess = np.column_stack([np.interp(target[:, 0], curve[:, 0], c) for c in curve.T])
        errors = colour.delta_E(guess, target, method="CIE 2000")
        result[name] = dict(median=float(np.median(errors)), p95=float(np.percentile(errors, 95)),
                            peak=float(np.max(errors)), median_by_batch={
                                k: float(np.median(errors[groups == k])) for k in np.unique(groups)})
    return result


def patch(pitch, density, edge, seed, revision):
    """Measure light, then take density. Blurring log-density would bias RMS."""
    slide = optics.slide()
    if revision == 5:
        amount = balance.step(density)
        fields, transmit = emulsion.fields, emulsion.transmit
    elif revision == 4:
        def difference(x):
            a = slide.develop(np.full(3, 10.**x))
            return -np.log10(slide.transmittance(a) @ balance.visual()) - density

        stop = brentq(difference, slide.log_h[0], slide.log_h[-1])
        amount = slide.develop(np.full(3, 10.**stop))
        fields, transmit = grain.fields, r3.transmit
    else:
        raise ValueError("Choose independent R4 or R5")
    z = fields((edge, edge), pitch, seed=seed).reshape(-1, 3)
    weights = np.column_stack((balance.visual(), slide.observer("lightbox")))
    expected = slide.transmittance(amount) @ weights
    values = np.empty((len(z), 4))
    for i in range(0, len(z), 4096):
        block = z[i:i+4096]
        a = np.broadcast_to(amount, block.shape)
        values[i:i+len(block)] = transmit(a, pitch, block) @ weights
    pixels = values.reshape(edge, edge, 4)
    measured = fftconvolve(pixels[..., 0], spatial._aperture(pitch), mode="valid")
    return pixels[..., 1:], dict(rms=float(1000*np.log10(measured).std()),
                                mean_error=float(np.max(np.abs(values.mean(0)/expected-1))))


def calibration():
    """Different seeds sample independent emulsions, same scene and aperture."""
    result = {}
    for width in (11664, 6016):
        pitch = spatial.pitch_um(width)
        for revision in (4, 5):
            report = {}
            for density in (.2, .5, 1., 1.5, 2., 2.5, 3., 3.4):
                seeds = (11, 41, 137, 809, 3011) if density == 1 else (137,)
                stats = [patch(pitch, density, 1024, seed, revision)[1] for seed in seeds]
                values = [r["rms"] for r in stats]
                report[str(density)] = dict(mean=float(np.mean(values)), rms=values,
                                            max_mean_error=max(r["mean_error"] for r in stats))
            result[f"{width}-r{revision}"] = report
    return result


def colors():
    """Isolate RGB reconstruction error against known spectra inside each model.

    The reference uses the same development as its respective prediction.
    Agreement here cannot establish the color reproduction of real E100.
    """
    from research.e100 import evidence, field, field_data

    lamp = spec.lamp("D55")
    groups = dict(sky=film.GRAY*field.radiance_unit_y(field_data.cornell().reshape(-1, 401)),
                  surfaces=np.vstack(list(evidence.held_out().values()))*lamp,
                  skin=evidence.cie_skin()*lamp)
    slide = optics.slide()

    def prediction(values, develop):
        t = slide.transmittance(develop(film.exposures(values)))
        return target_check.appearance(t, "D50")

    report = {}
    for cam in ("x2d", "q1"):
        sensor = spec.sensor_weights(cam)
        result = {}
        for key, rows in groups.items():
            truth, _, estimate = field.exposure(sensor, rows, lamp, 5500, known=True)
            data = dict(count=len(truth))
            for revision, function in (("r4", slide.develop), ("r5", balance.develop)):
                delta = colour.delta_E(prediction(estimate, function), prediction(truth, function),
                                       method="CIE 2000")
                data[revision] = dict(median=float(np.median(delta)), p95=float(np.percentile(delta, 95)),
                                      peak=float(np.max(delta)))
            result[key] = data
        report[cam] = result
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--grain", action="store_true", help="Include full 401-band aperture tests")
    parser.add_argument("--colors", action="store_true", help="Check camera transfer against known spectra")
    options = parser.parse_args()
    result = dict(revision=r5.REVISION, balance=registration(), gray_scales=grays())
    if options.grain:
        result["granularity"] = calibration()
    if options.colors:
        result["transfer"] = colors()
    print(json.dumps(result, indent=2, allow_nan=False))
