"""Do two already-frozen models make the same predictions?

Evaluation-only companion to series_control. Bypass cameras, metering and
spatial filtering. Give both the same known input spectrum, exposure scale
and CIE observer. Keep the original profiles and development intact.
"""
import json

import colour
import numpy as np
from scipy.optimize import least_squares

from filmcomputer import material, spectra
from filmcomputer.types import Controls
from research.e100 import (evidence, optics as calibration, r6, r10a, r10_check, r17, series_control,
                           series_response, spectral as spec, targets)
from research.e100.r10_check import distribution
from research.e100.target_check import appearance


def summarize(x, y):
    delta = colour.delta_E(x, y, method="CIE 2000")
    return dict(count=len(delta), **distribution(delta), under_one=float(np.mean(delta < 1.)),
                shift_lab=np.median(y-x, axis=0).tolist())


def relative_weights(weights):
    w = np.asarray(weights, float)
    if (w.shape != (len(spec.NM), 3) or not np.all(np.isfinite(w) & (w >= 0.))
            or np.any(w.sum(0) <= 0.)):
        raise ValueError("Expected three nonnegative sensitivity curves")
    return w / (spec.lamp("D55") @ w)


def neutral_unit(slide, light):
    """Dye amounts which transmit one tenth of each XYZ component of the lamp."""
    observer = spec.lamp(light)[:, None] * spec.observer_xyz()
    target = observer.sum(0) * .1

    def residual(amounts):
        return slide.transmittance(amounts) @ observer / target - 1.

    fit = least_squares(residual, np.ones(3), bounds=(0., np.inf), gtol=1.e-12)
    if not fit.success or np.max(abs(residual(fit.x))) > 1.e-9:
        raise ArithmeticError("Cannot assign a unit neutral density")
    return fit.x


def compare_charts(process, optics, w, wt, scale):
    """Two different tests for E-4000 p.4. The sensitivity trace specifies a
    *developed* neutral-density threshold. Do not score overlap as accuracy.
    """
    def overlap(a, b):
        return np.minimum(a, b).T @ spec.lamp("D55")

    chart = spec.film_weights()
    result = {"inputs": {"fc": overlap(w, chart), "r17": overlap(wt, chart)},
              "developed": {}}
    for lamp in ("D50", "D55", "D65", "A"):
        fc_unit = neutral_unit(optics, lamp)
        trial_unit = neutral_unit(r6.slide(), lamp)

        def positive(h):
            return material._density(h/scale, process, Controls(), np.zeros(2))/fc_unit

        def trial(h):
            return r17.develop(h)/trial_unit

        result["developed"][lamp] = dict(fc=series_response.monochrome(positive, w),
                                          r17=series_response.monochrome(trial, wt))
    return result


def fixed_density(optics):
    """Require both sets of dyes to satisfy the same filter readings.

    Use only neutral endpoint bounds here. The common subset has no preference
    for one profile's out-of-range clipping and is explicitly conditional.
    """
    groups = [targets.batch(k) for k in targets.HASHES if k not in calibration.CALIBRATION]
    indices = [~np.char.startswith(g.ids, "GS") for g in groups]
    den = np.vstack([g.densities[i] for i, g in zip(indices, groups, strict=True)])
    labels = np.vstack([g.lab[i] for i, g in zip(indices, groups, strict=True)])
    dark, clear = optics.amounts[[0, -1]]
    current = r10_check.recovered(den, optics.basis, optics.fixed+clear@optics.basis, dark-clear)
    dark, clear = r17.neutral_curve().amounts[[0, -1]]
    basis = r6.slide().basis
    trial = r10_check.recovered(den, basis, clear@basis, dark-clear)
    a, b = [appearance(t, "D50") for t in (current, trial)]
    hits = [np.max(abs(-np.log10(t @ spec.status_a())-den), axis=1) <= .005
            for t in (current, trial)]
    common = hits[0] & hits[1]
    results = {}
    for key, mask in (("all", np.ones(len(common), bool)), ("shared", common)):
        results[key] = dict(difference=summarize(a[mask], b[mask]),
                            fc_error=summarize(labels[mask], a[mask]),
                            r17_error=summarize(labels[mask], b[mask]))
    return results


def run():
    renderer, control, optics = series_control.release()
    process = material._process("reversal")
    # Interpolate the stock's 5 nm linear sensitivities onto the common observer grid.
    w = relative_weights(np.array([np.interp(spec.NM, spectra.WAVELENGTH, col)
                                   for col in process.film.sensitivity.T]).T)
    wt = r17.film_weights()
    d55 = spec.lamp("D55")
    np.testing.assert_allclose(d55 @ wt, 1., atol=1.e-12, rtol=0)
    scale = r10a.meter()["h_m"]/r10a.meter()["meter_level"]

    def released(exposure):
        amount = material._density(exposure, process, Controls(), np.zeros(2))
        return appearance(optics.transmittance(amount), "D50")

    def independent(exposure):
        return appearance(r6.slide().transmittance(r17.develop(exposure * scale)), "D50")

    # A flat reflector lit by equal D55 reproduces the existing neutral audit.
    h = np.geomspace(.004, 1.0, 64)
    flat = h[:, None] * np.ones(3)
    np.testing.assert_allclose(released(flat), appearance(control(h * scale), "D50"), atol=1.e-8)

    natural = evidence.held_out()
    objects = np.vstack(list(natural.values()))
    result = dict(renderer=renderer, independent=r17.identity()["renderer_sha256"],
                  counts={k: len(v) for k, v in natural.items()}, gray=summarize(released(flat), independent(flat)),
                  d55_weight_overlap=np.minimum(w, wt).T @ d55, lights={})
    result["chart"] = compare_charts(process, optics, w, wt, scale)
    result["conditional"] = fixed_density(optics)
    # Compare with the exact 5 nm sensitivity on an identical piecewise-linear
    # input. This checks the effect of choosing a common 1 nm discretization.
    hats = np.stack([np.interp(spec.NM, spectra.WAVELENGTH, row) for row in np.eye(81)])
    coarse = spectra._cie()[1][:, None] * process.film.sensitivity
    coarse /= coarse.sum(0)
    contracted = hats @ (d55[:, None]*wt)
    result["overlap_5nm"] = np.minimum(contracted, coarse).sum(0)
    # No camera white balance, scan neutralization, spectral upsampling of
    # pixels, or readjustment of exposure from one swatch to another.
    for name in ("D55", "D65", "A"):
        light = spec.lamp(name)
        rgb = objects @ (light[:, None] * w)
        trial = objects @ (light[:, None] * wt)
        if not (np.all(rgb > 0.) and np.all(trial > 0.)):
            raise ValueError("Insufficient signal in the spectral controls")
        shifts = np.log2(trial/rgb)
        row = result["lights"][name] = dict(
            layer_rms_ev=np.mean(shifts**2, axis=0)**.5, exposure={})
        for ev in (-2, -1, 0, 1, 2):
            a, b = rgb * np.exp2(ev), trial * np.exp2(ev)
            first, last = released(a), independent(b)
            # Counterfactuals use equal D55-relative channel responses. Changing
            # the sensitivity alone need not commute with changing development.
            row["exposure"][str(ev)] = dict(full=summarize(first, last),
                                            common_fc_input=summarize(first, independent(a)),
                                            common_r17_input=summarize(released(b), last))
        row["surfaces"] = {}
        start = 0
        for key, items in natural.items():
            part = slice(start, start+len(items))
            row["surfaces"][key] = summarize(released(rgb[part]), independent(trial[part]))
            start += len(items)
    return result


if __name__ == "__main__":
    print(json.dumps(run(), default=lambda v: v.tolist(), allow_nan=False, indent=2))
