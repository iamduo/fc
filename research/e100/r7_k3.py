"""Check relative E100 dye quantities on six K3 batches withheld from calibration.

Status A labels identify effective relative C/M/Y amounts within the chosen dye
model. The K3 files describe developed targets. Their spectra and Lab values
can test this inverse, but the incident exposures and exact emulsion are unknown.
All comparisons below are diagnostics. No results feed back into development.
"""
from itertools import product
import json

import colour
import numpy as np
from scipy.optimize import least_squares

from research.e100 import balance, film, optics, r6, targets
from research.e100.target_check import appearance, visual_error


def _inverse(status, slide):
    """Preserve patches outside the positive model with a bounded fit."""
    if status.ndim != 2 or status.shape[1] != 3 or not len(status) or not np.isfinite(status).all():
        raise ValueError("Expected finite triples of Status A densities")
    try:
        return optics.invert(status, slide.basis, slide.fixed)
    except ValueError:
        if len(status) > 1:
            return np.vstack([_inverse(block, slide) for block in np.array_split(status, 2)])
        row = status[0]
        fit = least_squares(lambda a: slide.measure(a) - row, np.maximum(row, 0.),
                            bounds=(0., np.inf), gtol=1.e-12)
        if not fit.success:
            raise ArithmeticError("Nonnegative dye inversion failed")
        return fit.x[None, :]


def infer_dyes(status):
    """Infer nonnegative amounts from the three density readings alone.

    No separate base spectrum is assumed, consistent with the R6 dye curves.
    """
    return _inverse(np.asarray(status, dtype=float), r6.slide())


def _percentiles(error):
    return dict(zip(("median", "p95", "max"),
                    np.percentile(error, [50, 95, 100]).tolist(), strict=True))


def _rms(error):
    return float(np.sqrt(np.mean(error**2)))


def _optical(groups, labels, amounts, lab, gray, names):
    """Test color and spectral predictions, without any camera or scene model."""
    model = r6.slide()
    actual = np.vstack([g.transmission for g in groups])
    visual = np.concatenate([g.visual for g in groups])
    minimum, maximum = model.amounts.min(axis=0), model.amounts.max(axis=0)
    below, above = amounts < minimum, amounts > maximum
    outside = np.any(below | above, axis=1)
    # Count a patch only if it stays outside at all eight rounding corners.
    # This probes sensitivity to 0.01-D labels, not physical uncertainty.
    persistent = outside.copy()
    mid = np.concatenate([g.ids == "GS12" for g in groups])
    change = np.zeros(3)
    for offset in product((-.005, .005), repeat=3):
        corner = infer_dyes(labels + offset)
        persistent &= np.any((corner < minimum) | (corner > maximum), axis=1)
        change = np.maximum(change, abs(corner[mid] - amounts[mid]).max(axis=0))
    limits = dict(minimum_cmy=minimum.tolist(), maximum_cmy=maximum.tolist(),
                  below_cmy=below.sum(axis=0).tolist(), above_cmy=above.sum(axis=0).tolist(),
                  outside=int(outside.sum()), outside_at_all_rounding_corners=int(persistent.sum()),
                  gs12_max_rounding_change_cmy=change.tolist())

    # These bins use the measured targets' attributes and are never fit.
    chroma = np.linalg.norm(lab[:, 1:], axis=1)
    bins = dict(all=np.ones(len(labels), dtype=bool), gray_strip=gray,
                other_c_below_20=~gray & (chroma < 20),
                other_c_20_to_50=~gray & (chroma >= 20) & (chroma < 50),
                other_c_at_least_50=~gray & (chroma >= 50),
                inside_step_range=~outside, outside_step_range=outside)
    bins.update({g.name: names == g.name for g in groups})
    drawn = (targets.WAVE >= 400) & (targets.WAVE <= 700)
    inner = (targets.WAVE >= 420) & (targets.WAVE <= 680)

    def evaluate(slide, dyes):
        transmission = slide.transmittance(dyes)
        residual = -np.log10(transmission[:, ::10]/actual)
        delta = colour.delta_E(appearance(transmission, "D50"), lab, method="CIE 2000")
        scores = {}
        for key, selection in bins.items():
            e = residual[selection]
            if not len(e):
                scores[key] = dict(count=0)
                continue
            scores[key] = dict(count=len(e), d50=_percentiles(delta[selection]),
                               rms_d_400_700=_rms(e[:, drawn]), rms_d_420_680=_rms(e[:, inner]))
        # These three readings were used for inversion. The round trip
        # diagnoses numerical feasibility only, not reconstruction accuracy.
        roundtrip = abs(slide.measure(dyes) - labels).max(axis=1)
        scores["all"].update(status_roundtrip_peak=float(roundtrip.max()),
                             status_infeasible=int((roundtrip > 1.e-5).sum()),
                             visual_rms=visual_error(transmission, visual),
                             rms_d_by_nm={str(nm): _rms(e) for nm, e in zip(targets.WAVE, residual.T, strict=True)},
                             rms_d_380_780=_rms(residual),
                             transmission_rms=_rms(transmission[:, ::10]-actual))
        return scores

    # R5 has different concentration units and a fixed spectrum. Test that
    # optical basis with the same three readings as a separate control.
    old = optics.slide()
    return dict(step_range=limits, kodak=evaluate(model, amounts),
                r5_control=evaluate(old, _inverse(labels, old)))


def _gray_ladders(develop):
    """The R5 and R6 D55 sweep, without grain, through the three models."""
    h = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))[:, None] * np.ones(3)
    models = {}
    for key, slide, function in (("r5", optics.slide(), balance.develop),
                                 ("r6", r6.slide(), r6.slide().develop),
                                 ("r7", r6.slide(), develop)):
        dyes = function(h)
        lab = appearance(slide.transmittance(dyes), "D50")
        if not np.all(np.isfinite(lab)) or np.any(np.diff(lab[:, 0]) < -1.e-10):
            raise ValueError(f"Invalid {key} gray ladder")
        # Compare chromaticity through each model's own optics. Express dye
        # quantities in Kodak units via Status A only where the bases differ.
        cmy = infer_dyes(slide.measure(dyes)) if key == "r5" else dyes
        models[key] = np.column_stack((lab, cmy))
    return models


def _gray(develop, ids, lab, amounts, names):
    """Match only measured lightness. Never assign an exposure to a K3 patch."""
    models = _gray_ladders(develop)
    lo = max(c[0, 0] for c in models.values())
    hi = min(c[-1, 0] for c in models.values())
    keep = (lab[:, 0] >= lo) & (lab[:, 0] <= hi)
    target = lab[keep]
    cmy = amounts[keep]
    mid = ids[keep] == "GS12"
    if mid.sum() != len(np.unique(names)):
        raise ValueError("Missing common midtone samples")
    result = dict(total=len(lab), in_range=len(target), lightness=[float(lo), float(hi)],
                  gs12_inferred_median_cmy=np.median(cmy[mid], axis=0).tolist())
    for key, curve in models.items():
        predicted = np.column_stack([np.interp(target[:, 0], curve[:, 0], c) for c in curve.T])
        delta = colour.delta_E(predicted[:, :3], target, method="CIE 2000")
        residual = predicted[:, 3:] - cmy
        regions = {}
        light = target[:, 0]
        for name, mask in (("below30", light < 30.), ("30to60", (light >= 30.) & (light < 60.)),
                           ("60up", light >= 60.)):
            if mask.any():
                regions[name] = dict(count=int(mask.sum()), d50=_percentiles(delta[mask]),
                                     cmy_median_error=np.median(residual[mask], axis=0).tolist(),
                                     lab_median_error=np.median(predicted[mask, :3]-target[mask], axis=0).tolist())
        result[key] = dict(d50=_percentiles(delta), regions=regions, cmy_rms=_rms(residual),
                           signed_median_cmy=np.median(residual, axis=0).tolist(),
                           absolute_median_cmy=np.median(abs(residual), axis=0).tolist(),
                           gs12_median_cmy=np.median(predicted[mid, 3:], axis=0).tolist(),
                           batches={name: _percentiles(delta[names[keep] == name]) for name in np.unique(names)})
    return result


def run(develop=None, batches=None):
    """By default check 1,728 patches plus grays at matched lightness.

    Supply a sequence of targets.Target records for an additional cohort.
    Keep each cohort separate from the default report.
    """
    if develop is None:
        from research.e100 import r7
        develop = r7.develop
    if batches is None:
        groups = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
        if len(groups) != 6:
            raise ValueError("Expected six default K3 batches")
    else:
        groups = list(batches)
    if not groups or len({g.name for g in groups}) != len(groups):
        raise ValueError("Provide distinct K3 batches")
    for g in groups:
        if (g.name in optics.CALIBRATION or len(g.ids) != 288 or len(np.unique(g.ids)) != 288
                or np.char.startswith(g.ids, "GS").sum() != 24
                or "GS12" not in g.ids or g.densities.shape != (288, 3)
                or g.lab.shape != (288, 3) or g.visual.shape != (288,)
                or not np.isfinite(g.lab).all() or not np.isfinite(g.visual).all()
                or g.transmission.shape != (288, len(targets.WAVE))
                or not np.all((g.transmission > 0.) & (g.transmission <= 1.))):
            raise ValueError("Expected a withheld K3 batch with 24 grays and full transmission data")
    labels = np.vstack([g.densities for g in groups])
    amounts = infer_dyes(labels)
    ids = np.concatenate([g.ids for g in groups])
    names = np.concatenate([np.repeat(g.name, len(g.ids)) for g in groups])
    lab = np.vstack([g.lab for g in groups])
    gray = np.char.startswith(ids, "GS")
    return dict(batches=[g.name for g in groups], count=len(labels),
                scope="Developed targets only. Incident exposure is unknown. "
                      "Status A round trips check numerical feasibility only.",
                optics=_optical(groups, labels, amounts, lab, gray, names),
                gray=_gray(develop, ids[gray], lab[gray], amounts[gray], names[gray]))


if __name__ == "__main__":
    print(json.dumps(run(), indent=2, allow_nan=False))
