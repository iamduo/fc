"""Score independent E100 exposure against direct spectral integration.

The lamp and material spectra are known, the camera sensitivities are estimates.
All camera methods see the same noiseless as-shot white-balanced readings. The
colour test uses a common, deterministic slide, without spatial effects or clipping.
"""
import argparse
from collections import defaultdict
import json
from pathlib import Path

import colour
import numpy as np

from research import camera_fidelity as original, e100_independent as r1
from research.e100 import camera, evidence, film, spectral as s


def lab(rgb):
    xyz = rgb @ s.sp.SRGB_TO_XYZ.T
    t = xyz / s.sp.SRGB_TO_XYZ.sum(axis=1)
    d = 6 / 29
    f = np.where(t > d**3, np.cbrt(t), t / (3 * d**2) + 4 / 29)
    x, y, z = np.moveaxis(f, -1, 0)
    return np.stack((116*y-16, 500*(x-y), 200*(y-z)), axis=-1)


def appearance(values):
    ref = film.slide()
    return np.concatenate([lab(ref.view(film.exposures(values[k:k+4096])))
                           for k in range(0, len(values), 4096)])


def statistics(errors):
    a = np.asarray(errors)
    if not np.isfinite(a).all():
        raise ValueError("Cannot score nonfinite response")
    worst = abs(a).max(axis=-1)
    return dict(cases=worst.size, rmse=float(np.mean(a**2)**.5),
                p95=float(np.percentile(worst, 95)), max=float(np.max(worst)),
                over_one=int(np.count_nonzero(worst > 1.)))


def summarize(records):
    rows = {}
    for key, group in records.items():
        errors = np.stack([r[0] for r in group])
        result = statistics(errors)
        if group[0][1] is not None:
            delta = np.concatenate([r[1] for r in group])
            result.update(median_de=float(np.median(delta)), p95_de=float(np.percentile(delta, 95)))
        rows[key] = result
    return rows


def daylight_check(rows):
    """Count wins within the grid so a few easy lights cannot hide outliers."""
    baseline = np.stack([z[0] for z in rows["r1"]])
    test = np.stack([z[0] for z in rows["r2_cct"]])
    before = np.mean(baseline**2, axis=-1)
    after = np.mean(test**2, axis=-1)
    return dict(lights_won=int((after.mean(1) < before.mean(1)).sum()),
                surfaces_won=int((after.mean(0) < before.mean(0)).sum()))


def evaluate(cam, samples, lights, *, color=False, check_cct=False):
    sensor = s.sensor_weights(cam)
    neutral = camera.fit(sensor, s.lamp("D55"))
    rows = defaultdict(list)
    for illuminant, temperature in lights:
        # Both camera and film integrate exactly the same surface and light.
        wb = samples @ s.camera_matrix(cam, illuminant)
        true = s.expose_spectra(samples, illuminant)
        reference = appearance(true) if color else None

        def record(key, output):
            error = np.log2(output / true)
            distance = colour.delta_E(reference, appearance(output), method="CIE 2000") if color else None
            rows[key].append((error, distance))

        old = r1.expose(wb, cam)
        record("r1", old)
        record("r1_film_white", old * (illuminant @ s.film_weights()))
        record("r2_d55", neutral.predict(wb))
        record("r2_chart", camera.fit(sensor, illuminant, chart_only=True).predict(wb))
        record("r2_lamp", camera.fit(sensor, illuminant).predict(wb))
        if check_cct:
            for name, bias in [("r2_cct", 0), ("cooler_500K", 500), ("warmer_500K", -500)]:
                assumed = s.lamp(temperature + bias)
                record(name, camera.fit(sensor, assumed).predict(wb))
    result = summarize(rows)
    if check_cct:
        result["cct_wins_over_r1"] = daylight_check(rows)
    return result


def transfer(samples):
    """Use the measured response to observe samples and both versions to calibrate."""
    illuminant = s.lamp("D55")
    exact = s.expose_spectra(samples, illuminant)
    errors = defaultdict(list)
    for model, prediction, measurement in evidence.sensor_pairs():
        raw = measurement * illuminant[:, None]
        signals = samples @ raw / raw.sum(axis=0)
        pair = []
        for weights in (prediction, measurement):
            est = camera.fit(weights, illuminant).predict(signals)
            pair.append(statistics(np.log2(est / exact))["rmse"])
        errors[model].append(pair)
    avg = np.stack([np.mean(v, axis=0) for v in errors.values()])
    return dict(models=len(errors), measurements=sum(map(len, errors.values())),
                columns=["estimate", "measured"], median=np.median(avg, axis=0).tolist(),
                p95=np.percentile(avg, 95, axis=0).tolist())


def perturb(cam, samples):
    source = s.lamp("D55")
    est = s.sensor_weights(cam)
    ref = s.expose_spectra(samples, source)
    model = camera.fit(est, source)
    scores = {}
    # Shift by whole bins. Carry the Simpson weights with the 300 nm passband
    # so the endpoints at 400+nm and 700+nm keep their integration weights.
    for nm in (-5, 0, 5):
        shifted = np.column_stack([np.interp(s.NM-nm, s.NM, band, left=0, right=0)
                                   for band in est.T])
        c = shifted * source[:, None]
        raw = samples @ c / c.sum(axis=0)
        scores[str(nm)] = statistics(np.log2(model.predict(raw) / ref))
    return scores


def run():
    tuning = evidence.held_out()
    tests = np.vstack(list(tuning.values()))
    independent, sites = evidence.japan()
    skin = evidence.cie_skin()
    lights = [(s.lamp(n), None) for n in original.LIGHTS + original.EXTRA]
    output = {"evaluation_hashes": evidence.REFERENCES, "transfer": transfer(tests)}
    for cam in ("x2d", "q1"):
        output[cam] = {
            "development_99": evaluate(cam, evidence.development(), lights),
            "audit_632_daylight": evaluate(cam, tests, lights[:3], color=True),
            "audit_632_all": evaluate(cam, tests, lights),
            "audit_per_group": {k: evaluate(cam, v, lights[:3]) for k, v in tuning.items()},
            "shift_nm": perturb(cam, tests),
            "final_japan": evaluate(cam, independent, sites, color=True, check_cct=True),
            "final_cie_skin": evaluate(cam, skin, lights[:3], color=True),
        }
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path(".work/e100-camera-check.json"))
    args = parser.parse_args()
    results = run()
    args.out.write_text(json.dumps(results, indent=2, allow_nan=False) + "\n")
    for cam in ("x2d", "q1"):
        for dataset in ("audit_632_daylight", "final_japan", "final_cie_skin"):
            for name, values in results[cam][dataset].items():
                if "rmse" in values:
                    print(cam, dataset, name, "RMSE %.4f p95 %.4f median ΔE00 %.3f" %
                          (values["rmse"], values["p95"], values["median_de"]))
