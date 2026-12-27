"""Condition camera input tests on a specified illuminant and film model.

Every test starts with measured spectra and synthetic noiseless sensor RGB.
Absolute scene spectra and SSFs of the user's cameras are unavailable.
"""
import argparse
from collections import defaultdict
from dataclasses import replace
import json

import colour
import numpy as np

from research.e100 import (camera, evidence, field, field_data, film, r6, r8, r10a,
                          r11, r13, r14, r15, r16, r17, skylight, spectral as spec)
from research.e100.r6_check import rms
from research.e100.r10_check import distribution
from research.e100.target_check import appearance


def screenless(layers, develop=r11.develop):
    meter = r10a.meter()
    gray = meter["h_m"] * film.GRAY / meter["meter_level"]
    amount = develop(film.exposures(layers, 0., gray))
    # Project transmission into colorimetry, without clipping to a display.
    return np.concatenate([appearance(r6.slide().transmittance(amount[i:i+4096]), "D50")
                           for i in range(0, len(amount), 4096)])


def measure(truth, predicted, develop=r11.develop):
    difference = np.log2(predicted/truth)
    delta = colour.delta_E(screenless(truth, develop), screenless(predicted, develop))
    return dict(n=len(delta), rms_ev=float(rms(difference)), channels=rms(difference, 0).tolist(),
                signed_ev=difference.mean(0).tolist(), max_layer_ev=distribution(abs(difference).max(1)),
                delta_e00=distribution(delta))


def calibrated_models(key):
    """Test the actual direct-camera variants given the same exact standard D55."""
    light = spec.lamp("D55")
    info = dict(kelvin=5500, spectrum=light)
    return {
        "r10a": (spec.film_weights(), r10a.predictor(key, info), r8.develop),
        "r13": (spec.film_weights(), r13.predictor(key, info), r11.develop),
        "r14": (r14.film_weights(), r14.predictor(key, info), r11.develop),
        "r15": (r15.film_weights(), r15.predictor(key, info), r15.develop),
        "r16": (r16.film_weights(), r16.predictor(key, info), r16.develop),
        "r17": (r17.film_weights(), r17.predictor(key, info), r17.develop),
    }


def surfaces(data, key):
    """Supplied values are surface reflectances or D55-equivalent radiances."""
    light = spec.lamp("D55")
    models = calibrated_models(key)
    estimate = spec.sensor_weights(key)
    result = {}
    for name, values in data.items():
        radiance = values*light
        rgb = (radiance @ estimate)/(light @ estimate)
        common = radiance @ spec.film_weights()
        record = {}
        for code, (weights, prediction, model) in models.items():
            truth = radiance @ weights
            pred = prediction.predict(rgb)
            record[code] = dict(own=measure(truth, pred, model),
                                fixed=measure(common, pred))
        result[name] = record
    return result


def groups():
    """Past development cases. Keep bank sizes and object groupings visible."""
    light = spec.lamp("D55")
    skies = field.radiance_unit_y(field_data.cornell()).reshape(-1, 401)
    env = dict(cornell=skies*.18/light)
    for name, _, radiance in field_data.water():
        env[name] = field.radiance_unit_y(radiance)*.18/light
    return dict(japan=evidence.japan()[0], **evidence.held_out(), cie=evidence.development(),
                cieskin=evidence.cie_skin(), **field_data.surfaces(), **env)


def camera_pairs(data):
    """R13 vs the original sky prior on 33 cameras with measured and estimated SSFs.

    Give each collection, each camera name, and each repeat within that camera
    equal mass at its respective level. Include NIST separately from CIE skin.
    """
    light = spec.lamp("D55")
    rad = np.vstack(list(data.values()))*light
    cuts = np.cumsum([0]+[len(d) for d in data.values()])
    truth = rad @ spec.film_weights()
    grouped = defaultdict(list)
    for key, estimated, measured in evidence.sensor_pairs():
        rgb = rad @ measured / (light @ measured)
        first = skylight.fit(estimated, 5500, reference=light)
        candidate = r13.fit(estimated, light, first)
        mse = []
        for method in (first, candidate):
            step = np.square(np.log2(method.predict(rgb)/truth)).mean(1)
            mse.append(np.add.reduceat(step, cuts[:-1])/np.diff(cuts))
        grouped[key].append(mse)
    scores = np.array([np.mean(v, axis=0) for v in grouped.values()])
    wins = scores[:, 1] < scores[:, 0]
    avg = scores.mean(2)
    return dict(cameras=len(scores), pairs=sum(map(len, grouped.values())),
                lower=int((avg[:, 1] < avg[:, 0]).sum()),
                rms_ev=np.sqrt(avg.mean(0)).tolist(),
                by_group={k: dict(lower=int(wins[:, i].sum()),
                                  rms_ev=np.sqrt(scores[:, :, i].mean(0)).tolist())
                          for i, k in enumerate(data)},
                by_camera={name: np.sqrt(value).tolist() for name, value in zip(grouped, avg, strict=True)})


def slopes(key, step=.04):
    """Independent grid inside the training gamut. Compare with and without the bound."""
    axis = np.arange(-3., 3.001, step)
    grid = np.stack(np.meshgrid(axis, axis), axis=-1).reshape(-1, 2)
    temps = np.r_[np.arange(4000, 7000, 100), np.arange(7000, 11000, 250),
                  np.arange(11000, 25001, 500)]
    checks = defaultdict(list)
    for temp in temps:
        light = dict(kelvin=int(temp), spectrum=spec.lamp(float(temp)))
        sky = r13.predictor(key, light)
        for tag, model in (("unbounded", replace(sky, gain=1.)), ("r13", sky),
                           ("r14", r14.predictor(key, light)), ("r15", r15.predictor(key, light)),
                           ("r16", r16.predictor(key, light)), ("r17", r17.predictor(key, light))):
            uv = grid[(grid @ model.material.boundary.T).max(axis=1) < 1.]

            def response(pos):
                return (camera.terms(pos, model.material.centers) @ model.material.coefficients
                        + model.correction(pos))

            base = response(uv)
            x, y = [(response(uv+v*1.e-5)-base)*1.e5 for v in np.eye(2)]
            det = (x[:, 0]-x[:, 1])*(y[:, 2]-y[:, 1]) - (x[:, 2]-x[:, 1])*(y[:, 0]-y[:, 1])
            same = np.column_stack((x[:, 0], 1.-x[:, 1]-y[:, 1], y[:, 2]))
            checks[tag].append((int(temp), len(uv), det.min(), same.min(), model.gain))
    result = {}
    for tag, rows in checks.items():
        a = np.array(rows)
        result[tag] = dict(lights=len(a), probes=int(a[:, 1].sum()), min_det=float(a[:, 2].min()),
                           min_slope=float(a[:, 3].min()), min_gain=float(a[:, 4].min()))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pairs", action="store_true")
    parser.add_argument("--slopes", action="store_true")
    args = parser.parse_args()
    cases = groups()
    report = {k: dict(surfaces=surfaces(cases, k)) for k in ("x2d", "q1")}
    if args.pairs:
        report["sensor_stress"] = camera_pairs(cases)
    if args.slopes:
        report["slopes"] = {k: slopes(k) for k in ("x2d", "q1")}
    print(json.dumps(report, indent=2, allow_nan=False))
