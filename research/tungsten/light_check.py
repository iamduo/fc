"""How much information is lost when a measured spectrum becomes three RGB values?"""
import argparse
import json

import colour
import numpy as np

from . import chemistry as chem, design, exposure, illumination, interaction, stimuli, transport


def camera_gate(name):
    """Exercise camera uncertainty. Never used to render a photograph.

    Fit a hypothetical daylight matrix on analytic surfaces alone. Enforce
    neutral D55 exactly. The estimates are neither calibrated camera data
    nor the actual LibRaw color transform.
    """
    if name == "ideal":
        return illumination.receiver()
    camera = stimuli.predicted(name)
    light = chem.lamp("D55")
    surfaces = design.surfaces() * light
    rgb = surfaces @ camera
    target = surfaces @ illumination.receiver()
    white = light @ camera
    v = np.linalg.solve(rgb.T @ rgb, white)
    matrix = np.linalg.lstsq(rgb, target, rcond=None)[0]
    matrix += np.outer(v/(white @ v), 1.-white @ matrix)
    return camera @ matrix


def quantiles(x):
    return dict(median=float(np.median(x)), p95=float(np.percentile(x, 95)))


def print_lab(signal, printer):
    h = chem.REFERENCE + np.log10(np.maximum(signal, 1.e-12)/chem.MID)
    dye = chem.film().develop(interaction.effective(h))
    return design.lab(chem.print_exact(dye, printer))


def measure(signal, actual, target, printer):
    delta = np.log2(np.maximum(signal, 1.e-6)/np.maximum(actual, 1.e-6))
    stops = np.sqrt(np.mean(delta**2, axis=1))
    error = colour.delta_E(target, print_lab(signal, printer))
    return dict(layer_ev=quantiles(stops), delta_e=quantiles(error))


def evaluate(sensors=False):
    bank = dict(stimuli.collections())
    reflectance = np.vstack(list(bank.values()))
    cameras = ("ideal", "x2d", "q1") if sensors else ("ideal",)
    gates = {k: camera_gate(k) for k in cameras}
    weights = transport.weights(0.)
    shared = exposure.lookup(0.)
    report = {}
    for name, light in stimuli.lamps():
        signal = reflectance * light
        actual = signal @ weights
        # Use a single paper exposure based on the physical lamp. This
        # isolates the input reconstruction from errors in as-shot WB.
        reference = interaction.effective(chem.REFERENCE + .4*np.log10(light @ weights))
        printer = chem.enlarger(reference)
        target = print_lab(actual, printer)
        known = illumination.lookup(light, weights)
        rows = {}
        for camera, gate in gates.items():
            rgb = np.maximum(signal @ gate, 0.)
            scores = {key: measure(exposure.sample(rgb, table), actual, target, printer)
                      for key, table in (("shared", shared), ("known", known))}
            scores["zero_channel"] = float(np.mean(rgb.min(1) == 0.))
            # Best case of a separately supplied, exact neutral surface. Exclude
            # lamps whose white is outside the usable range of the receiver.
            try:
                gain = illumination.neutral_gain(light @ gate, light)
            except ValueError:
                scores["with_neutral"] = None
            else:
                corrected = exposure.sample(rgb * gain, known)
                scores["with_neutral"] = measure(corrected, actual, target, printer)
            rows[camera] = scores
        report[name] = rows
    return dict(materials={k: len(v) for k, v in bank.items()}, lamps=report)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sensors", action="store_true", help="Also evaluate two predicted sensor curves")
    print(json.dumps(evaluate(p.parse_args().sensors), indent=2, allow_nan=False))
