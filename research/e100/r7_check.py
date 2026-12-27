"""Audit the R7 dye amounts at known H and on finished K3 targets separately."""
import argparse
import json

import colour
import numpy as np
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from research import e100_spatial as spatial
from research.e100 import balance, emulsion, film, optics, r6, r7, spectral as spec
from research.e100.r6_check import lab, rms


def kodak():
    model = r6.slide()
    fit = r7.formation()
    chart = spec.table("e100_status_a.csv")
    h = 10.**chart[:, :1] * np.ones(3)
    stops = np.arange(-3, 4)
    sweep = film.GRAY_H * np.exp2(stops)[:, None] * np.ones(3)
    weights = spec.lamp("D50") * spec.observer_xyz()[:, 1]
    ref = 10.**fit.log_h * np.ones(3)
    pooled = fit.steps.amounts - model.amounts
    report = dict(**fit.metadata(), knots=len(h), pooled=int(np.count_nonzero(pooled)),
                  pool_peak=float(abs(pooled).max()), stops=stops.tolist(),
                  unit_before=fit.steps.develop(ref).tolist(), unit_after=r7.develop(ref).tolist(),
                  luminance_error=float((model.transmittance(r7.develop(ref))
                                         - model.transmittance(fit.steps.develop(ref))) @ weights))
    for key, slide, develop in (("r5", optics.slide(), balance.develop),
                                ("r6", model, model.develop), ("r7", model, r7.develop)):
        error = slide.measure(develop(h)) - chart[:, 1:]
        a = develop(sweep)
        report[key] = dict(knot_rms=rms(error, 0).tolist(), knot_peak=abs(error).max(0).tolist(),
                           lab=lab(slide, a).tolist())
        if key != "r5":
            report[key]["cmy"] = a.tolist()
    return report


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
                                        ("r6", r6.slide(), r6.slide().develop),
                                        ("r7", r6.slide(), r7.develop)):
                exact = lab(slide, develop(film.exposures(truth)))
                estimate = lab(slide, develop(film.exposures(predicted)))
                stats[rev] = np.percentile(colour.delta_E(estimate, exact, method="CIE 2000"),
                                          [50, 95, 100]).tolist()
            result[cam][group] = stats
    return result


def grain(edge=1024, seeds=(11, 41, 137, 809, 3011)):
    """Verify the consequences of leaving R5's grain calibration untouched."""
    model = r6.slide()
    weights = balance.visual()

    def at(x):
        return r7.develop(np.full(3, 10.**x))

    def error(x):
        return -np.log10(model.transmittance(at(x)) @ weights) - 1.

    amount = at(brentq(error, model.log_h[0], model.log_h[-1]))
    result = {}
    for width in (11664, 6016):
        pitch = spatial.pitch_um(width)
        values = []
        for seed in seeds:
            z = emulsion.fields((edge, edge), pitch, seed=seed).reshape(-1, 3)
            pixels = np.empty(len(z))
            for i in range(0, len(z), 4096):
                block = z[i:i+4096]
                t = r6.transmit(np.broadcast_to(amount, block.shape), pitch, block)
                pixels[i:i+len(block)] = t @ weights
            reading = fftconvolve(pixels.reshape(edge, edge), spatial._aperture(pitch), mode="valid")
            values.append(float(np.log10(reading).std()*1000))
        result[str(width)] = dict(mean=float(np.mean(values)), seeds=values)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--k3", action="store_true")
    parser.add_argument("--history", action="store_true")
    parser.add_argument("--colors", action="store_true")
    parser.add_argument("--grain", action="store_true")
    args = parser.parse_args()
    data = {"kodak": kodak()}
    if args.k3 or args.history:
        from research.e100 import r7_k3
        if args.k3:
            data["k3"] = r7_k3.run()
        if args.history:
            from research.e100 import r7_history
            data["history"] = r7_k3.run(batches=r7_history.unique_batches())
    if args.colors:
        data["transfer"] = transfer()
    if args.grain:
        data["grain"] = grain()
    print(json.dumps(data, indent=2, allow_nan=False))
