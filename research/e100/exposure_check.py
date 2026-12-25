"""Optional D55 comparison with the installed RGB engines, outside the renderer.

Hold scene light, white, metering and spectral truth fixed. Provide both a
calibrated RGB conversion from the same camera and the exact colorimetric RGB
of each scene. Neither RGB conversion uses any film-layer target. A separate
transfer test gives the RGB conversion measured sensor data while the new
model still works from estimates. This checks relative exposure, not rendering.
"""
import argparse
from collections import defaultdict
import json
from pathlib import Path

import numpy as np

from research.e100 import benchmark, camera, evidence, field, field_data, skylight, spectral as spec


def rgb_weights():
    """D55 radiance to Bradford-adapted linear Rec.2020 with unit white."""
    d55 = spec.lamp("D55")
    return (spec.observer(d55) / d55[:, None]) @ np.linalg.inv(spec.sp.REC_TO_SCREEN)


def bridge(sensor):
    """Weighted least squares on the same training bank with an exact gray constraint."""
    light = spec.lamp("D55")
    samples, weight = camera.materials()
    raw = (samples * light) @ sensor / (light @ sensor)
    rgb = (samples * light) @ rgb_weights()
    # R-G and B-G are zero on a neutral. Match RGB/G with an intercept of 1.
    differences = np.array([[1., 0.], [-1., -1.], [0., 1.]])
    factor = np.sqrt(weight[:, None]) / raw[:, 1:2]
    x = (raw @ differences) * factor
    y = (rgb - raw[:, 1:2]) * factor
    transform = differences @ np.linalg.lstsq(x, y, rcond=None)[0]
    transform[1] += 1.
    return transform


def compare(engines, radiance, estimated, actual, *, ideal=False):
    light = spec.lamp("D55")
    target = radiance @ spec.film_weights()
    observed = (radiance @ actual) / (light @ actual)
    model = skylight.fit(estimated, 5500, reference=light)
    predictions = {"r3": model.material.predict(observed), "r4": model.predict(observed)}
    feeds = {"camera": observed @ bridge(actual)}
    if ideal:
        feeds["colorimetric"] = radiance @ rgb_weights()
    clipped = {}
    for source, rgb in feeds.items():
        count = int((rgb.min(axis=1) < 0).sum())
        for engine, value in engines(np.maximum(rgb, 0.)).items():
            name = engine + "/" + source
            predictions[name] = value
            clipped[name] = count
    return {k: benchmark.statistics(np.log2(v / target)) | {"negative_rgb_clamped": clipped.get(k, 0)}
            for k, v in predictions.items()}


def transfer(engines, tests):
    """Average repeated measurements within camera before taking model medians."""
    groups = {test: defaultdict(list) for test in tests}
    for name, estimated, actual in evidence.sensor_pairs():
        for test, radiance in tests.items():
            result = compare(engines, radiance, estimated, actual)
            groups[test][name].append({key: row["rmse"] for key, row in result.items()})
    summary = {}
    for key, models in groups.items():
        keys = next(iter(models.values()))[0].keys()
        avg = {method: np.array([np.mean([r[method] for r in records])
                                 for records in models.values()]) for method in keys}
        summary[key] = {method: dict(models=len(values), median=float(np.median(values)),
                                     p95=float(np.percentile(values, 95)),
                                     r4_lower=int((avg["r4"] < values).sum()))
                        for method, values in avg.items()}
    return summary


def gray_control():
    """Solve one slide exposure offset for a standard D55 gray card, without a photo."""
    from scipy.optimize import brentq

    from filmcomputer import catalog, material, slide_view
    from research.e100 import film, optics, render

    controls, bias = material.Controls(), np.zeros(2)
    process = slide_view.for_view(material._process("reversal"), "lightbox")
    reference = np.full((1, 3), film.GRAY)
    layers = spec.sp.expose(reference, catalog.table("reversal", 0, False))
    dyes = material._density(layers, process, controls, bias)
    y = spec.sp.SRGB_TO_XYZ[1]
    released = float(material._finish(dyes, process, controls, bias)[0] @ y)

    def luminance(offset):
        developed = optics.slide().view(film.exposures(reference, offset))
        return float(render.screen(developed)[0] @ y)

    offset = brentq(lambda ev: luminance(ev) - released, -1., 1.)
    return dict(current_y=released, independent_y=luminance(0), diagnostic_ev=offset,
                matched_y=luminance(round(offset, 6)))


def run():
    from research.camera_compare import baselines

    controls = baselines("e100")
    d55 = spec.lamp("D55")
    cornell = field_data.cornell().reshape(-1, len(spec.NM))
    tests = {"natural_632": np.vstack(list(evidence.held_out().values())) * d55,
             "cornell": .18 * field.radiance_unit_y(cornell)}
    results = {"transfer": transfer(controls, tests), "gray": gray_control()}
    japan, _ = evidence.japan()
    tests.update({"japan": japan * d55, "skin": evidence.cie_skin() * d55,
                  "cie99": evidence.development() * d55})
    for key in ("x2d", "q1"):
        sensor = spec.sensor_weights(key)
        results[key] = {name: compare(controls, signal, sensor, sensor, ideal=True)
                        for name, signal in tests.items()}
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path(".work/e100-exposure-check.json"))
    args = parser.parse_args()
    results = run()
    args.out.write_text(json.dumps(results, indent=2, allow_nan=False) + "\n")
    print("Wrote", args.out)
