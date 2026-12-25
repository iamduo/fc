"""Independent film exposure experiment. No changes to film development or saved recipes.

Run python -m research.camera_fidelity after preparing the private inputs described
in Camera-fidelity.md. All predictions and targets refer to a single flat D55 anchor.
"""
import argparse
from dataclasses import dataclass
import hashlib
import io
import json
import os
from pathlib import Path

import colour
import numpy as np
from scipy.optimize import nnls

from filmcomputer import spectra as sp

LOCAL = Path(".work/cameras")
WAVE = sp.WAVELENGTH
CAMERAS = ("x2d", "q1")
HASHES = {
    "x2d.csv": "a9619778da8d4febba8cda3035839d8d37bf9833f376c442cce78329b4c181ed",
    "q1.csv": "9787250c992b0b93884748d0c6ce714b49a39c16613099db3d289db0a75d1a98",
    "e100.csv": "bc461625bb9c79f894a080c381a80b33ff15b08cb81c9faeef8795c6084981e0",
    "Portra400_spectral_sensitivity.json": "3a1520f3c28d58c982ef9b436057679ed06d27d8f843bb32a646d0c6d88eff2c",
}
LIGHTS = ("D50", "D55", "D65", "A", "FL11", "LED-B1", "LED-B2", "LED-B3",
          "LED-B4", "LED-B5", "LED-BH1", "LED-RGB1", "LED-V1", "LED-V2")
EXTRA = tuple(f"FL{i}" for i in range(1, 13) if i != 11) + tuple(f"HP{i}" for i in range(1, 6))


def checked(path):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != HASHES[path.name]:
        raise ValueError(f"Unexpected research data in {path.name}")
    return data


def curves(name):
    """Linear RGB sensitivity. All resampling is in nm, truncated at the reported edges."""
    if name == "portra400":
        path = Path(os.environ["FC_DATA"]) / "Portra400_spectral_sensitivity.json"
        data = json.loads(checked(path))
        nm = np.asarray(data["wavelength_nm"])
        # 1 nm chart with nulls outside each trace. Cyan is the red-sensitive record.
        return np.column_stack([
            np.interp(WAVE, nm, np.nan_to_num(10. ** np.asarray(data["log_sensitivity"][k], float)),
                      left=0, right=0) for k in ("cyan", "magenta", "yellow")])
    table = np.loadtxt(io.BytesIO(checked(LOCAL / f"{name}.csv")), delimiter=",", skiprows=1)
    return np.column_stack([np.interp(WAVE, table[:, 0], col, left=0, right=0)
                            for col in table[:, 1:].T])


def normalize(sensitivity):
    return sensitivity / (sp._cie()[1] @ sensitivity)


def patches():
    """24 training swatches and 99 separate CIE 2017 evaluation samples."""
    cc = colour.SDS_COLOURCHECKERS["BabelColor Average"]
    train = np.array([np.interp(WAVE, sd.wavelengths, sd.values) for sd in cc.values()])
    table = Path(colour.__file__).parent / "quality/datasets/tcs_cfi2017_5_nm.csv.gz"
    cie = np.loadtxt(table, delimiter=",")
    if cie.shape != (81, 100) or not np.array_equal(cie[:, 0], WAVE):
        raise ValueError("CIE sample table changed")
    return train, cie[:, 1:].T


def lamps(names=LIGHTS):
    """Hold out the evaluation lamps. SA duplicates A and must stay out of training."""
    cmf, d55, _ = sp._cie()
    def equal_y(sds):
        a = np.array([sd.copy().align(colour.SpectralShape(380, 780, 5)).values for sd in sds])
        return a * (d55 @ cmf[:, 1]) / (a @ cmf[:, 1:2])
    # LPS has zero modeled blue exposure on both charts. Stop error is undefined there.
    bank = [sd for k, sd in colour.SDS_LIGHT_SOURCES.items() if k not in ("SA", "LPS")]
    bank.extend(colour.SDS_ILLUMINANTS[k] for k in ("D60", "D75"))
    return equal_y(bank), equal_y(colour.SDS_ILLUMINANTS[k] for k in names)


def signals(reflectance, lights):
    return (lights[:, None, :] * reflectance).reshape(-1, len(WAVE))


def relative_fit(x, target):
    """Linear mapping minimizing relative error, with no exposure-dependent intercept."""
    if not np.isfinite(target).all() or np.any(target <= 0):
        raise ValueError("Expected positive training targets")
    return np.column_stack([np.linalg.lstsq(x / c[:, None], np.ones(len(x)), rcond=None)[0]
                            for c in target.T])


def features(raw):
    # Two independent chromaticities per camera. Each camera can have its own exposure.
    # Use the first camera's green channel as the overall exposure scale.
    if raw.ndim != 2 or raw.shape[1] not in (3, 6):
        raise ValueError("Expected one or two aligned RGB samples per row")
    if np.any(raw <= 0) or not np.isfinite(raw).all():
        raise ValueError("Positive unclipped samples required")
    x = np.log2(raw.reshape(len(raw), -1, 3))
    chroma = (x[:, :, [0, 2]] - x[:, :, 1:2]).reshape(len(x), -1)
    i, j = np.triu_indices(chroma.shape[1])
    return np.column_stack((chroma, chroma[:, i] * chroma[:, j])), x[:, 0, 1:2]


@dataclass(frozen=True)
class ExposureFit:
    weights: np.ndarray

    @classmethod
    def train(cls, camera, target):
        if not np.isfinite(target).all() or np.any(target <= 0):
            raise ValueError("Expected positive training targets")
        x, green = features(camera)
        # No offset so a balanced D55 gray stays gray. Penalize ill-conditioned terms,
        # especially the small differences between the two sensor estimates.
        ridge = 0.001 * len(x) * np.eye(x.shape[1])
        return cls(np.linalg.solve(x.T @ x + ridge, x.T @ (np.log2(target) - green)))

    def predict(self, camera):
        x, green = features(camera)
        return np.exp2(green + x @ self.weights)


def chart_light(bank, camera, swatches, readings):
    """Infer a nonnegative mixture of training lights from separate color readings."""
    spectra = (bank[:, None, :] * swatches) @ camera
    mixture, _ = nnls(spectra.reshape(len(bank), -1).T, readings.ravel())
    return mixture @ bank


def score(predicted, reference):
    if np.any(reference <= 0) or not np.isfinite(reference).all():
        raise ValueError("Expected positive reference exposures")
    valid = (predicted > 0) & np.isfinite(predicted)
    error = np.full_like(reference, np.inf, dtype=float)
    error[valid] = abs(np.log2(predicted[valid] / reference[valid]))
    worst = error.max(axis=1)
    # Interpolation across two infinities in np.percentile can return NaN.
    position = .95 * (len(worst) - 1)
    lo, hi = int(position), int(np.ceil(position))
    ordered = np.sort(worst)
    p95 = np.interp(position, [lo, hi], ordered[[lo, hi]]) if np.isfinite(ordered[hi]) else np.inf
    return (float(np.sqrt(np.mean(error**2))), float(p95),
            int(np.sum(worst > 1.0)), int((~valid.all(axis=1)).sum()))


def evaluate(camera, film, train, test, bank, lights, actual, external=None):
    """Only assisted gets a chart. The simulated test camera may differ from the fit."""
    fitting = signals(train, bank)
    testing = signals(test, lights)
    x, y = fitting @ camera, fitting @ film
    raw, reference = testing @ actual, testing @ film
    fit = ExposureFit.train(x, y)
    # A single shared camera-to-RGB transform for both RGB baselines. No per-light WB.
    observer = sp.observer(sp._cie()[1], sp.RGB_TO_XYZ) / sp._cie()[1][:, None]
    bridge = np.linalg.lstsq(x / x[:, 1:2], (fitting @ observer) / x[:, 1:2], rcond=None)[0]
    bridge /= bridge.sum(axis=0)
    rgb = np.maximum(0., raw @ bridge)
    predictions = {"mesh": sp.expose(rgb, sp.exposure_table(film, 0)),
                   "linear": raw @ relative_fit(x, y),
                   "direct": fit.predict(raw)}
    if external:
        predictions.update(external(rgb))

    # Additional information for a separate assisted run. The true lamp is never
    # handed to the fit. The six colors were not used as test samples.
    chart = train[12:18]
    assisted = []
    for v, blocks in zip(lights, raw.reshape(len(lights), len(test), 3), strict=True):
        estimate = chart_light(bank, camera, chart, (chart * v) @ actual)
        data = train * estimate
        assisted.append(blocks @ relative_fit(data @ camera, data @ film))
    predictions["assisted"] = np.concatenate(assisted)
    return predictions, reference


def shifted(camera, nm):
    """A deliberate wavelength registration stress, not an interval estimate."""
    return normalize(np.column_stack([np.interp(WAVE - nm, WAVE, c, left=0, right=0)
                                      for c in camera.T]))


def paired_models(fitting, sensors, film):
    """Static, perfectly aligned samples only. Each camera may have its own exposure."""
    a, b = (sensors[name] for name in CAMERAS)
    shifts = ((0, 0), (-2.5, 0), (2.5, 0), (0, -2.5), (0, 2.5))
    inputs = [fitting @ np.column_stack((shifted(a, u), shifted(b, v))) for u, v in shifts]
    target = fitting @ film
    return {"paired": ExposureFit.train(inputs[0], target),
            "paired-aug": ExposureFit.train(np.vstack(inputs), np.tile(target, (len(inputs), 1)))}


def raw_summary(path, sensors, stocks, fitting):
    """Measure dependence on the gain convention, without assuming ground truth."""
    from scipy.spatial import Delaunay
    from research.camera_raw import read_raw
    frame = read_raw(path)
    sensor = sensors[frame.camera]
    # Contrast the predicted D55 gains with the file's as-shot neutral. Either can
    # disagree with the actual illuminant and neither is a calibrated reference.
    nominal = sp._cie()[1] @ curves(frame.camera)
    safe = ~(frame.clipped | frame.floor)
    rgb = frame.rgb[safe]
    if not len(rgb):
        raise ValueError("No blocks clear of the black and white limits")
    daylight, as_shot = rgb / (nominal / nominal[1]), rgb / frame.neutral
    # Never extrapolate the quadratic model outside its training chromaticities.
    x = fitting @ sensor
    hull = Delaunay(features(x)[0][:, :2])
    inside = np.logical_and.reduce([hull.find_simplex(features(p)[0][:, :2]) >= 0
                                    for p in (daylight, as_shot)])
    if not inside.any():
        raise ValueError("No blocks in the common training gamut")
    print(f"RAW {frame.camera}, calibration {frame.illuminant}, "
          f"usable blocks {inside.sum()}/{safe.size}. Gain sensitivity only.")
    for stock in stocks:
        fit = ExposureFit.train(x, fitting @ normalize(curves(stock)))
        a, b = (fit.predict(p[inside]) for p in (daylight, as_shot))
        delta = np.abs(np.log2(a / b)).max(axis=1)
        print(f"{stock} worst-layer change, median {np.median(delta):.3f} EV, "
              f"p95 {np.percentile(delta, 95):.3f} EV")


def run(stocks, compare=False, by_light=False, raw_files=()):
    train, test = patches()
    bank, lights = lamps(LIGHTS + EXTRA)
    sensors = {name: normalize(curves(name)) for name in CAMERAS}
    fitting = signals(train, bank)
    testing = signals(test, lights)
    for path in raw_files:
        raw_summary(path, sensors, stocks, fitting)

    groups = {"all14": slice(0, len(LIGHTS) * len(test)), "daylight": slice(0, 3 * len(test)),
              "extra16": slice(len(LIGHTS) * len(test), None)}
    if by_light:
        groups.update({k: slice(i * len(test), (i + 1) * len(test))
                       for i, k in enumerate(LIGHTS + EXTRA)})
    print("Film      Camera  Stress  Light     Method       RMSE EV   p95 EV   >1 EV   invalid")
    for stock in stocks:
        film = normalize(curves(stock))
        external = None
        if compare:
            from research.camera_compare import baselines
            external = baselines(stock)
        paired = paired_models(fitting, sensors, film)
        # Wavelength shifts assume a new gray calibration. Separately perturb only red
        # gain to test the paired fit's dependence on accurate channel normalization.
        for stress, offset, gain in (("base", 0, 1), ("-5nm", -5, 1), ("+5nm", 5, 1),
                                     ("-5%R", 0, .95), ("+5%R", 0, 1.05)):
            for name, sensor in sensors.items():
                actual = shifted(sensor, offset) * [gain, 1., 1.]
                predictions, target = evaluate(sensor, film, train, test, bank, lights, actual, external)
                # In paired rows the camera column indicates which response we perturbed.
                if name == "x2d" or stress != "base":
                    joint = np.column_stack([actual if k == name else sensors[k] for k in CAMERAS])
                    readings = testing @ joint
                    predictions.update({k: model.predict(readings) for k, model in paired.items()})
                for group, idx in groups.items():
                    for method, pred in predictions.items():
                        rmse, tail, severe, invalid = score(pred[idx], target[idx])
                        print(f"{stock:10}{name:8}{stress:8}{group:10}{method:12}"
                              f"{rmse:8.4f} {tail:8.4f} {severe:7} {invalid:8}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compare", action="store_true", help="Also run installed FC and Spektrafilm controls")
    parser.add_argument("--by-light", action="store_true")
    parser.add_argument("--stock", choices=("e100", "portra400", "both"), default="both")
    parser.add_argument("--raw", type=Path, action="append", default=[],
                        help="Also check gain sensitivity on a private X2D 3FR or Q1 DNG")
    args = parser.parse_args()
    run(("e100", "portra400") if args.stock == "both" else (args.stock,),
        args.compare, args.by_light, args.raw)
