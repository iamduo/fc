"""Optional, explicitly known illumination at the RAW input. No automatic lamp choice."""
from hashlib import sha256
from pathlib import Path

import numpy as np
from scipy.spatial import ConvexHull

from filmcomputer import spectra
from . import chemistry as chem, exposure, halation, transport


def receiver():
    """Ideal D55 daylight gate in linear Rec.2020, unit response to a white diffuser."""
    white = chem.lamp("D55")
    matrix = np.linalg.solve(spectra.RGB_TO_XYZ, spectra.SRGB_TO_XYZ)
    return (chem.view_weights(white) @ matrix.T) / white[:, None]


def distribution(q, target, prior):
    """Minimum relative entropy on the spectral locus, including very narrow lamps.

    A Newton direction can overshoot nearly monochromatic peaks. Backtrack
    on the convex dual for those rows until the proposed step is descending.
    """
    uv = q[:, :2]
    xy = target[:, :2]
    dual = np.zeros_like(xy)
    powers = np.column_stack((uv[:, 0]**2, uv[:, 1]**2, uv[:, 0]*uv[:, 1]))
    result = np.empty((len(target), len(prior)))
    remaining = np.arange(len(target))

    def value(x, goal):
        logits = x @ uv.T
        peak = logits.max(axis=1)
        p = np.exp(logits - peak[:, None]) * prior
        total = p.sum(axis=1)
        return np.log(total) + peak - np.sum(x * goal, axis=1), p / total[:, None]

    for _ in range(80):
        x, goal = dual[remaining], xy[remaining]
        before, mass = value(x, goal)
        mean = mass @ uv
        err = goal - mean
        done = np.max(np.abs(err), axis=1) < 1.e-10
        result[remaining[done]] = mass[done]
        remaining = remaining[~done]
        if not remaining.size:
            return result
        a, b, c = (mass @ powers).T
        a -= mean[:, 0]**2
        b -= mean[:, 1]**2
        c -= mean[:, 0] * mean[:, 1]
        delta = np.column_stack((b*err[:, 0] - c*err[:, 1], a*err[:, 1] - c*err[:, 0]))
        delta /= np.maximum(a*b-c*c, 1.e-25)[:, None]
        delta = delta[~done]
        delta /= np.maximum(1., np.abs(delta).max(axis=1, keepdims=True)/5.)
        moving = remaining.copy()
        bound = before[~done]
        for _ in range(30):
            test = dual[moving] + delta
            after, _ = value(test, xy[moving])
            keep = after <= bound + 5.e-14
            dual[moving[keep]] = test[keep]
            if keep.all():
                break
            moving, bound, delta = moving[~keep], bound[~keep], delta[~keep] * .5
    raise ValueError("Unresolved spectral constraints for this illuminant")


def reconstruct(light):
    """Preserve the measured RGB. Use the specified lamp as a spectral prior."""
    response = receiver()
    total = response.sum(1)
    q = response / total[:, None]
    targets = exposure.vertices()[2]
    hull = ConvexHull(q[:, :2]).equations
    outside = (targets[:, :2] @ hull[:, :2].T + hull[:, 2]).max(axis=1) > 0.
    targets[outside] = .99 * targets[outside] + .01 / 3.
    # Keep support at every visible wavelength for mixed light and metamerism.
    prior = total * (light + .002 * chem.lamp("D55"))
    return distribution(q, targets, prior) / total


def lookup(light, weights):
    table = exposure.pack(reconstruct(light) @ weights)
    # Even if a narrow lamp's white falls outside RGB or between mesh nodes,
    # a uniform reflector should give the known spectral layer exposures.
    white = (light @ receiver()).clip(0.)[None, :]
    table *= (light @ weights) / exposure.sample(white, table)[0]
    return table


def read_lamp(name):
    if name.startswith("LICA:"):
        from .prepare import LAMPS
        from .stimuli import lica
        key = name[5:]
        if key+".txt" not in LAMPS:
            raise ValueError("Unknown LICA lamp")
        return lica(key)
    return chem.lamp(name)


def read_measurement(path):
    """Two numeric comma-separated columns. No extrapolation of missing tails."""
    values = np.loadtxt(path, delimiter=",", comments="#")
    if (values.ndim != 2 or values.shape[1] != 2 or len(values) < 2 or
            not np.isfinite(values).all() or np.any(values[:, 1] < 0.) or
            np.any(np.diff(values[:, 0]) <= 0.) or values[0, 0] > 380 or values[-1, 0] < 780):
        raise ValueError("Expected increasing nm, nonnegative power, covering 380–780 nm")
    return chem.illuminant(np.interp(chem.NM, *values.T))


def neutral_gain(observation, light):
    """Constrain the camera neutral under the specified light, preserving its luminance."""
    from filmcomputer.photo import REC2020_Y

    value = np.asarray(observation, dtype=float)
    expected = light @ receiver()
    if (value.shape != (3,) or not np.isfinite(value).all() or np.any(value <= 0.)
            or np.any(expected <= .01)):
        raise ValueError("Neutral outside the daylight gate")
    gain = (expected/value) * ((value @ REC2020_Y)/(expected @ REC2020_Y))
    if not np.all((gain >= .25) & (gain <= 4.)):
        raise ValueError("Check the light and the neutral patch")
    return gain


def neutral_patch(frame, box):
    x, y, w, h = box
    rows, cols = frame.rgb.shape[:2]
    if min(w, h) < 3 or min(x, y) < 0 or x+w > cols or y+h > rows:
        raise ValueError("Select an in-bounds neutral patch at least 3 by 3 pixels")
    values = frame.rgb[y:y+h, x:x+w].reshape(-1, 3)
    if (values <= 0.).any() or (values >= .98 * 2.**frame.anchor).any():
        raise ValueError("Choose a neutral patch away from shadows and clipping")
    return np.median(values, axis=0)


def adapter(revision, lamp=None, measurement=None, neutral=None):
    if lamp is None and measurement is None:
        if neutral is not None:
            raise ValueError("A neutral patch also needs a specified lamp")
        return None
    if lamp is not None and measurement is not None:
        raise ValueError("Choose one illuminant")
    light = read_measurement(measurement) if measurement is not None else read_lamp(lamp)
    module = transport if revision in (5, 6, 7, 8) else halation

    def apply(frame, settings):
        if not frame.info.get("daylight_gate"):
            raise ValueError("The specified lamp requires daylight-decoded RAW input")
        w = module.weights(settings.halation, exposure.glass(settings.filter_code))
        table = lookup(light, w)
        info = dict(kind="illuminant", lamp=lamp or "measured", gate=frame.info["profile"],
                    method_sha256=sha256(Path(__file__).read_bytes()).hexdigest(),
                    spectrum_sha256=sha256(light.astype("<f8").tobytes()).hexdigest(),
                    lookup_sha256=sha256(table.astype("<f8").tobytes()).hexdigest(),
                    neutral_exposure=(light @ module.weights(0.)).tolist())
        rgb = frame.rgb
        if neutral is not None:
            gain = neutral_gain(neutral_patch(frame, neutral), light)
            info.update(neutral=list(neutral), gain=gain.tolist())
            rgb = rgb * gain.astype("f")
        return rgb, table, info
    return apply
