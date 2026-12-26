"""Hold outdoor spectral radiance fixed as the reported camera white varies.

Morimoto et al., CC BY 4.0, https://doi.org/10.5281/zenodo.13384475.
Use the numeric MAT arrays, never the RGB illustrations. All camera signals
and film measurements below are integrations, not physical slide exposures.
"""
import argparse
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile

import colour
import numpy as np
from scipy.io import loadmat

from research.e100 import r10a, r14, r16, r17, series_camera, series_white, spectral as spec
from research.e100.r6_check import rms

CHECKS = ("c658dc9d80038831f2e381d561ea8da8", "512ad57120722caddc8b2f979f22f3ea",
          "c1eab3867bdbf2169d61ef2e4c167e44", "243de2e8cf998a019b918b28e2f2343b",
          "fadcfc2f93d6a93509e963ae4b90f077", "46e4280528de1f91837a64916034eab4")
BAND = (spec.NM >= 400) & (spec.NM <= 700)
D55 = spec.lamp("D55")


def sample_grid(h, w, side=64):
    """Cell centers uniform in longitude and sine latitude on a 2:1 panorama."""
    z = (np.arange(side)+.5)*2/side - 1.
    y = np.floor(np.arccos(-z)/np.pi*h).astype(int)
    x = np.floor((np.arange(2*side)+.5)/(2*side)*w).astype(int)
    return np.ix_(y, x)


def spectra(folder, index):
    name = f"outdoor_scene{index}"
    file = folder / (name+".zip")
    with file.open("rb") as f:
        if hashlib.file_digest(f, "md5").hexdigest() != CHECKS[index-1]:
            raise ValueError("Unexpected outdoor map revision")
    with ZipFile(file) as book, book.open(name+".mat") as stream:
        data = loadmat(stream, variable_names=("radiance", "wls"))
    samples = data["radiance"]
    wl = data["wls"].ravel()
    if (not np.array_equal(wl, np.arange(400, 701, 10)) or samples.ndim != 3
            or samples.shape[2] != len(wl) or abs(samples.shape[0]*2-samples.shape[1]) > 3):
        raise ValueError("Unexpected map dimensions or spectral range")
    grid = samples[sample_grid(*samples.shape[:2])].reshape(-1, len(wl))
    del samples, data
    valid = np.all(np.isfinite(grid) & (grid >= 0.), 1) & (grid.max(1) > 0.)
    signal = np.array([np.interp(spec.NM[BAND], wl, row) for row in grid[valid]])
    observer = spec.observer_xyz()[BAND, 1].copy()
    observer[[0, -1]] *= .5
    luminance = signal @ observer
    scale = .18 / np.median(luminance)
    return signal*scale, dict(sampled=len(grid), accepted=len(signal), excluded=int((~valid).sum()),
                              scale=float(scale))


def target(signal, weights):
    # Normalize each record on D55 over precisely the observed wavelengths.
    band = weights[BAND]
    return signal @ band / (D55[BAND] @ band)


def tail_test(signal, weights):
    """Stress alternatives only. A factor of two is not an upper physical bound."""
    base = signal @ weights[BAND]
    reference = target(signal, weights)
    tail = weights[spec.NM < 400].sum(0)
    lab = series_camera.screenless(reference, r16.develop)
    out = {}
    for scale in (0., 1., 2.):
        delta = base + scale*signal[:, :1]*tail
        out[str(scale)] = compare(delta, reference, lab)
    return out


def compare(prediction, expected, lab):
    error = np.log2(prediction/expected)
    delta = colour.delta_E(series_camera.screenless(prediction, r16.develop), lab)
    return dict(rms_ev=float(rms(error)), channel_ev=rms(error, 0).tolist(),
                median_de00=float(np.median(delta)), p95_de00=float(np.percentile(delta, 95)))


def mean(cases):
    """Equal weight per condition. Color values are means of the within-case statistics."""
    return dict(rms_ev=float(rms(np.array([v["rms_ev"] for v in cases]))),
                median_de00=float(np.mean([v["median_de00"] for v in cases])),
                p95_de00=float(np.mean([v["p95_de00"] for v in cases])))


def panel(signal, key):
    sensor = spec.sensor_weights(key)
    white = D55 @ sensor
    camera = signal @ sensor[BAND] / white
    expected = target(signal, r16.film_weights())
    lab = series_camera.screenless(expected, r16.develop)

    def score(prediction):
        return compare(prediction, expected, lab)

    fixed = r16.predictor(key, dict(kelvin=5500, spectrum=D55))
    result = dict(raw_d55=score(fixed.predict(camera)), settings={}, stress={})
    for name in ("D50", "D55", "D65", "D75", 8500):
        source = spec.lamp(name)
        shift = series_white.ratios((source @ sensor)/white)
        rgb = camera/shift
        temp, mid, _ = series_white.lamp_change(source, "exact", 0.)
        data = dict(kelvin=temp, spectrum=mid)
        full = source @ spec.observer_xyz() @ r10a.daylight_basis()
        prior = r10a.predictor(key, dict(kelvin=temp, spectrum=full))
        # All camera estimates are read through R16 against the same reference.
        result["settings"][str(name)] = dict(
            balanced_d55=score(fixed.predict(rgb)), r10a=score(prior.predict(rgb)),
            r14=score(r14.predictor(key, data).predict(rgb)), r16=score(r16.predictor(key, data).predict(rgb)),
            r17=score(r17.predictor(key, data).predict(rgb)))
    source = spec.lamp("D65")
    shift = series_white.ratios((source @ sensor)/white)
    rgb = camera/shift
    trials = [("exact", 0.), *((k, v) for k in ("matrix_tint", "matrix_temperature") for v in (-.004, .004))]
    for kind, amount in trials:
        temp, mid, _ = series_white.lamp_change(source, kind, amount)
        model = r16.predictor(key, dict(kelvin=temp, spectrum=mid))
        gains = series_white.factors(np.vstack([shift, shift*np.exp2(series_white.SIGNS*.05)]), sensor, mid)
        for tag, cases in (("nominal", gains[:1]), ("offset", gains[1:])):
            out = {}
            base = score(model.predict(rgb))
            for i, method in enumerate(series_white.DIRECT):
                out[method] = base if i == 0 else mean([score(model.predict(rgb*f[i])) for f in cases])
            result["stress"][f"{tag}_{kind}_{amount}"] = out
    return result


def aggregate(maps, key):
    results = [item[key] for item in maps]
    combined = dict(raw_d55=mean([r["raw_d55"] for r in results]))
    for test in ("settings", "stress"):
        out = {}
        groups = {"all": list(results[0][test])} if test == "settings" else {
            part: [k for k in results[0][test] if k.startswith(part)] for part in ("nominal", "offset")}
        for part, cases in groups.items():
            out[part] = {method: mean([r[test][k][method] for r in results for k in cases])
                         for method in results[0][test][cases[0]]}
        combined[test] = out
    return combined


def run(folder):
    maps = []
    for i in range(1, len(CHECKS)+1):
        signal, info = spectra(folder, i)
        item = dict(index=i, **info, tail=tail_test(signal, r16.film_weights()))
        for key in ("x2d", "q1"):
            item[key] = panel(signal, key)
        maps.append(item)
    return dict(maps=maps, summary={k: aggregate(maps, k) for k in ("x2d", "q1")},
                tails={key: mean([m["tail"][key] for m in maps]) for key in maps[0]["tail"]})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, required=True)
    print(json.dumps(run(parser.parse_args().folder), indent=2, allow_nan=False))
