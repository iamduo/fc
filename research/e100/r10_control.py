"""Optional installed Film Computer and R8 comparison, separate from R10.

Run this in the application environment. No output here enters a candidate.
Use the same meter hypothesis, instrument, targets, pitches and seeds as r10_check.
"""
import json

import colour
import numpy as np
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from filmcomputer import grain_sampling, material, slide_view, spectra, versions
from filmcomputer.types import Controls
from research import e100_spatial as spatial
from research.e100 import balance, emulsion, optics, r6, r7_history, r8, r10a, r10_grain
from research.e100 import spectral as spec, targets
from research.e100.r6_check import combined, rms
from research.e100.r10_check import gray_errors, meter_sensitivity, spectra_at
from research.e100.target_check import appearance


def compare():
    key = "reversal"
    renderer = slide_view.fingerprint(key)
    if versions.stock_revision(key, renderer) != "ektachrome100-v3-lightbox":
        raise ValueError("Expected current v3 Lightbox")
    p = material._process(key)
    table = material._table(key, 0)
    dyes = np.array([np.interp(spec.NM, spectra.WAVELENGTH, d) for d in (*p.film.dye, p.film.base)])
    meter = r10a.meter()

    def amount(level):
        rgb = np.asarray(level).reshape(-1, 1) * np.ones(3)
        return material._density(spectra.expose(rgb, table), p, Controls(), np.zeros(2))

    def transmit(d):
        return 10.**(-(d @ dyes[:3] + dyes[3]))

    def registered(h):
        return transmit(amount(h * meter["meter_level"] / meter["h_m"]))

    chart = spec.table("e100_status_a.csv")
    status = -np.log10(registered(10.**chart[:, 0]) @ spec.status_a())
    gray = material._finish(amount(.18), slide_view.for_view(p, "lightbox"), Controls(), np.zeros(2))
    h = .1 * np.exp2(np.linspace(-8, 6, 4097))
    ladder = appearance(registered(h), "D50")
    if np.min(np.diff(ladder[:, 0])) < -1.e-7:
        raise ValueError("Nonmonotonic FC ladder")
    results = dict(renderer=renderer, gray_lightbox_y=float(gray[0] @ spectra.SRGB_TO_XYZ[1]),
                   meter_status_rmse=float(rms(status-chart[:, 1:])))
    ref = appearance(10.**-combined(), "D50")
    charts = [appearance(t, "D50") for t in spectra_at(h).values()] + [ladder]
    lo, hi = max(a[0, 0] for a in charts), min(a[-1, 0] for a in charts)

    def predict(lab):
        return np.column_stack([np.interp(lab[:, 0], ladder[:, 0], c) for c in ladder.T])

    results["sensitivity"] = meter_sensitivity(registered)
    results["combined_equal_l"] = float(colour.delta_E(predict(ref[None, :]), ref)[0])
    recent = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    for name, groups in (("recent", recent), ("historic", r7_history.unique_batches())):
        labs = np.vstack([g.lab[np.char.startswith(g.ids, "GS")] for g in groups])
        target = labs[(labs[:, 0] >= lo) & (labs[:, 0] <= hi)]
        results[name] = dict(measured=len(target), **gray_errors(target, predict(target)))

    eye = balance.visual()
    maximum = p.film.develop(np.full((1, 3), p.film.lo))[0]
    middle = brentq(lambda x: -np.log10(transmit(amount(x))[0] @ eye) - 1., 1.e-6, 10.)
    a = r8.develop(np.full(3, 10.**r10_grain.at_density(1.)))
    edge = 640
    results["grain"] = {}
    for width in (11664, 6016):
        pitch = spatial.pitch_um(width)
        aperture = spatial._aperture(pitch)
        values = {"r8": [], "fc": []}
        for seed in (11, 41, 137, 809, 3011):
            z = emulsion.fields((edge, edge), pitch, seed=seed).reshape(-1, 3)
            tile = np.broadcast_to(amount(middle), (edge, edge, 3)).astype(np.float32).copy()
            grain_sampling.add_noise(tile, (0, 0), (edge, width), key, seed, 1., pitch, maximum)
            tile = tile.reshape(-1, 3)
            signals = np.empty((2, len(z)))
            for i in range(0, len(z), 4096):
                s = slice(i, i+4096)
                signals[0, s] = r6.transmit(np.broadcast_to(a, z[s].shape), pitch, z[s]) @ eye
                signals[1, s] = transmit(np.clip(tile[s].astype(float), 0, maximum)) @ eye
            for name, signal in zip(values, signals, strict=True):
                measured = fftconvolve(signal.reshape(edge, edge), aperture, mode="valid")
                values[name].append(float(1000 * np.log10(measured).std()))
        results["grain"][width] = {k: float(np.mean(v)) for k, v in values.items()}
    return results


if __name__ == "__main__":
    print(json.dumps(compare(), allow_nan=False, indent=2))
