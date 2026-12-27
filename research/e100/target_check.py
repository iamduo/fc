"""Test density-to-spectrum conversion on untrained Ektachrome K3 batches.

No scene light, camera, meter, exposure response, grain or display curve enters
this test. Three Status A readings are known. Predict the rest of the spectrum.
"""
import argparse
import json
from pathlib import Path

import colour
import numpy as np
from scipy.optimize import least_squares

from research.e100 import film, optics, spectral as spec, targets

LAMPS = ("D50", "D65", "A", "FL11", "LED-B1")


def appearance(t, lamp):
    weights = spec.lamp(lamp)[:, None] * spec.observer_xyz()
    return colour.XYZ_to_Lab(t @ weights, illuminant=colour.XYZ_to_xy(weights.sum(axis=0)))


def predict(density, fixed, dyes):
    """Find the best physical mix for the three readings. Flag unattainable colors."""
    weights = spec.status_a()
    try:
        amount = optics.invert(density, dyes, fixed)
    except ValueError:
        # Some comparison models have minimum densities above a reference patch.
        def solve(row):
            def residual(a):
                return -np.log10(10.**(-fixed - a @ dyes) @ weights) - row
            result = least_squares(residual, row, bounds=(0., 10.), gtol=1.e-12)
            if not result.success:
                raise ArithmeticError("Inversion failed")
            return result.x
        amount = np.stack([solve(v) for v in density])
    estimated = 10.**(-fixed - amount @ dyes)
    residual = abs(-np.log10(estimated @ weights)-density).max(axis=1)
    return estimated, residual


def visual_error(transmission, measured):
    """Fourth, unused density reading. Approximate ISO visual with Y under illuminant A."""
    vision = spec.lamp("A") * spec.observer_xyz()[:, 1]
    errors = -np.log10(transmission @ vision) - measured
    return float(np.sqrt(np.mean(errors**2)))


def metrics(predicted, transmission, measured_lab, residual, visual):
    observed = 10.**-optics.interpolate(transmission)
    diff = -np.log10(predicted[:, ::10]/transmission)
    result = dict(count=len(predicted), unattainable=int((residual > 1.e-5).sum()),
                  visual_rmse=visual_error(predicted, visual),
                  transmission_rmse=float(np.sqrt(np.mean((predicted[:, ::10]-transmission)**2))),
                  spectral_rmse=float(np.sqrt(np.mean(diff**2))),
                  rmse_400_700=float(np.sqrt(np.mean(diff[:, 2:33]**2))),
                  rmse_420_680=float(np.sqrt(np.mean(diff[:, 4:31]**2))))
    scores = {}
    for lamp in LAMPS:
        expected = measured_lab if lamp == "D50" else appearance(observed, lamp)
        scores[lamp] = colour.delta_E(appearance(predicted, lamp), expected, method="CIE 2000")
        result[lamp] = dict(zip(("median", "p95", "max"),
                                map(float, np.percentile(scores[lamp], [50, 95, 100])), strict=True))
    return result, scores


def comparison():
    """Opt-in, separate released and R1 controls. Never imported during production."""
    from filmcomputer import material
    from research import e100_independent as r1

    def resample(rows):
        return np.stack([np.interp(spec.NM, spec.sp.WAVELENGTH, row) for row in rows])
    released = material._process("reversal").film
    return {"released": (resample([released.base])[0], resample(released.dye)),
            "r1": (0., resample(r1.slide().absorption))}


def run(include_controls=False):
    groups = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    if len(groups) != 6:
        raise ValueError("Expected six unused K3 batches")
    hold = optics.reserved_ids()
    mask = np.concatenate([[key in hold for key in batch.ids] for batch in groups])
    if mask.sum() != len(hold) * len(groups):
        raise ValueError("Unexpected reserved colors")
    transmission = np.vstack([b.transmission for b in groups])
    lab = np.vstack([b.lab for b in groups])
    labels = np.vstack([b.densities for b in groups])
    visual = np.concatenate([b.visual for b in groups])
    spectra = 10.**-optics.interpolate(transmission)
    precise = -np.log10(spectra @ spec.status_a())
    result = dict(batches=[b.name for b in groups], calibration=list(optics.CALIBRATION),
                  per_batch_reserved=len(hold),
                  reserved_visual_roundtrip=visual_error(spectra[mask], visual[mask]),
                  status_roundtrip=float(np.sqrt(np.mean((precise-labels)**2))),
                  lab_roundtrip=float(np.median(colour.delta_E(appearance(spectra, "D50"), lab))))
    methods = {"r2": (0., film.slide().basis), "r3": optics.fit()}
    if include_controls:
        methods.update(comparison())
    for source, status in [("published", labels), ("integrated", precise)]:
        rows = {key: predict(status, *model) for key, model in methods.items()}
        feasible = np.logical_and.reduce([v[1] <= 1.e-5 for v in rows.values()])
        section = {}
        for scope, subset in [("reserved", mask), ("all", np.ones_like(mask)), ("common", feasible & mask)]:
            for key, (estimated, residual) in rows.items():
                metrics_row, scores = metrics(estimated[subset], transmission[subset],
                                              lab[subset], residual[subset], visual[subset])
                if key == "r2":
                    reference = scores
                if key == "r3":
                    metrics_row["wins_over_r2"] = {name: int((values < reference[name]).sum())
                                                   for name, values in scores.items()}
                section.setdefault(scope, {})[key] = metrics_row
        # Report every batch, including the worst one, at the reserved patch IDs.
        for index, batch in enumerate(groups):
            selected = mask & (np.arange(len(mask)) // 288 == index)
            section[batch.name] = {
                key: metrics(estimated[selected], transmission[selected], lab[selected],
                             residual[selected], visual[selected])[0]
                for key, (estimated, residual) in rows.items()}
        result[source] = section
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--controls", action="store_true", help="Also read released profiles and R1")
    parser.add_argument("--out", type=Path, default=Path(".work/e100-target-check.json"))
    args = parser.parse_args()
    report = run(args.controls)
    args.out.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    for readings in ("published", "integrated"):
        for model, values in report[readings]["reserved"].items():
            print(readings, model, "median %.4f p95 %.4f spectrum %.5f" %
                  (values["D50"]["median"], values["D50"]["p95"], values["spectral_rmse"]))
