"""Camera input tests for R16 and a two-anchor daylight hypothesis.

Simulated camera signals, with a known D55 white or an imperfect one. All
methods use the exact same R16 chemistry, layer functions and loss functions.
"""
import argparse
from collections import defaultdict
import json

import colour
import numpy as np

from research.e100 import evidence, field, r10a, r12, r14, r16, series_camera, series_light
from research.e100 import spectral as spec
from research.e100.r6_check import rms

DIRECT = ("r16", "half", "fixed")
SIGNS = np.array([[1., 0., -1.], [1., 0., 1.], [-1., 0., 1.], [-1., 0., -1.]])


def ratios(x):
    return x / x[..., 1:2]


def factors(neutral_change, sensor, source):
    """Reconcile the D55 camera reference with the light-based one.

    The first is independent of WB reporting in the ideal linear limit.
    Preserve green and bound the displacement equally from the two
    hypotheses in log camera ratios. This is not a measured likelihood.
    """
    estimated = ratios((source @ sensor) / (spec.lamp("D55") @ sensor))
    correction = neutral_change/estimated
    return np.stack((np.ones_like(correction), np.sqrt(correction), correction), axis=-2)


def lamp_change(true, kind, amount):
    """Change the reported lamp only, or both lamp and physical WB multipliers."""
    xyz = true @ spec.observer_xyz()
    if amount:
        uv = colour.UCS_to_uv(colour.XYZ_to_UCS(xyz))
        axis = kind.split("_")[1]
        uv = uv + series_light.axes(field.temperature(true))[axis] * amount
        reported = colour.xy_to_XYZ(colour.UCS_uv_to_xy(uv))
    else:
        reported = xyz
    base = r10a.daylight_basis()
    source = reported @ base
    if source.min() < 0.:
        return None
    temp = round(float(field.temperature(source)))
    if not 4000 <= temp <= 25000:
        return None
    real = true + (reported-xyz) @ base if kind.startswith("wb_") else true
    return temp, r12.midpoint(temp, source), real


def one_light(samples, true, config, sensors, *, errors=False, color=False):
    """Give every method the same WB multipliers, reference, exposure and samples.

    The scalar exposure convention is R16's, with a perfect diffuser at unit
    luminance under the true light. A wrong WB changes only R/G and B/G.
    """
    estimated, measured = sensors
    temp, source, neutral = config
    method = r14.camera_fit(estimated, temp, source, r16.film_weights())
    reference = spec.lamp("D55") @ measured
    white = neutral @ measured
    if white.min() <= 0.:
        raise ArithmeticError("Nonpositive simulated white")
    shift = ratios(white/reference)
    if errors:
        shift = np.vstack((shift, shift*np.exp2(.05*SIGNS)))
    gains = factors(shift, estimated, source)
    radiance = np.vstack((true, samples*true))
    rgb = (radiance @ measured) / ratios(white) / (true @ measured)[1]
    goal = radiance @ r16.film_weights()
    prediction = method.predict((gains[..., None, :]*rgb).reshape(-1, 3))
    pred = prediction.reshape(*gains.shape[:-1], len(rgb), 3)
    e = np.log2(pred/goal)
    rows = [rms(e[..., 0, :], -1), rms(e[..., 1:, :], (-2, -1)),
            np.percentile(abs(e[..., 1:, :]).max(-1), 95, axis=-1)]
    if color:
        lab = series_camera.screenless(goal, r16.develop)
        v = series_camera.screenless(prediction, r16.develop).reshape(pred.shape)
        delta = colour.delta_E(v, lab)
        rows.extend((delta[..., 0], np.median(delta[..., 1:], axis=-1),
                     np.percentile(delta[..., 1:], 95, axis=-1)))
    return np.stack(rows, axis=-1)


def trials():
    yield "exact", 0.
    for axis in ("tint", "temperature"):
        for amount in (-.006, -.002, .002, .006):
            for mode in ("wb", "matrix"):
                yield f"{mode}_{axis}", amount


def summarize(items):
    """Pool RMS stops. Summarize within-light tail errors separately."""
    scores = np.stack(items)
    out = {}
    for name, rows in zip(DIRECT, scores.transpose(1, 0, 2), strict=True):
        result = dict(cases=len(rows), white_ev=float(rms(rows[:, 0])), surface_ev=float(rms(rows[:, 1])),
                      median_p95_ev=float(np.median(rows[:, 2])))
        if rows.shape[1] == 6:
            result["median_per_light_de00"] = dict(zip(("white", "surface", "p95"),
                                                     np.median(rows[:, 3:], axis=0).tolist(), strict=True))
        out[name] = result
    return out


def cameras(name, *, full_color=False):
    samples, lights = evidence.japan()
    sensor = spec.sensor_weights(name)
    acc = defaultdict(list)
    for true, _ in lights:
        for kind, amount in trials():
            config = lamp_change(true, kind, amount)
            if config:
                rows = one_light(samples, true, config, (sensor, sensor), color=full_color or not amount)
                acc[kind+("_"+str(abs(amount)) if amount else "")].append(rows)
    return {k: summarize(v) for k, v in acc.items()}


def pairs():
    """Pair estimated SSFs with laboratory SSFs by camera. Average repeats first."""
    samples, lights = evidence.japan()
    acc = defaultdict(lambda: defaultdict(list))
    # Sample throughout the 118-lamp collection, without per-camera selection.
    lamps = lights[::6]
    total = 0
    for name, estimated, measured in evidence.sensor_pairs():
        total += 1
        by_camera = defaultdict(list)
        for lamp, _ in lamps:
            for kind, value in (("exact", 0.), ("matrix_temperature", -.002),
                                ("matrix_temperature", .002), ("wb_tint", -.002), ("wb_tint", .002)):
                config = lamp_change(lamp, kind, value)
                if config is None:
                    continue
                rows = one_light(samples, lamp, config, (estimated, measured), errors=True)
                by_camera[kind].append(rows[0, :, :2])
                by_camera[kind+"_anchor"].extend(rows[1:, :, :2])
        for kind, rows in by_camera.items():
            acc[kind][name].append(rms(np.array(rows), 0))
    report = {}
    for kind, values in acc.items():
        per_model = np.stack([rms(np.array(a), 0) for a in values.values()])
        report[kind] = dict(models=len(values), measurements=total, lamps=len(lamps),
                            white_rms_ev=rms(per_model[:, :, 0], 0).tolist(),
                            surface_rms_ev=rms(per_model[:, :, 1], 0).tolist(),
                            lower=(per_model[:, :, 1] < per_model[:, :1, 1]).sum(0).tolist())
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--full-color", action="store_true")
    parser.add_argument("--pairs", action="store_true")
    args = parser.parse_args()
    result = {k: cameras(k, full_color=args.full_color) for k in ("x2d", "q1")}
    result["order"] = DIRECT
    if args.pairs:
        result["stress"] = pairs()
    print(json.dumps(result, indent=2, allow_nan=False))
