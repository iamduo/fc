"""E100 series audit. No photographs or renderer tuning in this module."""
import argparse
from functools import lru_cache
import json

import colour
import numpy as np
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from research import e100_spatial as spatial
from research.e100 import balance, detail, film, optics, r6, r7_history, r8, r10_grain
from research.e100 import r10_check as check, r11, r15, r16, reversal, spectral as spec, targets
from research.e100.r6_check import rms
from research.e100.target_check import appearance


def ladders(h):
    """Neutral series in *physical* H, before a meter, sensor or output transform."""
    ray = np.repeat(np.asarray(h)[:, None], 3, axis=1)
    return dict(r5=optics.slide().transmittance(balance.develop(ray)),
                r8_r10a=r6.slide().transmittance(r8.develop(ray)),
                r11_r16=r6.slide().transmittance(r11.neutral_curve().develop(ray)))


@lru_cache(maxsize=1)
def grays():
    axis = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))
    result = {k: appearance(t, "D50") for k, t in ladders(axis).items()}
    if any(np.diff(c[:, 0]).min() < -1.e-8 for c in result.values()):
        raise ArithmeticError("Nonmonotone neutral ramp")
    return result


def gray_test(lab, *, interval=None, curves=None):
    """Same target rows for every method. No fitted offset, no chromatic alignment."""
    if curves is None:
        curves = grays()
    if interval is None:
        interval = (max(c[0, 0] for c in curves.values()), min(c[-1, 0] for c in curves.values()))
    lo, hi = interval
    target = lab[(lab[:, 0] >= lo) & (lab[:, 0] <= hi)]
    if not len(target):
        raise ValueError("No common gray range")
    result = dict(total=len(lab), measured=len(target), interval=[float(lo), float(hi)],
                  below=int((lab[:, 0] < lo).sum()), above=int((lab[:, 0] > hi).sum()))
    for k, c in curves.items():
        if target[:, 0].min() < c[0, 0]-1.e-7 or target[:, 0].max() > c[-1, 0]+1.e-7:
            raise ValueError("Control does not cover the reference interval")
        pred = np.column_stack([np.interp(target[:, 0], c[:, 0], col) for col in c.T])
        result[k] = check.gray_errors(target, pred)
    return result


def cohort(batches):
    """Do not give 23 patches of one slide 23 independent votes on generalization."""
    batches = list(batches)
    prior = check.k3(batches)
    interval = prior["gray"]["interval"]
    groups = [g.lab[np.char.startswith(g.ids, "GS")] for g in batches]
    combined = gray_test(np.vstack(groups), interval=interval)
    if (combined["measured"] != prior["gray"]["measured"]
            or not np.isclose(combined["r8_r10a"]["delta_e00"]["median"],
                              prior["gray"]["r8_physical_and_r10a"]["delta_e00"]["median"], atol=1.e-8)):
        raise ArithmeticError("Changed R10 gray comparison")
    summary = {}
    for g, lab in zip(batches, groups, strict=True):
        test = gray_test(lab, interval=interval)
        summary[g.name] = {k: dict(median=test[k]["delta_e00"]["median"],
                                   bright=test[k]["by_lightness"]["70_and_above"]["median"])
                           for k in grays()}
    # Fixed Kodak dye basis. This checks downstream optics given instrument
    # densities, never the unknown light or development of these targets.
    return dict(gray=combined, batches=summary, known_status=prior["r10a"],
                count=prior["patches"], clear_lab=[lab[np.argmax(lab[:, 0])].tolist() for lab in groups])


def k3():
    return dict(recent=cohort(targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION),
                historic=cohort(r7_history.unique_batches()))


def kodak():
    chart = spec.table("e100_status_a.csv")
    goal = spec.table(spec.charts.PATH.name)[:, 7]
    reference = 10.**-goal
    weights = spec.lamp("D50") * spec.observer_xyz()[:, 1]
    visible = (spec.NM >= 400) & (spec.NM <= 700)
    axis = 10.**np.linspace(*chart[[0, -1], 0], 4097)
    ramp = ladders(axis)
    curves = {}
    for name, result in ladders(10.**chart[:, 0]).items():
        delta = -np.log10(result @ spec.status_a()) - chart[:, 1:]
        luminance = ramp[name] @ weights
        y = reference @ weights
        i = np.searchsorted(luminance, y)
        if not 0 < i < len(luminance):
            raise ArithmeticError("Missing common density")
        p = (y-luminance[i-1])/(luminance[i]-luminance[i-1])
        t = ramp[name][i-1]*(1.-p) + ramp[name][i]*p
        error = -np.log10(t)-goal
        de = colour.delta_E(appearance(t, "D50"), appearance(reference, "D50"))
        curves[name] = dict(pooled=float(rms(delta)), channels=rms(delta, 0).tolist(),
                            peak=abs(delta).max(axis=0).tolist(), combined_delta_e00=float(de),
                            combined_rmse_d=float(rms(error[visible])))
    return dict(steps=len(chart), curves=curves, registration=r11.chemistry())


def visual_one():
    slide = r6.slide()

    def f(x):
        a = r11.neutral_curve().develop(np.full(3, 10.**x))
        return -np.log10(slide.transmittance(a) @ balance.visual()) - 1.

    return 10.**brentq(f, *slide.log_h[[0, -1]])


def grain(width, edge=640, seeds=(11, 41, 137, 809, 3011)):
    """Remeasure on the new neutral at D=1, with an unchanged noise model."""
    pitch = spatial.pitch_um(width)
    w = spatial._aperture(pitch)
    a = r11.neutral_curve().develop(np.full(3, visual_one()))
    eye = balance.visual()
    readings, averages, correlations = [], [], []
    for seed in seeds:
        field = r10_grain.fields((edge, edge), pitch, seed=seed).reshape(-1, 3)
        signal = np.empty(len(field))
        for i in range(0, len(signal), 4096):
            s = slice(i, i+4096)
            t = r10_grain.transmit(np.broadcast_to(a, field[s].shape), pitch, field[s], 1.)
            signal[s] = t @ eye
        src = signal.reshape(edge, edge)
        measured = fftconvolve(src, w, mode="valid")
        readings.append(float(1000*np.log10(measured).std()))
        averages.append(float(-np.log10(measured.mean())))
        correlations.append(float(np.corrcoef(src[:, 1:].ravel(), src[:, :-1].ravel())[0, 1]))
    return dict(aperture_um=48., pitch_um=pitch, rms_1000=float(np.mean(readings)), values=readings,
                density=float(np.mean(averages)), adjacent_correlation=float(np.mean(correlations)))


def mtf(width, *, models=None):
    """Repeat the R10 modulation test after coupling, around our own visual D=1."""
    pitch = spatial.pitch_um(width)
    chart = spatial.chart()
    freq = np.r_[0., chart[:, 0]]
    if freq[-1] > 500./pitch:
        raise ValueError("Beyond the sampling limit")
    kernels = np.array([kernel.sum(0) for kernel in detail.kernels(pitch)]).T
    offsets = (np.arange(len(kernels))-len(kernels)//2)*pitch/1000.
    spread = np.cos(2*np.pi*np.outer(freq, offsets)) @ kernels
    h = visual_one()
    result = {}
    if models is None:
        models = (("r11_r14", r11), ("r15", r15), ("r16", r16))
    for name, model in models:
        low, high = [r6.slide().measure(model.develop(h*(1+sign*1.e-4*spread))) for sign in (-1, 1)]
        dy = high-low
        error = abs(dy[1:]/dy[0])-chart[:, 1:]
        result[name] = dict(pooled=float(rms(error)), rgb=rms(error, 0).tolist())
    return result


def chemistry(n=4096, *, models=None, domain=None, reference=None):
    """Check both the accelerated solver and the underlying conservation laws."""
    if domain is None:
        domain = r8.grid()[[0, -1]]
    if reference is None:
        reference = r11.neutral_curve()
    if models is None:
        models = (("r11_r14", r11), ("r15", r15), ("r16", r16))
    h = 10.**np.random.default_rng(76).uniform(*domain, (n, 3))
    x = np.linspace(*domain, 4097)
    neutral = np.repeat(10.**x[:, None], 3, axis=1)
    result = {}
    for name, model in models:
        if model is r11:
            drives = r11.rates(h.ravel()).reshape(n, 3, 3).diagonal(axis1=1, axis2=2)
            state = reversal.process(drives, reversal.inhibition())
            fine = reversal.process(drives, reversal.inhibition(), steps=192)
        else:
            drives = model.coating().rates(h).diagonal(axis1=1, axis2=2)
            state = model.process(drives, model.gain())
            fine = model.process(drives, model.gain(), steps=192)
        silver = state.first_silver + state.color_silver
        mobile = state.mobile.sum(axis=-1)+state.escaped
        iodine = (state.first_silver*reversal.IODIDE).sum(axis=-1)
        gray = model.develop(neutral)
        difference = abs(gray-reference.develop(neutral)).max()
        def lab(amount):
            return appearance(r6.slide().transmittance(amount), "D50")
        ground = lab(state.amounts)
        result[name] = dict(n=n, ag_error=float(abs(silver-reversal.AG).max()),
                            iodide_error=float(abs(mobile-iodine).max()),
                            maximum_neutral_difference=float(difference),
                            maximum_neutral_reversal=float(np.diff(gray, axis=0).max()),
                            lut_delta_e00=check.distribution(colour.delta_E(lab(model.develop(h)), ground)),
                            finer_delta_e00=check.distribution(colour.delta_E(lab(fine.amounts), ground)))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--k3", action="store_true")
    parser.add_argument("--grain", action="store_true")
    args = parser.parse_args()
    report = dict(kodak=kodak(), chemistry=chemistry())
    if args.k3:
        report["k3"] = k3()
    if args.grain:
        report["grain"] = {str(n): grain(n) for n in (11664, 6016)}
        report["mtf"] = {str(n): mtf(n) for n in (11664, 6016)}
    print(json.dumps(report, indent=2, allow_nan=False))
