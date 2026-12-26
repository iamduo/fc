"""R8 audit. Test interactions apart from inherited gray and optical checks."""
import argparse
import json

import colour
import numpy as np
from scipy.spatial import ConvexHull

from research.e100 import balance, film, optics, r6, r7, r7_check, r7_k3, r8
from research.e100 import reversal, spectral as spec, targets
from research.e100.r6_check import lab, rms


def kodak():
    result = r7_check.kodak()
    chart = spec.table("e100_status_a.csv")
    h = 10.**chart[:, :1] * np.ones(3)
    a = r8.develop(h)
    error = r6.slide().measure(a) - chart[:, 1:]
    result["r8"] = dict(knot_rms=rms(error, 0).tolist(), knot_peak=abs(error).max(0).tolist(),
                        neutral_change=float(abs(a-r7.develop(h)).max()))
    return result


def step_flash():
    # US5399466A, Example 2, Table 3. Only the first change sets a coefficient.
    first = {}
    for d, observed in ((1, .31), (2, .35)):
        reply = reversal.probe(d)
        change = np.diff(reply["analytical"]).item()
        first[str(d)] = dict(**reply, observed=observed, fit=d == 1, predicted=change,
                             error=change-observed)
    # A different experimental coating. US6737229B2 Example 2, Table 2,
    # element 2-1. The analytical separation protocol may also differ.
    second = {}
    for donor, receiver, observed in ((0, 1, [.12, .16, .27, .26]), (1, 0, [.23, .24, .20, .15]),
                                      (0, 2, [.16, .22, .20, .15]), (1, 2, [0., -.08, -.14, -.22])):
        pairs = [reversal.probe(d, donor, receiver) for d in (.5, 1., 1.5, 2.)]
        difference = np.array([np.diff(p["analytical"]).item() for p in pairs])
        second["RGB"[donor]+"_to_"+"RGB"[receiver]] = dict(
            observed=observed, predicted=difference.tolist(),
            composite=[np.diff(p["composite"]).item() for p in pairs],
            rms=float(rms(difference-observed)))
    sensitivity = {}
    for reach in (.5, 1., 1.5):
        sensitivity[str(reach)] = [np.diff(reversal.probe(d, reach=reach)["analytical"]).item()
                                   for d in (1., 2.)]
    return dict(film201=first, other_coating=second, distance_sensitivity=sensitivity)


def solver_checks(count=2048):
    """Use the explicit solver off-grid. Check both Ag and I inventories."""
    rng = np.random.default_rng(18)
    h = 10.**rng.uniform(*r6.slide().log_h[[0, -1]], size=(count, 3))
    drive = reversal.neutral_rates(h.ravel()).reshape(-1, 3, 3).diagonal(axis1=1, axis2=2)
    k = reversal.inhibition()
    state = reversal.process(drive, k)
    silver = state.first_silver + state.color_silver
    iodide = (state.first_silver * reversal.IODIDE).sum(axis=1)
    fine = reversal.process(drive, k, steps=4*reversal.STEPS)
    fast = r8.develop(h)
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
    candidate = original
    for _ in range(32):
        previous = candidate
        change = r8.develop(previous)-r7.develop(previous)
        candidate = invert(desired-change)
        if abs(np.log2(candidate/previous)).max() < 1.e-9:
            break
    # Normalize by exposure sum for the convex hull of monochromatic rays.
    w = spec.film_weights()
    w = w[w.sum(axis=1) > 0.]
    eq = ConvexHull((w/w.sum(axis=1, keepdims=True))[:, :2]).equations

    def possible(h):
        xy = (h/h.sum(axis=1, keepdims=True))[:, :2]
        return (xy @ eq[:, :2].T + eq[:, 2] <= 1.e-10).all(axis=1)

    err7 = abs(r6.slide().measure(r7.develop(original))-status[inside]).max(axis=1)
    err8 = abs(r6.slide().measure(r8.develop(candidate))-status[inside]).max(axis=1)
    matched = (err7 < 1.e-5) & (err8 < 1.e-5)
    both = matched & possible(original) & possible(candidate)
    if not both.any():
        raise ValueError("No common inverse solutions")
    delta = abs(np.log2(candidate[both]/original[both])).max(axis=1)
    return dict(interior=int(inside.sum()), matching=int(matched.sum()), plausible=int(both.sum()),
                max_status_error=float(max(err7[both].max(), err8[both].max())),
                largest_layer_ev=r7_k3._percentiles(delta),
                over_tenth=int((delta > .1).sum()))


def k3(groups):
    """Re-evaluate the R7 tests with R8, retaining R7 as a named control."""
    # The R7 audit labels its supplied development function 'r7'. Rename
    # the new score and retrieve the previous control from a separate sweep.
    result = r7_k3.run(develop=r8.develop, batches=groups)
    result["gray"]["r8"] = result["gray"].pop("r7")
    result["gray"]["r7"] = r7_k3.run(batches=groups)["gray"]["r7"]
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
                                        ("r7", r6.slide(), r7.develop),
                                        ("r8", r6.slide(), r8.develop)):
                exact = lab(slide, develop(film.exposures(truth)))
                estimate = lab(slide, develop(film.exposures(predicted)))
                stats[rev] = np.percentile(colour.delta_E(estimate, exact, method="CIE 2000"),
                                          [50, 95, 100]).tolist()
            result[cam][group] = stats
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("k3", "history", "colors", "grain"):
        parser.add_argument("--"+flag, action="store_true")
    args = parser.parse_args()
    data = dict(chemistry=r8.chemistry(), renderer=r8.identity()["renderer_sha256"],
                kodak=kodak(), flash=step_flash(), solver=solver_checks())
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
        np.testing.assert_array_equal(r7.develop(h), r8.develop(h))
        data["grain"] = r7_check.grain()
    print(json.dumps(data, allow_nan=False, indent=2))
