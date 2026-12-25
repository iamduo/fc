"""Reproduce the R3 synthetic fit. The solver sees only analytic reflectances."""
import json

import colour
import numpy as np
from scipy.optimize import minimize

from filmcomputer import spectra
from . import chemistry as chem, halation, interaction


def surfaces():
    """Dark and light backgrounds with a peak or dip of varying bandwidth."""
    centers = np.arange(415, 686, 15)
    width = np.array([22., 40., 68.])[:, None]
    peaks = np.exp(-.5*((chem.NM-centers[:, None, None])/width)**2).reshape(-1, len(chem.NM))
    shapes = np.vstack((peaks, 1.-peaks))
    return np.vstack([floor+(1.-floor)*shapes for floor in (.08, .30, .60)])


def reference(patches):
    light = chem.lamp("T3200")
    r = patches * (chem.MID / (patches @ (chem.observer()[:, 1] * light)))[:, None]
    target = r @ chem.view_weights(light)
    h = chem.REFERENCE + np.log10((r @ (light[:, None] * halation.weights(0))) / chem.MID)
    return h, target, (r.max(1) <= 1.) & (target.min(1) > 0.) & (target.max(1) < 1.)


def lab(linear):
    return colour.XYZ_to_Lab(linear.clip(0., 1.) @ spectra.SRGB_TO_XYZ.T)


def separation(k):
    """Small signal single-layer / neutral Status M gamma near metered gray."""
    f = chem.film()
    h = np.full(3, chem.REFERENCE)
    slopes = (f.develop(h+.01) - f.develop(h-.01)) / .02
    t = 10.**-(f.develop(h[None, :]) @ f.dye)
    j = chem.jacobian(t, f.dye, f.weighted)[0]
    m = k * slopes
    change = slopes[:, None] * (np.diag(1 + m.sum(1)) - m)
    return np.diag(j @ change) / (j @ slopes)


def simulate(h, k):
    lamp = chem.enlarger(np.full(3, chem.REFERENCE))
    return lab(chem.print_exact(chem.film().develop(interaction.effective(h, k)), lamp))


def fit():
    h, target, valid = reference(surfaces())
    h, target = h[valid], lab(target[valid])

    def matrix(x):
        k = np.zeros((3, 3))
        k[~np.eye(3, dtype=bool)] = x
        return k

    def cost(x):
        return np.mean(colour.delta_E(simulate(h, matrix(x)), target)**2)

    # Loose guard against excessive color separation. Kodak's experimental
    # C-41 examples are context only. The printed 800T chart cannot constrain K.
    solved = minimize(cost, np.full(6, .2), method="SLSQP", bounds=[(0., 1.5)]*6,
                      constraints=[dict(type="ineq", fun=lambda x: 1.60 - separation(matrix(x)))],
                      options={"ftol": 1.e-9})
    if not solved.success:
        raise ValueError(solved.message)
    return matrix(solved.x), np.sqrt(solved.fun), int(valid.sum())


def test_set(k):
    # Synthetic test of chromatic fidelity, not a measurement of film.
    checker = list(colour.SDS_COLOURCHECKERS["BabelColor Average"].values())[:18]
    samples = np.stack([np.interp(chem.NM, s.wavelengths, s.values) for s in checker])
    h, target, valid = reference(samples)
    ref = lab(target)
    out = simulate(h, k)
    d = colour.delta_E(ref, out)
    ratio = np.linalg.norm(out[:, 1:], axis=1) / np.linalg.norm(ref[:, 1:], axis=1)
    return dict(count=len(samples), in_range=int(valid.sum()), median=float(np.median(d)),
                p95=float(np.percentile(d, 95)), mean_chroma_ratio=float(ratio.mean()))


if __name__ == "__main__":
    k, rmse, count = fit()
    print(json.dumps(dict(k=k.tolist(), synthetic_count=count, fit_rmse=rmse,
                          gamma=separation(k).tolist(), r2=test_set(np.zeros_like(k)),
                          r3=test_set(interaction.INHIBITION)), indent=2))
