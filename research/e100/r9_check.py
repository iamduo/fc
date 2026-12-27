"""R9 audit. Test interactions apart from inherited gray and optical checks."""
import argparse
import json

import colour
import numpy as np
from scipy.spatial import ConvexHull

from research.e100 import balance, film, optics, r6, r7, r7_check, r7_k3, r8, r8_check, r9
from research.e100 import coating_probe, physical, reversal, step_flash, spectral as spec, targets
from research.e100.r6_check import lab, rms


def kodak():
    result = r8_check.kodak()
    chart = spec.table("e100_status_a.csv")
    h = 10.**chart[:, :1] * np.ones(3)
    a = r9.develop(h)
    error = r6.slide().measure(a) - chart[:, 1:]
    result["r9"] = dict(knot_rms=rms(error, 0).tolist(), knot_peak=abs(error).max(0).tolist(),
                        neutral_change=float(abs(a-r7.develop(h)).max()))
    return result



def flash():
    # Keep both the strength prior and the calibration point explicit.
    result = {}
    for d, measured in ((1, .31), (2, .35)):
        tested = physical.probe(d)
        prediction = np.diff(tested["analytical"]).item()
        old = np.diff(reversal.probe(d)["analytical"]).item()
        result[str(d)] = dict(**tested, fit=d == 1, observed=measured, predicted=prediction,
                              error=prediction-measured, r8=old)
    return dict(film201=result)


def solver_checks(count=2048):
    """Use the explicit solver off-grid. Check both Ag and I inventories."""
    rng = np.random.default_rng(18)
    h = 10.**rng.uniform(*r6.slide().log_h[[0, -1]], size=(count, 3))
    drive = physical.neutral_rates(h.ravel()).reshape(-1, 3, 3).diagonal(axis1=1, axis2=2)
    g = physical.growth()
    state = physical.process(drive, g)
    silver = state.first_silver + state.color_silver
    iodide = (state.first_silver * reversal.IODIDE).sum(axis=1)
    fine = physical.process(drive, g, steps=4*reversal.STEPS)
    fast = r9.develop(h)
    return dict(samples=count, max_silver_error=float(abs(silver-reversal.AG).max()),
                escaped_min=float(state.escaped.min()),
                max_mobile_excess=float((state.mobile.sum(axis=1)-iodide).max()),
                lut_absolute=r7_k3._percentiles(abs(fast-state.amounts)),
                time_absolute=r7_k3._percentiles(abs(fine.amounts-state.amounts)),
                lut_de=r7_k3._percentiles(colour.delta_E(lab(r6.slide(), fast),
                                                        lab(r6.slide(), state.amounts))))


def inverse_example(groups):
    """Two explanations of measured densities with different unknown inputs.

    Restrict to interior solutions achievable under nonnegative spectral
    power on the reference grid. A plausible light need not be the one used.
    No exposure values from this inverse enter any renderer.
    """
    status = np.vstack([g.densities for g in groups])
    desired = r7_k3.infer_dyes(status)
    clear, span = reversal.limits()
    inside = ((desired > clear) & (desired < clear+span)).all(axis=1)
    desired = desired[inside]
    x = np.linspace(*r6.slide().log_h[[0, -1]], 32769)
    a = r7.develop(10.**x[:, None] * np.ones(3))

    def invert(y):
        return 10.**np.column_stack([np.interp(z, row[::-1], x[::-1])
                                      for row, z in zip(a.T, y.T, strict=True)])

    original = invert(desired)

    def solve(model):
        candidate = original
        for _ in range(48):
            previous = candidate
            change = model.develop(previous)-r7.develop(previous)
            candidate = invert(desired-change)
            if abs(np.log2(candidate/previous)).max() < 1.e-9:
                break
        error = abs(r6.slide().measure(model.develop(candidate))-status[inside]).max(axis=1)
        return candidate, error

    # Normalize by exposure sum for the convex hull of monochromatic rays.
    w = spec.film_weights()
    w = w[w.sum(axis=1) > 0.]
    eq = ConvexHull((w/w.sum(axis=1, keepdims=True))[:, :2]).equations

    def possible(h):
        xy = (h/h.sum(axis=1, keepdims=True))[:, :2]
        return (xy @ eq[:, :2].T + eq[:, 2] <= 1.e-10).all(axis=1)

    old, err8 = solve(r8)
    new, err9 = solve(r9)
    matched = (err8 < 1.e-5) & (err9 < 1.e-5)
    both = matched & possible(old) & possible(new)
    if not both.any():
        raise ValueError("No common inverse solutions")
    delta = abs(np.log2(new[both]/old[both])).max(axis=1)
    return dict(interior=int(inside.sum()), matching=int(matched.sum()), plausible=int(both.sum()),
                max_status_error=float(max(err9[both].max(), err8[both].max())),
                largest_layer_ev=r7_k3._percentiles(delta),
                over_tenth=int((delta > .1).sum()))


def k3(groups):
    """Run both models from the same batches, correcting the R7 audit's label."""
    result = r7_k3.run(develop=r9.develop, batches=groups)
    result["gray"]["r9"] = result["gray"].pop("r7")
    result["gray"]["r8"] = r7_k3.run(develop=r8.develop, batches=groups)["gray"]["r7"]
    result["inverse"] = inverse_example(groups)
    return result


def transfer():
    """Recheck the R5 spectral data with each revision's own development law.

    These comparisons probe information lost at camera input. They do not
    tell us which revision renders a real slide most faithfully.
    """
    from research.e100 import evidence, field, field_data

    lamp = spec.lamp("D55")
    groups = dict(sky=film.GRAY*field.radiance_unit_y(field_data.cornell().reshape(-1, 401)),
                  surfaces=np.vstack(list(evidence.held_out().values()))*lamp,
                  skin=evidence.cie_skin()*lamp)
    result = {}
    for cam in ("x2d", "q1"):
        sensor = spec.sensor_weights(cam)
        result[cam] = {}
        for group, rows in groups.items():
            truth, _, predicted = field.exposure(sensor, rows, lamp, 5500, known=True)
            stats = dict(count=len(rows))
            for rev, slide, develop in (("r5", optics.slide(), balance.develop),
                                        ("r9", r6.slide(), r9.develop),
                                        ("r8", r6.slide(), r8.develop)):
                exact = lab(slide, develop(film.exposures(truth)))
                estimate = lab(slide, develop(film.exposures(predicted)))
                stats[rev] = np.percentile(colour.delta_E(estimate, exact, method="CIE 2000"),
                                          [50, 95, 100]).tolist()
            result[cam][group] = stats
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("k3", "history", "colors", "grain", "filters"):
        parser.add_argument("--"+flag, action="store_true")
    args = parser.parse_args()
    data = dict(chemistry=r9.chemistry(), renderer=r9.identity()["renderer_sha256"],
                kodak=kodak(), flash=flash(), solver=solver_checks())
    data.update(step_flash.run(filters=args.filters), coating=coating_probe.run())
    if args.k3:
        data["k3"] = k3([targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION])
    if args.history:
        from research.e100 import r7_history
        data["history"] = k3(r7_history.unique_batches())
    if args.colors:
        data["transfer"] = transfer()
    if args.grain:
        # Same dye amounts and same fluctuations on the entire neutral axis.
        h = np.geomspace(.0001, 10., 4096)[:, None]*np.ones(3)
        np.testing.assert_array_equal(r7.develop(h), r9.develop(h))
        data["grain"] = r7_check.grain()
    print(json.dumps(data, allow_nan=False, indent=2))
