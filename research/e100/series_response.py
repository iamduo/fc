"""Re-expose the sensitivity chart through the frozen film models.

This is internal consistency, including the fit constraint. The historical
flash measurements are development checks on other films, not E100 data.
"""
import argparse
from functools import partial
import io
import json

import numpy as np

from research import camera_fidelity
from research.e100 import (r6, r8, r11, r14, r15, r16, r9_filters, reversal, spectral as spec,
                           step_flash as flash)
from research.e100.r6_check import rms


def monochrome(response, weights):
    """Compare point readings with actual model exposures from 1 nm triangles.

    For sensitivity S, the reported exposure is 1/S erg/cm². A unit-area
    triangular line of that energy produces .683*weights/S in the three
    effective exposures. Solve for the extra stops to get one unit of dye.
    Read the weights *after* all broadband normalization in the real model.
    """
    data = camera_fidelity.checked(camera_fidelity.LOCAL / "e100.csv")
    rows = np.loadtxt(io.BytesIO(data), delimiter=",", skiprows=1)
    if not np.array_equal(spec.NM[::5], rows[:, 0]):
        raise ValueError("Expected point measurements every 5 nm")
    s = rows[:, 1:]
    lines, channels = np.nonzero(s > 0.)
    at = np.arange(len(lines)), channels
    h = .683 * weights[::5][lines] / s[lines, channels, None]

    def amount(ev):
        return response(h*np.exp2(ev[:, None]))[at]

    lo, hi = np.full(len(lines), -3.), np.full(len(lines), 3.)
    if np.any((amount(lo) < 1.) | (amount(hi) > 1.)):
        raise ArithmeticError("Unbracketed threshold")
    for _ in range(32):
        mid = .5*(lo+hi)
        dark = amount(mid) > 1.
        lo, hi = np.where(dark, mid, lo), np.where(dark, hi, mid)
    error = .5*(lo+hi)
    if abs(amount(error)-1.).max() > 1.e-7:
        raise ArithmeticError("Unresolved threshold")
    groups = {}
    for channel, key in enumerate("RGB"):
        use = channels == channel
        single = use & (np.count_nonzero(s[lines], axis=1) == 1)
        v = error[use]
        groups[key] = dict(n=len(v), nonoverlap=int(single.sum()),
                           isolated_median_ev=float(np.median(error[single])),
                           rms_ev=float(rms(v)), median_ev=float(np.median(v)),
                           min_ev=float(v.min()), max_ev=float(v.max()))
    return dict(rms_ev=float(rms(error)), n=len(error), groups=groups,
                centered_rms_ev=float(rms(error-error.mean())))


def isolated(process):
    """Exact isolated donor/receiver interventions, outside any rendering LUT."""
    changes, composite, peaks = {}, {}, {}
    for pair in flash.OBSERVED:
        donor, receiver = pair
        name = flash.name(pair)
        targets = np.array(flash.DENSITIES)
        rates = np.zeros((len(targets), 3))
        lo = np.zeros_like(targets)
        hi = lo + reversal.SATURATED
        for _ in range(40):
            rates[:, receiver] = .5*(lo+hi)
            dark = reversal.record_density(process(rates).amounts, receiver) > targets
            lo, hi = np.where(dark, rates[:, receiver], lo), np.where(dark, hi, rates[:, receiver])
        levels = np.r_[0., np.geomspace(.001, reversal.SATURATED, 113)]
        sweep = np.repeat(rates[:, None, :], len(levels), axis=1)
        sweep[:, :, donor] = levels
        dye = process(sweep).amounts
        direct = reversal.record_density(dye, receiver)
        if np.max(abs(direct[:, 0] - targets)) > 1.e-7:
            raise ArithmeticError("Cannot register the flash wedge")
        shifts = direct-direct[:, :1]
        changes[name] = shifts[:, -1].tolist()
        full = r6.slide().measure(dye[:, [0, -1], :].reshape(-1, 3))[:, receiver].reshape(-1, 2)
        composite[name] = (full[:, 1]-full[:, 0]).tolist()
        peaks[name] = dict(max_d=shifts.max(1).tolist(), max_rate=levels[shifts.argmax(1)].tolist(),
                           fall_to_endpoint_d=(shifts.max(1)-shifts[:, -1]).tolist())
    return dict(analytical=changes, composite=composite, peak=peaks,
                table2=flash.score(changes), table3=flash.score(changes, flash.ALTERNATE))


def beams():
    yield "broad_d55", flash.bands(), spec.lamp("D55")
    yield "broad_warm", flash.bands(), flash.tungsten()
    for green in ("99", "58"):
        for floor in (0., .001):
            filters = [r9_filters.transmission(x, floor=floor) for x in ("29", green, "98")]
            yield f"w{green}_{floor}", np.stack(filters), flash.tungsten()


def filtered(develop, weights):
    """Change optics only, including the donor's direct exposure of the receiver."""
    out = {}
    for name, filters, lamp in beams():
        doses = (filters*lamp) @ weights
        doses = doses/doses.diagonal()[:, None]
        shifts = {flash.name(p): flash.expose(develop, p, doses, 10.**r8.grid()[-1])
                  for p in flash.OBSERVED}
        out[name] = dict(changes=shifts, table2=flash.score(shifts),
                         table3=flash.score(shifts, flash.ALTERNATE))
    return out


def run(*, filters=False):
    s = spec.table(spec.charts.PATH.name)[:, 1:4]
    initial = .683 / (spec.lamp("D55") @ s)
    result = dict(single_h=initial.tolist(), chart={}, isolated={}, sensitivity={}, filters={})
    original = spec.film_weights()
    records = {"r8": (r8.develop, original, None), "r11": (r11.develop, original, None),
               "r14": (r11.develop, r14.film_weights(), r14.calibration()[1]),
               "r15": (r15.develop, r15.film_weights(), r15.coating().calibration()[1]),
               "r16": (r16.develop, r16.film_weights(), r16.coating().calibration()[1])}
    for revision, (develop, weights, residual) in records.items():
        report = monochrome(develop, weights)
        if residual is not None:
            report["before_normalizing"] = residual.tolist()
        if filters:
            result["filters"][revision] = filtered(develop, weights)
        result["chart"][revision] = report
    for k, process in [
        ("r8_r14", partial(reversal.process, strength=reversal.inhibition())),
        ("r15", partial(r15.process, gain=r15.gain())),
        ("r16", partial(r16.process, gain=r16.gain())),
    ]:
        result["isolated"][k] = isolated(process)
    for saturation in (.5, 1., 2.):
        gain = r16.fit_blue(initial[2], saturation=saturation)
        result["sensitivity"][str(saturation)] = dict(
            gain=float(gain), isolated=isolated(partial(r16.process, gain=gain, saturation=saturation)))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--filters", action="store_true")
    print(json.dumps(run(**vars(parser.parse_args())), indent=2, allow_nan=False))
