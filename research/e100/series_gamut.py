"""Conditional K3 tests for the bright-end hypothesis, independent of release.

No fitted parameter leaves the patch under test. Use only its three instrument
readings to search for three effective layer exposures. Compare transmission
and color afterwards. The resulting exposures need not arise from any real
illuminant or any RGB camera. This is an output-range test only.
"""
import json

import colour
import numpy as np
from scipy.optimize import least_squares

from research.e100 import (optics, r6, r7_history, r7_k3, r10_check, r11, r16, r17,
                           spectral as spec, targets)
from research.e100.r6_check import rms
from research.e100.target_check import appearance


def recover(status, neutral, develop):
    """Search the actual interpolated model, with one dose for each layer.

    Use a monotone neutral lookup to initialize the bounded nonlinear fit.
    Restart misses from the middle of the curve. A miss is not proof that
    no better local solution exists. Keep every residual, including failures.
    """
    target = np.asarray(status, float)
    slide = r6.slide()
    lo, hi = neutral.log_h[[0, -1]]
    free = r7_k3.infer_dyes(target)
    first = np.stack([np.interp(a, c[::-1], neutral.log_h[::-1])
                      for a, c in zip(free.T, neutral.amounts.T, strict=True)], axis=1)
    fitted = np.empty_like(first)
    failures = 0
    for i, initial in enumerate(first):
        def residual(x):
            return slide.measure(develop(10.**x)) - target[i]

        def solve(x):
            return least_squares(residual, x, bounds=(lo, hi), gtol=1.e-10, max_nfev=360)

        solution = solve(initial)
        if abs(solution.fun).max() > .005 or not solution.success:
            retry = solve(np.full(3, .5*(lo+hi)))
            if retry.cost < solution.cost:
                solution = retry
        if not solution.success:
            # Check the result against a different bounded solver at flat knots.
            retry = least_squares(residual, solution.x, bounds=(lo, hi), method="dogbox",
                                  max_nfev=360, gtol=1.e-10)
            if retry.cost <= solution.cost + 1.e-14:
                solution = retry
        failures += int(not solution.success)
        fitted[i] = solution.x
    if not np.isfinite(fitted).all():
        raise ArithmeticError("Invalid inferred layer exposure")
    return fitted, failures


def cohort(groups, *, per_strip=False):
    groups = list(groups)
    density = np.vstack([g.densities for g in groups])
    label = np.vstack([g.lab for g in groups])
    transmission = np.vstack([g.transmission for g in groups])
    colored = np.concatenate([~np.char.startswith(g.ids, "GS") for g in groups])
    group_index = np.repeat(np.arange(len(groups)), [len(g.ids) for g in groups])
    visible = (targets.WAVE >= 400) & (targets.WAVE <= 700)
    slide = r6.slide()
    rows = {}
    matches = {}

    def evaluate(key, pred):
        delta = colour.delta_E(appearance(pred, "D50"), label)
        spectral = -np.log10(pred[:, ::10]/transmission)[:, visible]
        status = -np.log10(pred @ spec.status_a()) - density
        distance = abs(status).max(axis=1)
        match = distance <= .005
        matches[key] = match
        def score(mask):
            tolerances = {str(t): int((mask & (distance <= t)).sum()) for t in (.001, .0025, .005, .01, .02)}
            return dict(count=int(mask.sum()), misses=int((~match & mask).sum()), matched=tolerances,
                        delta_e00=r10_check.distribution(delta[mask]),
                        rms_d=float(rms(spectral[mask])),
                        rms_d_420_680=float(rms(spectral[mask, 2:-2])),
                        status_rms_d=float(rms(status[mask])))
        rows[key] = dict(all_steps=score(np.ones_like(match)), colors=score(colored),
                         grays=score(~colored))
        if per_strip:
            rows[key]["strips"] = {g.name: score(colored & (group_index == j))
                                    for j, g in enumerate(groups)}

    evaluate("free", slide.transmittance(r7_k3.infer_dyes(density)))
    for key, curve, model in (("r16", r11.neutral_curve(), r16), ("r17", r17.neutral_curve(), r17)):
        # Comparison with a simpler box limited by the two neutral endpoints.
        # Interactions can take an individual dye below the lighter neutral.
        dark, end = curve.amounts[[0, -1]]
        evaluate(key+"_box", r10_check.recovered(density, slide.basis, end@slide.basis, dark-end))
        x, failures = recover(density, curve, model.develop)
        evaluate(key, slide.transmittance(model.develop(10.**x)))
        rows[key]["failures"] = failures
        rows[key]["new_range_used"] = int(((x > slide.log_h[-1]+1.e-7).any(axis=1) & colored).sum())
    rows["paired_colors"] = dict(both=int((colored & matches["r16"] & matches["r17"]).sum()),
                                  gained=int((colored & ~matches["r16"] & matches["r17"]).sum()),
                                  lost=int((colored & matches["r16"] & ~matches["r17"]).sum()),
                                  neither=int((colored & ~matches["r16"] & ~matches["r17"]).sum()))
    return rows


def audit():
    newer = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    return dict(recent=cohort(newer), historic=cohort(r7_history.unique_batches()))


if __name__ == "__main__":
    print(json.dumps(audit(), indent=2, allow_nan=False))
