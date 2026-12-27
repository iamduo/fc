"""External process sensitivity check, Kodak Z-119 ch. 15, charts 1 and 11.

Neither the historic E100G emulsion nor the absolute developer response
is known to match the current stock. Compare only directions of change.
A perturbation in the external bath enters the blue-facing boundary and
diffuses inward. It is separate from the local inhibitor in R15/R16.
"""
import argparse
import hashlib
import io
from itertools import product
import json
from pathlib import Path

import numpy as np

from research.e100 import r6, r7, r11, r15, r16, r17, reversal as rev, spectral as spec

SOURCE = "618f339a73bdd623df490665df5331f3dc30dcd7c6930adf6d666c2b4490df3b"
BANDS = ("max", "high", "low", "toe", "min")
HIGH = (2., 2.36, 2.6)
LOW = (.8, 1.01, 1.3)


def read(path):
    """Use vector coordinates, not optical character recognition or transcribed ordinates."""
    import pdfplumber

    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != SOURCE:
        raise ValueError("Expected the pinned Kodak process charts")
    result = {}
    with pdfplumber.open(io.BytesIO(data)) as doc:
        for chart, key in ((1, "temperature"), (11, "iodide")):
            page = doc.pages[chart]
            curves = [c for c in page.curves if c["x1"] < page.width/2]
            if (len(curves) != 15 or "E100G" not in page.extract_text()
                    or key.upper() not in page.extract_text()):
                raise ValueError("Unknown E100G process graph")
            colors = np.array([c["stroking_color"] for c in curves])
            if not np.array_equal(colors, np.tile(np.eye(3), (5, 1))):
                raise ValueError("Expected RGB order in each density band")
            xy = np.array([c["pts"] for c in curves]).reshape(5, 3, 7, 2)
            if not np.all(np.diff(xy[..., 0], axis=-1) > 19.):
                raise ValueError("Unexpected sampling interval")
            y = xy[..., 1]
            if np.max(np.ptp(y[..., 3], axis=1)) > .01:
                raise ValueError("Missing common normal point")
            # The HD and LD zero lines are separated by ten 0.05-D divisions.
            scale = (y[2, 0, 3]-y[1, 0, 3])/.5
            if not 246. < scale < 248.:
                raise ValueError("Unexpected density axis")
            result[key] = (y[..., 3:4] - y) / scale
    return result


def response(rate, gain, saturation, bath=0., *, equilibrated=False, steps=rev.STEPS, limits=rev.limits):
    """One-sided derivative about the unperturbed bath, with no new stock parameters.

    For a constant concentration c, propagation over a diffusion half-step
    is (mobile-c*WIDTH) @ half + c*WIDTH. This preserves a uniform field
    at the bath concentration even as old material leaves the coating.
    """
    hazard = np.repeat(rate, 2, axis=-1) * rev.SPEED
    remaining = np.ones_like(hazard)
    boundary = bath * rev.WIDTH / rev.inhibition()
    mobile = np.zeros_like(hazard) + (boundary if equilibrated else 0.)
    tracer = np.zeros_like(hazard)
    inventory = rev.AG * rev.IODIDE
    donors = np.array([1., 1., 1., 1., 0., 0.])
    activity = rev.inhibition() / rev.WIDTH
    for dt, half in zip(*rev.transport(steps), strict=True):
        incoming = (mobile-boundary) @ half + boundary
        remote = tracer @ half
        effective = incoming.copy()
        effective[..., 4:] += (gain-1.)*remote[..., 4:]
        dose = hazard * dt
        loss = -remaining*np.expm1(-.5*dose/(1. + activity*effective))
        mid = effective + loss*inventory
        reacted = -remaining*np.expm1(-dose/(1. + activity*mid))
        remaining -= reacted
        released = reacted*inventory
        mobile = (incoming+released-boundary) @ half + boundary
        tracer = (remote + released*donors / (1. + saturation*reacted/dt)) @ half
    base, span = limits()
    return base + span*rev.records(remaining)


def status(amounts):
    return -np.log10(r6.slide().transmittance(amounts) @ spec.status_a())


def samples(name):
    """Locate representative green densities on each unperturbed ladder."""
    h = np.geomspace(.0005, 2., 4097)
    rays = h[:, None]*np.ones(3)
    amount = r7.develop(rays) if name == "r10a" else r11.neutral_curve().develop(rays)
    green = status(amount)[:, 1]
    if np.max(np.diff(green)) > 1.e-8:
        raise ValueError("Nonmonotone green record")
    return np.stack([np.interp([*HIGH, *LOW], green[::-1], c[::-1]) for c in amount.T], -1)

def predict(name, gain, saturation, steps, epsilon=1.e-4):
    amounts = samples(name)
    if name == "r17":
        rate = r17.invert(amounts, gain, steps=steps)
    else:
        rate = r16.invert(amounts, gain, steps=steps, saturation=saturation)
    limits = r17.limits if name == "r17" else rev.limits

    def run(rates=rate, bath=0., equilibrium=False):
        return status(response(rates, gain, saturation, bath, steps=steps,
                               equilibrated=equilibrium, limits=limits))

    nominal = run()
    if abs(nominal-status(amounts)).max() > 1.e-7:
        raise ArithmeticError("Could not recover nominal process")
    return dict(temperature=(run(rate*np.exp(epsilon))-run(rate*np.exp(-epsilon)))/(2*epsilon),
                iodide=(run(bath=epsilon)-nominal)/epsilon,
                equilibrated=(run(bath=epsilon, equilibrium=True)-nominal)/epsilon)


def unit(v):
    return v/np.linalg.norm(v)


def evaluate(predicted, observed, i=1, j=1, gap=3):
    """Six entries per direction, high and low density, RGB in that order."""
    ref = observed[1:3, :, 3+gap] - observed[1:3, :, 3-gap]
    est = predicted[[i, j+len(HIGH)]]
    a, b = unit(ref), unit(est)
    return dict(cosine=float((a*b).sum()), measured=a.tolist(), predicted=b.tolist(),
                signs=int((ref*est > 0).sum()))


def audit(path):
    charts = read(path)
    endpoints = {k: {b: (y[-1]-y[0]).tolist() for b, y in zip(BANDS, t.transpose(0, 2, 1), strict=True)}
                 for k, t in charts.items()}
    result = {}
    for name, gain, saturation in (("r10a", 1., 0.), ("r14", 1., 0.),
                                  ("r15", r15.gain(), 0.), ("r16", r16.gain(), 1.),
                                  ("r17", r17.gain(), 1.)):
        pred = predict(name, gain, saturation, rev.STEPS)
        refined = predict(name, gain, saturation, 2*rev.STEPS)
        small = predict(name, gain, saturation, rev.STEPS, 1.e-5)
        result[name] = {}
        for key, values in pred.items():
            data = charts["iodide" if key == "equilibrated" else key]
            other = [evaluate(values, data, i, j)["cosine"] for i, j in product(range(3), repeat=2)]
            result[name][key] = dict(**evaluate(values, data), range_of_densities=[min(other), max(other)],
                                     small_gap=evaluate(values, data, gap=1)["cosine"],
                                     half_steps=evaluate(refined[key], data)["cosine"],
                                     small_epsilon=evaluate(small[key], data)["cosine"])
    return dict(outer_difference_d=endpoints, comparison=result)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("chart", type=Path)
    print(json.dumps(audit(parser.parse_args().chart), indent=2, allow_nan=False))
