"""Private interactive view of the two K3 tests. Never write a reference file.

Color swatches are approximate sRGB display values. Compute errors before
display clipping. Do not distribute derived previews or source archives.
"""
import argparse
import json
from pathlib import Path

import colour
import numpy as np

from research.e100 import (optics, r6, r7_history, r11, r16, r17, series_archive,
                           series_clear, series_gamut, series_highlight, targets)
from research.e100.target_check import appearance


def swatches(lab):
    white = colour.CCS_ILLUMINANTS["CIE 1931 2 Degree Standard Observer"]["D50"]
    xyz = colour.Lab_to_XYZ(lab, illuminant=white)
    encoded = colour.XYZ_to_sRGB(xyz, illuminant=white, chromatic_adaptation_transform="Bradford")
    clipped = ((encoded < 0.) | (encoded > 1.)).any(axis=1)
    rgb = np.rint(np.clip(encoded, 0., 1.)*255).astype(np.uint8)
    return [("#%02x%02x%02x" % tuple(v))+("*" if clip else "")
            for v, clip in zip(rgb, clipped, strict=True)]


def indices(ids):
    order = [f"{c}{j}" for c in "ABCDEFGHIJKL" for j in range(1, 23)]
    order.extend(f"GS{j}" for j in range(24))
    index = {label: i for i, label in enumerate(ids)}
    if set(index) != set(order) or len(ids) != len(order):
        raise ValueError("Unrecognized K3 layout")
    return np.array([index[k] for k in order])


def preview(g, curves):
    idx = indices(g.ids)
    lab = g.lab[idx]
    density = g.densities[idx[:264]]
    results = {"target": swatches(lab)}
    for key, neutral, model in (("r16", r11.neutral_curve(), r16), ("r17", r17.neutral_curve(), r17)):
        x, failed = series_gamut.recover(density, neutral, model.develop)
        if failed:
            raise ArithmeticError(f"{failed} fits did not converge on {g.name}")
        amount = model.develop(10.**x)
        slide = r6.slide()
        readings = slide.measure(amount)
        residual = abs(readings-density).max(axis=1)
        predicted_color = appearance(slide.transmittance(amount), "D50")
        gray = series_clear.match(curves[key], lab[264:])
        prediction = np.vstack([predicted_color, gray])
        delta = colour.delta_E(prediction, lab)
        if not np.isfinite(delta).all():
            raise ArithmeticError("Non-finite color error")
        results[key] = dict(colors=swatches(prediction),
                            fits=(residual <= .005).tolist(), delta=delta.round(5).tolist(),
                            residual=residual.round(7).tolist(),
                            outside=(np.abs(gray[:, 0]-lab[264:, 0]) > 1.e-7).tolist())
    return results


def build(early=None):
    _, curves = series_highlight.grays()
    recent = [targets.batch(k) for k in targets.HASHES if k not in optics.CALIBRATION]
    sets = {"Newer": recent, "Historical": r7_history.unique_batches()}
    if early is not None:
        sets["Earlier archive"] = series_archive.unique(early)[-1]
    return {name: {g.name: preview(g, curves) for g in sorted(group, key=lambda b: b.name, reverse=True)}
            for name, group in sets.items()}


def publish(folder, data):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    page = Path(__file__).with_suffix(".html").read_text()
    encoded = json.dumps(data, allow_nan=False, separators=(",", ":")).replace("<", "\\u003c")
    dest = folder/"patches.html"
    dest.write_text(page.replace("/*DATA*/{}", encoded))
    dest.chmod(0o600)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--early", type=Path, help="Also show compatible early K3 archives")
    parser.add_argument("--folder", type=Path, default=Path("output/E100-Next"))
    args = parser.parse_args()
    publish(args.folder, build(args.early))
