"""Illumination audit, kept separate from camera, coating and reference fits."""
import argparse
from collections import defaultdict
import json
from pathlib import Path

import colour
import numpy as np

from research.e100 import (evidence, field, r10a, r10_light, r12, r16, r17, series_camera,
                          skylight, spectral as spec)
from research.e100.r10_check import distribution
from research.e100.r6_check import rms


def illumination(spectra, *, start=380, weights=None):
    """A perfect diffuser with accurately reported white, normalized to unit Y.

    For incomplete observations compare only the reported band. Infer daylight
    coordinates from the three integrals on that same band. Never use imputed
    short wavelengths as measurements. This conditional test cannot validate
    the missing violet or the estimation of white from an actual RAW file.
    """
    spectra = np.asarray(spectra, float)
    band = spec.NM >= start
    if start not in range(380, 701, 2) or spectra.ndim != 2 or spectra.shape[1] != band.sum():
        raise ValueError("Wrong light grid")
    cmf = spec.observer_xyz()[band].copy()
    if start != 380:
        # All supported grids start on an even knot of the Simpson rule.
        cmf[0] *= .5
    valid = np.all(np.isfinite(spectra) & (spectra >= 0.), axis=1) & ((spectra @ cmf[:, 1]) > 0)
    if not valid.any():
        return dict(available=len(valid), invalid=len(valid), outside_temperature=0,
                    off_locus=0, accepted=0, band_nm=[start, 780])
    s = spectra[valid]
    s = s / (s @ cmf[:, 1:2])
    basis = r10a.daylight_basis()
    xyz = s @ cmf
    if start != 380:
        xyz = np.linalg.solve((basis[:, band] @ cmf).T, xyz.T).T
        xyz = xyz / xyz[:, 1:2]
    full = xyz @ basis
    uv = colour.UCS_to_uv(colour.XYZ_to_UCS(xyz))
    temps = np.rint(colour.temperature.uv_to_CCT_Robertson1968(uv)[:, 0])
    inside = np.isfinite(temps) & (temps >= 4000) & (temps <= 25000)
    xy = colour.temperature.CCT_to_xy_CIE_D(np.clip(temps, 4000, 25000))
    locus = colour.UCS_to_uv(colour.XYZ_to_UCS(colour.xy_to_XYZ(xy)))
    distance = np.linalg.norm(uv-locus, axis=1)
    eligible = inside & (distance <= .015) & (full.min(axis=1) >= 0.)
    count = int(eligible.sum())
    report = dict(available=len(valid), invalid=int((~valid).sum()),
                  outside_temperature=int((~inside).sum()), off_locus=int((inside & ~eligible).sum()),
                  accepted=count, band_nm=[start, 780])
    if not count:
        return report
    cct = np.stack([spec.lamp(float(t)) for t in temps[eligible]])
    xy = full[eligible]
    mixtures = {"temperature": cct, "as_reported": xy, "midpoint": .5*(cct+xy)}
    weights = spec.film_weights() if weights is None else weights
    w = weights[band].copy()
    if start != 380:
        w[0] *= .5
    actual = s[eligible] @ w
    scores = {}
    for name, model in mixtures.items():
        observed = model[:, band]
        result = (observed @ w)/(observed @ cmf[:, 1:2])
        delta = np.log2(result/actual)
        scores[name] = rms(delta, 1)
        report[name] = dict(rms_ev=float(rms(delta)), channels_ev=rms(delta, 0).tolist(),
                            per_light=distribution(scores[name]))
    report["midpoint_beats"] = {tag: int((scores["midpoint"] < scores[tag]).sum())
                                for tag in ("temperature", "as_reported")}
    return report


def axes(kelvin):
    def uv(t):
        return colour.xy_to_UCS_uv(colour.temperature.CCT_to_xy_CIE_D(t))
    v = uv(kelvin+1)-uv(kelvin-1)
    v = v/np.linalg.norm(v)
    return {"tint": np.array([-v[1], v[0]]), "temperature": v}


def sensor_errors(key, *, full_color=False):
    """Perturb the reported CIE 1960 uv white or the RAW balance as well.

    Fixed underlying film weights and common R11 development to isolate the
    lighting hypothesis. Zero error always means a measured scene white.
    """
    objects, lights = evidence.japan()
    samples = np.vstack([np.full(401, .18), objects])
    sensor = spec.sensor_weights(key)
    groups = defaultdict(lambda: defaultdict(list))
    for true, _ in lights:
        xyz = true @ spec.observer_xyz()
        uv = colour.UCS_to_uv(colour.XYZ_to_UCS(xyz))
        basis = r10a.daylight_basis()
        truth = (samples*true) @ spec.film_weights()
        rgb = (samples*true) @ sensor / (true @ sensor)
        lab = series_camera.screenless(truth)
        for axis, direction in axes(field.temperature(true)).items():
            for shift in (0., -.002, .002, -.006, .006):
                if not shift and axis != "tint":
                    continue
                point = uv+shift*direction
                reported = colour.xy_to_XYZ(colour.UCS_uv_to_xy(point)) @ basis
                if reported.min() < 0.:
                    continue
                temp = round(float(field.temperature(reported)))
                if not 4000 <= temp <= 25000:
                    continue
                # Keep the metameric part of the original when perturbing WB.
                factor = (true @ sensor) / ((true + reported - xyz @ basis) @ sensor)
                old = skylight.calibrated(key, temp)
                def estimate(source):
                    return r10a.predictor(key, dict(kelvin=temp, spectrum=source))
                models = dict(temperature=old, as_reported=estimate(reported),
                              midpoint=estimate(r12.midpoint(temp, reported)))
                scenarios = {"matrix": rgb, "wb": rgb*factor} if shift else {"exact": rgb}
                for mode, signals in scenarios.items():
                    case = "exact" if not shift else f"{mode}_{axis}_{abs(shift)}"
                    for name, method in models.items():
                        pred = method.predict(signals)
                        errors = np.log2(pred/truth)
                        row = [rms(errors[0]), rms(errors[1:]), np.percentile(abs(errors[1:]).max(1), 95)]
                        if full_color or not shift:
                            delta = colour.delta_E(series_camera.screenless(pred), lab)
                            row.extend([delta[0], np.median(delta[1:]), np.percentile(delta[1:], 95)])
                        groups[case][name].append(row)
    report = {}
    for case, variants in groups.items():
        report[case] = results = {}
        for name, records in variants.items():
            v = np.array(records)
            results[name] = dict(lights=len(records), surfaces_per_light=len(objects),
                                 white_rms_ev=float(rms(v[:, 0])), surface_rms_ev=float(rms(v[:, 1])),
                                 p95_of_white_ev=float(np.percentile(v[:, 0], 95)),
                                 median_p95_worst_layer_ev=float(np.median(v[:, 2])))
            if v.shape[1] == 6:
                results[name]["median_per_light_delta_e00"] = dict(
                    zip(("white", "surface_median", "surface_p95"), np.median(v[:, 3:], 0).tolist()))
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--horizontal", type=Path)
    parser.add_argument("--full-color", action="store_true")
    args = parser.parse_args()
    japan = [s for s, _ in evidence.japan()[1]]
    result = dict(japan=illumination(japan), japan_r16=illumination(japan, weights=r16.film_weights()),
                  japan_r17=illumination(japan, weights=r17.film_weights()))
    if args.horizontal:
        sets, missing = r10_light.horizontal(args.horizontal)
        rows = np.vstack(list(sets.values()))
        result["horizontal"] = dict(incomplete=missing, common=illumination(rows),
                                    r16=illumination(rows, weights=r16.film_weights()),
                                    r17=illumination(rows, weights=r17.film_weights()))
    result["sensor"] = {c: sensor_errors(c, full_color=args.full_color) for c in ("x2d", "q1")}
    print(json.dumps(result, indent=2, allow_nan=False))
