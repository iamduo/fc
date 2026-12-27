"""Independent R10 audit. No photographs, released profiles or calibration writes."""
import argparse
from functools import lru_cache
import json

import colour
import numpy as np
from scipy.optimize import brentq, least_squares
from scipy.signal import fftconvolve

from filmcomputer import grain_sampling, material, optics as fc_optics, spectra
from filmcomputer.types import Controls
from research import e100_spatial as spatial
from research.e100 import balance, detail, film, optics, r6, r7_history, r7_k3, r8, r10a, r10b
from research.e100 import r10_grain, spectral as spec, targets
from research.e100.r6_check import rms
from research.e100.target_check import appearance


def distribution(error):
    return dict(zip(("median", "p95", "max"), np.percentile(error, (50, 95, 100)).tolist()))


def gray_errors(target, prediction):
    """Show the tails too. A smaller median can hide larger misses."""
    delta = colour.delta_E(prediction, target, method="CIE 2000")
    light = target[:, 0]
    bands = {}
    for name, mask in (("below_30", light < 30.), ("30_to_70", (30. <= light) & (light < 70.)),
                       ("70_and_above", light >= 70.)):
        if mask.any():
            bias = np.median(prediction[mask]-target[mask], axis=0)[1:].tolist()
            bands[name] = dict(count=int(mask.sum()), bias_ab=bias, **distribution(delta[mask]))
    return dict(delta_e00=distribution(delta), by_lightness=bands,
                bias_ab=np.median(prediction-target, axis=0)[1:].tolist())


@lru_cache(maxsize=1)
def fc_dyes():
    """Interpolate 5 nm *absorbance* for a common measurement instrument."""
    layer = r10b.layer()
    return np.array([np.interp(spec.NM, spectra.WAVELENGTH, d) for d in (*layer.dye, layer.base)])


def fc_transmit(amount):
    dyes = fc_dyes()
    return 10.**(-(amount @ dyes[:3] + dyes[3]))


def fc_amount(level):
    """Actual, registered FC neutral path with no spatial effects."""
    rgb = np.asarray(level).reshape(-1, 1) * np.ones(3)
    x = spectra.expose(rgb, r10b.table())
    return material._density(x, r10b.process(), Controls(), np.zeros(2))


def spectra_at(h):
    """Compare absolute physical H separately from the two RAW mappings.

    FC has no absolute H interface. For the joint input test only, give both
    .16 at the estimated speed midpoint. Keep R8 as the original control.
    """
    m = r10a.meter()
    level = np.asarray(h) * m["meter_level"] / m["h_m"]
    direct = h[:, None] * np.ones(3)
    source = level[:, None] * np.ones(3)
    a = r6.slide().transmittance(r8.develop(direct))
    old = r6.slide().transmittance(r8.develop(film.exposures(source)))
    b_raw = fc_transmit(r10b.layer().develop(np.log10(direct)))
    b = fc_transmit(fc_amount(level))
    return dict(r8_physical_and_r10a=a, r10b_layer=b_raw,
                r8_meter=old, r10b_meter=b)


def meter_sensitivity(control=None):
    """Perturb just the shared input conversion. Keep all 72 Kodak readings fixed.

    This is an uncertainty check, never an optimization or an exposure preset.
    The optional control takes the same H and returns full spectra.
    """
    chart = spec.table("e100_status_a.csv")
    tests = []
    for step in range(-2, 3):
        ev = step / 6
        h = 10.**chart[:, 0] * np.exp2(ev)
        if control is None:
            data = spectra_at(h)
            curves = dict(r8=data["r8_meter"], r10a=data["r8_physical_and_r10a"],
                          r10b=data["r10b_meter"])
        else:
            curves = dict(fc=control(h))
        error = {k: float(rms(-np.log10(t @ spec.status_a()) - chart[:, 1:]))
                 for k, t in curves.items()}
        tests.append(dict(input_ev=ev, pooled=error))
    return tests


def kodak():
    """Page 3 constrains absolute H. Page 4 gives no corresponding H."""
    chart = spec.table("e100_status_a.csv")
    neutral = spec.table(spec.charts.PATH.name)[:, 7]
    target = 10.**-neutral
    axis = 10.**np.linspace(*chart[[0, -1], 0], 4097)
    curves = spectra_at(axis)
    knots = spectra_at(10.**chart[:, 0])
    results = {}
    visible = (400 <= spec.NM) & (spec.NM <= 700)
    weights = spec.lamp("D50") * spec.observer_xyz()[:, 1]
    for k, samples in knots.items():
        error = -np.log10(samples @ spec.status_a()) - chart[:, 1:]
        ladder = curves[k]
        y = ladder @ weights
        if np.min(np.diff(y)) < -1.e-12 or not y[0] < target @ weights < y[-1]:
            raise ValueError("Unusable Kodak neutral ladder")
        # One matched brightness, with no chromatic degrees of freedom.
        j = np.searchsorted(y, target @ weights)
        f = (target @ weights - y[j-1]) / (y[j] - y[j-1])
        t = ladder[j-1] * (1-f) + ladder[j] * f
        diff = -np.log10(t) - neutral
        delta = colour.delta_E(appearance(t, "D50"), appearance(target, "D50"))
        results[k] = dict(status_a_rmse=rms(error, 0).tolist(), pooled=float(rms(error)),
                          peak=abs(error).max(axis=0).tolist(),
                          combined_at_equal_y=dict(delta_e00=float(delta),
                                                   rmse_d_400_700=float(rms(diff[visible]))))
    ln = {}
    patch = np.full((1, 1, 3), film.GRAY)
    for name, function, kwargs in (("r8", r8.render, {}), ("r10a", r10a.render, {}),
                                   ("r10b", r10b.render, dict(halation=0.))):
        rgb = function(patch, grain=0., diffusion=0., **kwargs)[0, 0]
        ln[name] = float(rgb @ spectra.SRGB_TO_XYZ[1])
    return dict(count=len(chart), curves=results, meter=r10a.meter(), sensitivity=meter_sensitivity(),
                fc_offsets=r10b.process().offsets.tolist(), gray_lightbox_y=ln)


def gray_strips(groups):
    """K3 grays at matched D50 L*. A single global EV has no effect on this test."""
    lab = np.vstack([g.lab[np.char.startswith(g.ids, "GS")] for g in groups])
    h = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))
    ladders = {k: appearance(t, "D50") for k, t in spectra_at(h).items() if k != "r8_meter"}
    if any(np.diff(curve[:, 0]).min() < -1.e-8 for curve in ladders.values()):
        raise ValueError("Nonmonotone gray ladder")
    lo = max(c[0, 0] for c in ladders.values())
    hi = min(c[-1, 0] for c in ladders.values())
    target = lab[(lab[:, 0] >= lo) & (lab[:, 0] <= hi)]
    result = dict(total=len(lab), measured=len(target), interval=[float(lo), float(hi)])
    for k, curve in ladders.items():
        predicted = np.column_stack([np.interp(target[:, 0], curve[:, 0], c) for c in curve.T])
        result[k] = gray_errors(target, predicted)
    return result


def recovered(status, dyes, fixed, maximum):
    """Fit only three density readings, respecting both limits of the dye model."""
    minimum = np.zeros(3)
    slide = optics.Slide(np.zeros(2), np.stack((maximum, minimum)), dyes, fixed)
    a = r7_k3._inverse(status, slide)
    # Refit the few impossible patches with upper and lower bounds.
    beyond = (a > maximum).any(axis=1)
    for i in np.flatnonzero(beyond):
        fit = least_squares(lambda x: slide.measure(x) - status[i], np.minimum(a[i], maximum),
                            bounds=(minimum, maximum), gtol=1.e-12)
        if not fit.success:
            raise ArithmeticError("Failed bounded status inversion")
        a[i] = fit.x
    return slide.transmittance(a)


def k3(groups):
    """Held-out spectra and labels of developed film. Exposure and lighting unknown."""
    groups = list(groups)
    if (not groups or len({g.name for g in groups}) != len(groups)
            or any(len(np.unique(g.ids)) != 288 or np.char.startswith(g.ids, "GS").sum() != 24
                   for g in groups)):
        raise ValueError("Expected unique 288-patch K3 batches with 24 gray labels")
    t = np.vstack([g.transmission for g in groups])
    lab = np.vstack([g.lab for g in groups])
    status = np.vstack([g.densities for g in groups])
    visible = (400 <= targets.WAVE) & (targets.WAVE <= 700)
    result = dict(batches=[g.name for g in groups], patches=len(t), gray=gray_strips(groups))
    # Both have the same physical clear and dark limits. A includes the
    # residual dye in its amounts. B stores that part as base absorption.
    high, low = r6.slide().amounts[[0, -1]]
    for key, dyes in (("r10a", r6.slide().basis), ("r10b", fc_dyes()[:3])):
        pred = recovered(status, dyes, low @ dyes, high-low)
        residual = abs(-np.log10(pred @ spec.status_a()) - status).max(axis=1)
        error = -np.log10(pred[:, ::10] / t)
        delta = colour.delta_E(appearance(pred, "D50"), lab, method="CIE 2000")
        result[key] = dict(delta_e00=distribution(delta), rmse_d_400_700=float(rms(error[:, visible])),
                           outside_rounding=int(np.count_nonzero(residual > .005)),
                           batch_medians={g.name: float(np.median(d)) for g, d in
                                          zip(groups, np.split(delta, len(groups)), strict=True)})
    return result


def cohorts():
    """Keep earlier calibration data separate from the two comparison groups."""
    return dict(recent=k3(targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION),
                historic=k3(r7_history.unique_batches()),
                legacy_calibration=k3(targets.batch(n) for n in optics.CALIBRATION))


def fc_visual_step():
    def density(x):
        return -np.log10(fc_transmit(fc_amount([x]))[0] @ balance.visual())
    return brentq(lambda x: density(x) - 1., 1.e-6, 10.)


def mtf(width):
    """Horizontal small-signal response about a D=1 daylight patch.

    First measure the actual optical impulse responses. Then propagate a
    small matched modulation through the nonlinear development, normalizing
    each Status A record by its own DC contrast. Include FC's first-order
    inhibition response. This is a simulation diagnostic, not an exact
    recreation of Kodak's MTF instrument or test illumination.
    """
    pitch = spatial.pitch_um(width)
    chart = spatial.chart()
    freqs = np.r_[0., chart[:, 0]]
    if freqs[-1] > 500. / pitch:
        raise ValueError("Test frequencies above Nyquist")

    def transfer(taps):
        offsets = (np.arange(len(taps)) - len(taps)//2) * pitch / 1000.
        return np.cos(2*np.pi * np.outer(freqs, offsets)) @ taps

    spread_a = transfer(np.array([kernel.sum(0) for kernel in detail.kernels(pitch)]).T)
    impulse = np.zeros((1, 2049, 3))
    impulse[0, 1024] = 1.
    temp = np.empty(impulse.shape[:2])
    spread = impulse.copy()
    fc_optics._optical(spread, pitch, r10b.OPTIC, 1., 1., temp)
    spread_b = transfer(spread[0])
    # Linearize the tanh inhibition at zero difference on a constant field.
    fc_optics._adjacency(impulse, pitch, r10b.OPTIC, 1., temp)
    adjacency = 1. + (1. - transfer(temp[0]))[:, None] * r10b.OPTIC.inhibition
    eps = 1.e-4
    h = 10.**r10_grain.at_density(1.)
    base = fc_visual_step()
    density = {}
    for sign in (-1, 1):
        a = r8.develop(h * (1. + sign*eps*spread_a))
        b = material._density(base * (1. + sign*eps*spread_b), r10b.process(),
                              Controls(), np.zeros(2))
        density[sign] = (r6.slide().measure(a), -np.log10(fc_transmit(b) @ spec.status_a()))
    ca, cb = np.subtract(density[-1], density[1])
    result = dict(samples=len(chart), pitch_um=pitch)
    for key, contrast in (("r10a", ca), ("r10b", cb * adjacency)):
        modeled = abs(contrast[1:] / contrast[0])
        error = modeled - chart[:, 1:]
        result[key] = dict(rmse_rgb=rms(error, 0).tolist(), pooled=float(rms(error)))
    return result


def grain_test(width, edge=640, seeds=(11, 41, 137, 809, 3011)):
    """Measure the transmission before display over a 48 µm circular aperture."""
    pitch = spatial.pitch_um(width)
    aperture = spatial._aperture(pitch)
    eye = balance.visual()
    a = r10_grain.reference()[0]
    p = r10b.process()
    maximum = p.film.develop(np.full((1, 3), p.film.lo))[0]

    b = fc_amount([fc_visual_step()])[0]
    readings = {"r10a": [], "r10b": []}
    for seed in seeds:
        z = r10_grain.fields((edge, edge), pitch, seed=seed).reshape(-1, 3)
        tile = np.broadcast_to(b, (edge, edge, 3)).astype(np.float32).copy()
        grain_sampling.add_noise(tile, (0, 0), (edge, width), r10b.STOCK, seed, 1., pitch, maximum)
        tile = tile.reshape(-1, 3)
        signals = np.empty((2, len(z)))
        for i in range(0, len(z), 4096):
            s = slice(i, i+4096)
            amounts = np.broadcast_to(a, z[s].shape)
            signals[0, s] = r10_grain.transmit(amounts, pitch, z[s], 1.) @ eye
            signals[1, s] = fc_transmit(np.clip(tile[s].astype(float), 0, maximum)) @ eye
        for name, signal in zip(readings, signals, strict=True):
            measured = fftconvolve(signal.reshape(edge, edge), aperture, mode="valid")
            readings[name].append(float(1000 * np.log10(measured).std()))
    return {k: dict(mean=float(np.mean(v)), seeds=v) for k, v in readings.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--k3", action="store_true")
    parser.add_argument("--grain", action="store_true")
    args = parser.parse_args()
    report = dict(kodak=kodak())
    if args.k3:
        report["k3"] = cohorts()
    if args.grain:
        report["grain"] = {width: grain_test(width) for width in (11664, 6016)}
        report["mtf"] = {width: mtf(width) for width in (11664, 6016)}
    print(json.dumps(report, allow_nan=False, indent=2))
