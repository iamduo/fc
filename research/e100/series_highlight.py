"""Forecast unseen E-4000 intervals retrospectively. Check R17 without refitting.

The 5294 graph, older Q60s and ColorReference K3 were previously inspected.
The K3 target exposures are unknown. Give all 24 gray steps a score and
also repeat the historical score on the original common L* interval.
"""
import argparse
from functools import partial
import json
from pathlib import Path

import numpy as np

from research.e100 import film, optics, r6, r7_history, r11, r16, r17, series_check, series_clear
from research.e100 import series_external, series_motion, series_response, targets
from research.e100.r6_check import rms
from research.e100.target_check import appearance

LAWS = ("hold", "first", "power", "gamma", "hill")


def forecasts():
    """Use consecutive withheld readings. All exposures and channel labels stay fixed."""
    slide = r6.slide()
    h = 10.**slide.log_h
    results = {}
    for law in LAWS:
        widths = {}
        worst = 0.
        for window in (6, 8, 10, 12):
            params, curve = r17.continuation(h, slide.amounts, law, window)
            tests = {}
            for j in (4, 8):
                _, earlier = r17.continuation(h[:-j], slide.amounts[:-j], law, window)
                delta = slide.measure(earlier(h[-j:]))-slide.measure(slide.amounts[-j:])
                worst = max(worst, float(rms(delta)))
                tests[str(j)] = dict(horizon_ev=float(np.log2(h[-1]/h[-1-j])),
                                     rms_d=float(rms(delta)), channels=rms(delta, 0).tolist(),
                                     endpoint_error_d=delta[-1].tolist())
            widths[str(window)] = dict(parameters=params.tolist(), tests=tests,
                                       span_ev=float(np.log2(h[-1]/h[-1-window])),
                                       extrapolated_d=slide.measure(curve(2.*h[-1])).tolist())
        results[law] = dict(widths=widths, worst_rms_d=worst)
    return results


def motion():
    """Check how far the legible *three-color* data actually reach."""
    image = series_motion.load_chart()
    last = r6.slide().log_h[-1]
    result = {}
    for threshold in (50, 75, 100):
        ink = series_motion.lines(image, threshold)
        x = (np.arange(len(ink))-118.)*5./(712.-118.)-4.
        valid = np.isfinite(ink).all(axis=1)
        result[str(threshold)] = dict(last_log_h=float(x[valid].max()),
                                      past_last=int((valid & (x > last)).sum()))
    return result


def model_checks():
    x = r11.neutral_curve().log_h
    ray = np.repeat((10.**x)[:, None], 3, axis=1)
    same = np.max(abs(r16.develop(ray)-r17.develop(ray)))
    if same > 1.e-10:
        raise ArithmeticError("Changed an observed neutral")
    # Include an extended-domain solver test and one on R16's original samples.
    models = (("r17", r17),)
    direct = series_check.chemistry(models=models)["r17"]
    extended = series_check.chemistry(models=models, domain=r17.grid()[[0, -1]],
                                      reference=r17.neutral_curve())["r17"]
    return dict(neutral_maximum=float(same), compared_knots=len(x),
                original=direct, extended=extended,
                mtf={str(w): series_check.mtf(w, models=models)["r17"] for w in (11664, 6016)},
                chemistry=r17.chemistry(), weights=series_response.monochrome(r17.develop, r17.film_weights()),
                isolated=series_response.isolated(partial(r17.process, gain=r17.gain())),
                filters_original_endpoint=series_response.filtered(r17.develop, r17.film_weights()))


def grays():
    axis = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))
    h = np.repeat(axis[:, None], 3, axis=1)
    slide = r6.slide()
    ramps = {key: slide.transmittance(m.develop(h)) for key, m in (("r16", r16), ("r17", r17))}
    return ramps, {k: appearance(t, "D50") for k, t in ramps.items()}


def strips(labels, curves):
    if labels.ndim != 3 or labels.shape[1:] != (24, 3):
        raise ValueError("Expected 24 labeled gray steps per strip, clear first")
    all_steps = labels.reshape(-1, 3)
    result = dict(matched=series_check.gray_test(all_steps, interval=series_external.INTERVAL,
                                                 curves=curves))
    for k, full in curves.items():
        li = all_steps[:, 0]
        pred = series_clear.match(full, all_steps)
        outside = (li < full[0, 0]) | (li > full[-1, 0])
        result[k] = dict(outside=int(outside.sum()), all=series_clear.summarize(pred, all_steps),
                         dmin=series_clear.summarize(pred[::24], all_steps[::24]),
                         bright=series_clear.summarize(pred[li >= 70.], all_steps[li >= 70.]))
    return result


def compare(folder):
    ramps, curves = grays()
    result = {}
    recent = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    for key, groups in (("recent", recent), ("historic", list(r7_history.unique_batches()))):
        rows = np.stack([g.lab[[list(g.ids).index(f"GS{i}") for i in range(24)]] for g in groups])
        result[key] = dict(labeled=strips(rows, curves),
                           spectral=series_clear.cohort(groups, ramps, curves=curves))
    if folder is not None:
        for k in ("E1", "E3"):
            _, batches = series_external.legacy_batches(folder, k)
            result[k.lower()] = strips(np.stack(list(batches.values())), curves)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, help="Directory with the earlier Q60 archive")
    parser.add_argument("--targets", action="store_true")
    parser.add_argument("--motion", action="store_true")
    args = parser.parse_args()
    report = dict(forecasts=forecasts(), checks=model_checks(), identity=r17.identity())
    if args.motion:
        report["motion"] = motion()
    if args.targets:
        report["grays"] = compare(args.folder)
    print(json.dumps(report, indent=2, allow_nan=False))
