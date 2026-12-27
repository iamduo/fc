"""How much of the K3 gray disagreement is already in the clearest step?

Include out-of-range brightness using the closest physical endpoint first.
Separately compare *increments* in spectral density from each slide's own
GS0. This removes its entire clear-step color, including any residual dyes.
It is a diagnostic, never a white balance or substitute stock model.
"""
import json

import colour
import numpy as np
from scipy.interpolate import interp1d

from research.e100 import film, optics, r7_history, r10_check, series_check, spectral as spec, targets
from research.e100.target_check import appearance


def color(t, relative):
    """Project both data sources from the same 41 spectral samples."""
    if t.shape[-1] != len(targets.WAVE) or np.any(t <= 0):
        raise ValueError("Invalid transmission strip")
    if relative:
        t = t / t[..., :1, :]
    # Let ratios above unity through. This is a spectral density difference.
    fine = interp1d(targets.WAVE, t, axis=-1, bounds_error=True)(spec.NM)
    return appearance(fine, "D50")


def match(ladder, steps):
    """Clamp only the lookup. Keep observed L* intact when computing the error."""
    if np.min(np.diff(ladder[:, 0])) < -1.e-7:
        raise ValueError("Folded response")
    return np.column_stack([np.interp(steps[:, 0], ladder[:, 0], c) for c in ladder.T])


def summarize(pred, obs):
    return dict(steps=len(obs), **r10_check.distribution(colour.delta_E(pred, obs)),
                bias_lab=np.median(pred-obs, axis=0).tolist())


def cohort(groups, ladders, *, curves=None):
    if curves is None:
        curves = series_check.grays()
    groups = list(groups)
    indices = [np.array([list(g.ids).index(f"GS{i}") for i in range(24)]) for g in groups]
    lab = np.stack([g.lab[idx] for idx, g in zip(indices, groups, strict=True)])
    trans = np.stack([g.transmission[idx] for idx, g in zip(indices, groups, strict=True)])
    if not (np.argmax(lab[..., 0], axis=1) == 0).all():
        raise ValueError("Unexpected clearest step")
    absolute = color(trans, False)
    relative = color(trans, True)
    bright = lab[:, 1:, 0].reshape(-1) >= 70.
    observed = lab.reshape(-1, 3)
    result = dict(clear_lab=np.median(lab[:, 0], axis=0).tolist(),
                  spectral_vs_label=summarize(absolute.reshape(-1, 3), observed))
    for k, ladder in ladders.items():
        full = curves[k]
        predicted = match(full, observed)
        li = observed[:, 0]
        row = dict(model_clear_lab=full[-1].tolist(), outside=int(((li < full[0, 0]) | (li > full[-1, 0])).sum()),
                   all=summarize(predicted, observed), brightest=summarize(predicted[::24], observed[::24]),
                   including_clear=summarize(predicted[li >= 70.], observed[li >= 70.]))
        for name, source in (("absolute", absolute), ("relative", relative)):
            # The model ramp is ordered from dark to light. Clear must come first
            # for the division. Omit the self-matched GS0 in both comparisons.
            ramp = color(ladder[::-1, ::10], name == "relative")[::-1]
            goal = source[:, 1:].reshape(-1, 3)
            p = match(ramp, goal)
            outside = (goal[:, 0] < ramp[0, 0]) | (goal[:, 0] > ramp[-1, 0])
            row[name] = dict(all=summarize(p, goal), bright=summarize(p[bright], goal[bright]),
                             outside=int(outside.sum()))
        result[k] = row
    return result


def audit():
    axis = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))
    ladders = series_check.ladders(axis)
    newer = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    return dict(recent=cohort(newer, ladders), historic=cohort(r7_history.unique_batches(), ladders))


if __name__ == "__main__":
    print(json.dumps(audit(), indent=2, allow_nan=False))
