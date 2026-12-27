"""Test R10 illumination on independently measured daylight. No camera tuning.

Use the horizontal irradiance CSV from Balakrishnan et al., SKYSPECTRA,
CIE 2023, DOI 10.25039/x50.2023.OP026. https://zenodo.org/records/8147546
Keep the original private. It is an optional evaluation input only.
"""
import argparse
from collections import defaultdict
import csv
import hashlib
from itertools import groupby
import json
from pathlib import Path

import colour
import numpy as np

from filmcomputer import spectra
from research.e100 import evidence, exposure_check, field, r10a, r10b, skylight, spectral as spec
from research.e100.r6_check import rms
from research.e100.r10_check import distribution

HORIZONTAL = "5c379f445a4ebd8416d26c25f9b8f6d2d3b3560597bfa6a5c3c3f90d7ee538e2"


def horizontal(path):
    """Omit partial visible spectra. Do not invent the missing blue band."""
    with path.open("rb") as file:
        if hashlib.file_digest(file, "sha256").hexdigest() != HORIZONTAL:
            raise ValueError("Unexpected SKYSPECTRA horizontal table")
    groups = defaultdict(list)
    missing = defaultdict(int)
    with path.open() as file:
        rows = csv.reader(file)
        next(rows)
        for (site, _), group in groupby(rows, key=lambda r: r[:2]):
            samples = np.array([(int(r[5]), float(r[6])) for r in group])
            wave, power = samples.T
            if wave[0] > spec.NM[0] or wave[-1] < spec.NM[-1]:
                missing[site] += 1
                continue
            if not np.all(np.diff(wave) > 0):
                raise ValueError("Unexpected irradiance grid")
            groups[site].append(spec.light(np.interp(spec.NM, wave, power)))
    return groups, dict(missing)


def white_test(whites):
    """Film response to a perfect diffuser. Give each method the actual white."""
    whites = np.asarray(whites)
    xyz = whites @ spec.observer_xyz()
    temps = np.rint(field.temperature(whites))
    uv = colour.UCS_to_uv(colour.XYZ_to_UCS(xyz))
    valid = np.isfinite(temps) & (temps >= 4000) & (temps <= 25000)
    projected = colour.temperature.CCT_to_xy_CIE_D(np.clip(temps, 4000, 25000))
    locus = colour.UCS_to_uv(colour.XYZ_to_UCS(colour.xy_to_XYZ(projected)))
    distance = np.linalg.norm(uv - locus, axis=1)
    full = xyz @ r10a.daylight_basis()
    valid &= (distance <= .015) & (full.min(1) >= 0)
    selected = np.flatnonzero(valid)
    if not len(selected):
        raise ValueError("No complete usable daylight spectra")
    old = np.stack([spec.lamp(float(t)) for t in temps[selected]])
    truth = whites[selected] @ spec.film_weights()
    errors = []
    result = dict(total=len(whites), accepted=len(selected), distance_uv=distribution(distance[valid]))
    for key, model in (("r8", old), ("r10a", full[selected])):
        error = np.log2((model @ spec.film_weights()) / truth)
        errors.append(rms(error, axis=1))
        result[key] = dict(rmse_ev=float(rms(error)), by_light=distribution(errors[-1]))
    result["r10a_lower"] = int((errors[1] < errors[0]).sum())
    return result


def surfaces(key, items, whites):
    """Noiseless sensor proxy against the *same* 1 nm Kodak exposure integral.

    Give B a D55-calibrated linear Rec.2020 transform of the balanced camera
    samples. The B test is an RGB input proxy, not the LibRaw color transform.
    Keep FC's development offsets, all metering and grain out of this test.
    """
    sensor = spec.sensor_weights(key)
    bridge = exposure_check.bridge(sensor)
    errors = defaultdict(list)
    for white in whites:
        t = int(round(float(field.temperature(white))))
        xy = white @ spec.observer_xyz() @ r10a.daylight_basis()
        light = dict(kelvin=t, spectrum=xy)
        radiance = items * white
        truth = radiance @ spec.film_weights()
        rgb = (radiance @ sensor) / (white @ sensor)
        estimates = dict(r8=skylight.calibrated(key, t).predict(rgb),
                         r10a=r10a.predictor(key, light).predict(rgb),
                         r10b_rgb=spectra.expose(np.maximum(rgb @ bridge, 0.), r10b.table()))
        for k, values in estimates.items():
            errors[k].append(np.log2(values / truth))
    return {k: dict(count=len(np.vstack(v)), rmse_ev=float(rms(np.vstack(v))),
                    per_layer=rms(np.vstack(v), 0).tolist()) for k, v in errors.items()}


def run(path=None):
    items, sources = evidence.japan()
    whites = [s for s, _ in sources]
    result = dict(japan=white_test(whites), cameras={})
    if result["japan"]["accepted"] != len(whites):
        raise ValueError("Some Japanese daylights are outside the common working range")
    for key in ("x2d", "q1"):
        result["cameras"][key] = dict(japan=surfaces(key, items, whites),
                                       d55=surfaces(key, items, [spec.lamp("D55")]))
    if path:
        sites, result["incomplete"] = horizontal(path)
        result["sites"] = {k: white_test(v) for k, v in sites.items()}
        result["horizontal"] = white_test(np.vstack(list(sites.values())))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--horizontal", type=Path)
    args = parser.parse_args()
    print(json.dumps(run(args.horizontal), allow_nan=False, indent=2))
