"""Score daylight exposure and pre-display color under the same R3 slide.

Run with --fetch to add the optional numerical field datasets. Only Cornell
was first scored after the R4 form and weights were chosen. All remaining
sets are diagnostics, including checks for adverse effects on solid colors.
"""
import argparse
from collections import defaultdict
import json
from pathlib import Path

import colour
import numpy as np

from filmcomputer import photo
from research.e100 import benchmark, camera, evidence, field_data, film, optics, render, skylight
from research.e100 import spectral as spec

STANDARDS = (("D50", 5000), ("D55", 5500), ("D65", 6500), ("D75", 7500))


def radiance_unit_y(values):
    y = values @ spec.observer_xyz()[:, 1]
    if np.any(y <= 0):
        raise ValueError("Cannot assess light without visible energy")
    return values / y[..., None]


def temperature(white):
    uv = colour.UCS_to_uv(colour.XYZ_to_UCS(white @ spec.observer_xyz()))
    return colour.temperature.uv_to_CCT_Robertson1968(uv)[..., 0]


def exposure(sensor, radiance, white, kelvin, *, known=False):
    """Use the true neutral to simulate the RAW. The predictor sees the assumed light."""
    raw = (radiance @ sensor) / (white @ sensor)
    truth = radiance @ spec.film_weights()
    model = skylight.fit(sensor, kelvin, reference=white if known else None)
    return np.stack([truth, model.material.predict(raw), model.predict(raw)])


def lab(layers):
    # Identical development in all three arms. No grain, clipping, display
    # shoulder or image-based scaling can conceal an input error.
    slide = optics.slide()
    return np.vstack([benchmark.lab(slide.view(film.exposures(layers[i:i+2048])))
                      for i in range(0, len(layers), 2048)])


def scores(observations, *, color=True):
    target, previous, new = observations
    if color:
        expected = lab(target)
    report = {}
    for name, estimate in (("r3", previous), ("r4", new)):
        stats = benchmark.statistics(np.log2(estimate / target))
        if color:
            delta = colour.delta_E(lab(estimate), expected, method="CIE 2000")
            stats.update(median_de=float(np.median(delta)), p95_de=float(np.percentile(delta, 95)))
        report[name] = stats
    return report


def sky_sessions(sensor, skies):
    """Under each assumed WB, compare all 81 directions in all 20 sweeps."""
    results = {}
    radiance = .18 * radiance_unit_y(skies)
    for light, t in STANDARDS:
        data = exposure(sensor, radiance.reshape(-1, 401), spec.lamp(light), t, known=True)
        errors = np.log2(data[1:] / data[0])
        mse = np.mean(errors.reshape(2, len(skies), -1)**2, axis=-1)
        results[light] = scores(data) | {"sessions_won": int((mse[1] < mse[0]).sum())}
    # Stress a poorer assumption. Treat mean sky radiance as the camera
    # neutral, while both predictors get only its correlated temperature.
    avg = radiance_unit_y(skies.mean(axis=1))
    groups = [exposure(sensor, x, l, float(t)) for x, l, t in
              zip(radiance, avg, temperature(avg), strict=True)]
    results["mean_sky_neutral"] = scores(np.concatenate(groups, axis=1))
    return results


def aquatic(sensor, light, target):
    """GLORIA water and sky radiance, matched to measured downwelling irradiance."""
    neutral = radiance_unit_y(light)
    signal = .18 * radiance_unit_y(target)
    temps = np.rint(temperature(neutral) / 100) * 100
    groups = []
    for t in np.unique(temps):
        mask = temps == t
        groups.append(exposure(sensor, signal[mask], neutral[mask], float(t)))
    return scores(np.concatenate(groups, axis=1))


def daylight_objects(sensor, items, sources):
    cases = [exposure(sensor, items*l, l, t) for l, t in sources]
    return scores(np.concatenate(cases, axis=1))


def metamers(sensor):
    """Construct two bounded, smooth reflectances with matching D55 RAWs.

    Remove the part of the E100 blue response that the three camera channels
    can explain within a bank of smooth Gaussian reflectance functions.
    """
    light = spec.lamp("D55")
    peaks = np.arange(400., 701., 25.)
    functions = np.exp(-.5*((spec.NM[None, :] - peaks[:, None])/22.)**2)
    channels = light[:, None] * sensor
    samples = functions @ channels
    blue = functions @ (light * spec.film_weights()[:, 2])
    residual = blue - samples @ np.linalg.lstsq(samples, blue, rcond=None)[0]
    shape = residual @ functions
    reflectance = .50 + np.array([[-.45], [.45]]) * shape / np.abs(shape).max()
    raw = (reflectance @ channels) / channels.sum(axis=0)
    layers = spec.expose_spectra(reflectance, light)
    same = np.max(np.abs(raw[0]-raw[1]))
    if same > 1.e-11 or reflectance.min() < 0 or reflectance.max() > 1:
        raise ValueError("Unmatched or nonphysical test pair")
    estimate = camera.fit(sensor, light).predict(raw[:1])
    rgb = render.screen(optics.slide().view(film.exposures(np.vstack([layers, estimate]))))
    patches = np.rint(photo.encode_srgb(rgb)*255).astype(int)
    return dict(raw_distance=float(same), film_difference_ev=np.log2(layers[1]/layers[0]).tolist(),
                modeled_slide_de=float(colour.delta_E(*lab(layers), method="CIE 2000")),
                colors=["#%02x%02x%02x" % tuple(row) for row in patches])


def slopes(sensor):
    """Search for chromatic folds and reversed channel response in the material gamut."""
    axis = np.arange(-3., 3.001, .04)
    grid = np.stack(np.meshgrid(axis, axis), axis=-1).reshape(-1, 2)
    minima = []
    for temp in np.r_[np.arange(4000, 10001, 250), np.arange(10500, 25001, 500)]:
        model = skylight.fit(sensor, int(temp))
        uv = grid[(grid @ model.material.boundary.T).max(axis=1) < 1.]

        def response(points):
            return (camera.terms(points, model.material.centers) @ model.material.coefficients
                    + model.correction(points))

        base = response(uv)
        x, y = [(response(uv + step*1.e-5) - base)*1.e5 for step in np.eye(2)]
        det = (x[:, 0]-x[:, 1])*(y[:, 2]-y[:, 1]) - (x[:, 2]-x[:, 1])*(y[:, 0]-y[:, 1])
        diagonal = np.column_stack([x[:, 0], 1 - x[:, 1] - y[:, 1], y[:, 2]])
        minima.append((float(det.min()), float(diagonal.min())))
    return dict(temperatures=len(minima), minimum_chroma_determinant=min(x for x, y in minima),
                minimum_same_channel_slope=min(y for x, y in minima))


def other_cameras(skies, surfaces):
    """Simulate observed responses with measurements and predict with estimated cameras."""
    light = spec.lamp("D55")
    tests = {"sky": .18 * radiance_unit_y(skies.reshape(-1, 401)), "surfaces": surfaces * light}
    stats = {k: defaultdict(list) for k in tests}
    for key, estimate, actual in evidence.sensor_pairs():
        model = skylight.fit(estimate, 5500, reference=light)
        for label, values in tests.items():
            truth = values @ spec.film_weights()
            raw = values @ actual / (light @ actual)
            pair = [benchmark.statistics(np.log2(f(raw)/truth))["rmse"]
                    for f in (model.material.predict, model.predict)]
            stats[label][key].append(pair)
    result = {}
    for label, data in stats.items():
        means = np.array([np.mean(x, axis=0) for x in data.values()])
        result[label] = dict(models=len(means), measurements=sum(map(len, data.values())),
                             median_rmse=np.median(means, axis=0).tolist(),
                             wins=int((means[:, 1] < means[:, 0]).sum()))
    return result


def run(fetch=False):
    skies = field_data.cornell(fetch)
    sets = field_data.surfaces(fetch)
    water = list(field_data.water(fetch))
    japan, lamps = evidence.japan()
    sets["natural_632"] = np.vstack(list(evidence.held_out().values()))
    sets["cie99"] = evidence.development()
    sets["cie_skin"] = evidence.cie_skin()
    results = {"transfer": other_cameras(skies, sets["natural_632"])}
    for cam in ("x2d", "q1"):
        sensor = spec.sensor_weights(cam)
        table = {"cornell": sky_sessions(sensor, skies), "metamers": metamers(sensor),
                 "slopes": slopes(sensor), "japan": daylight_objects(sensor, japan, lamps)}
        for name, surfaces in sets.items():
            data = [exposure(sensor, surfaces*spec.lamp(k), spec.lamp(k), t, known=True)
                    for k, t in STANDARDS[:3]]
            table[name] = scores(np.concatenate(data, axis=1))
        for key, light, radiance in water:
            table["gloria_" + key] = aquatic(sensor, light, radiance)
        results[cam] = table
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="Fetch missing field spectra for evaluation")
    parser.add_argument("--out", type=Path, default=Path(".work/e100-field-check.json"))
    args = parser.parse_args()
    report = run(args.fetch)
    args.out.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print("Wrote", args.out)
