"""Independent characteristic-curve check on Kodak 5294/7294, a related product.

The image, labelled axes and instrument ambiguity belong to the motion sheet.
No points from this graph participate in the still E100 model. The relative
grain trend from a different graph on the same page dates back to R5.
"""
import ast
import hashlib
import io
import json

import numpy as np
from scipy.interpolate import CubicSpline

from research.e100 import prepare, r6, secondary, series_check, spectral as spec
from research.e100.r6_check import rms


def load_chart():
    import pdfplumber

    data = (secondary.ROOT / "5294.pdf").read_bytes()
    if hashlib.sha256(data).hexdigest() != secondary.SOURCE:
        raise ValueError("Unexpected motion picture reference")
    with pdfplumber.open(io.BytesIO(data)) as doc:
        image = doc.pages[2].images[1]
        if image["srcsize"] != (732, 677):
            raise ValueError("Unknown 5294 characteristic graph")
        return np.frombuffer(image["stream"].get_data(), np.uint8).reshape(677, 732, 3)


def lines(image, threshold):
    """Per-column ink centroids. Leave occluded colors missing."""
    spread = np.ptp(image.astype(float), axis=2)
    color = image.argmax(axis=2)
    rows = np.full((image.shape[1], 3), np.nan)
    for k in range(3):
        weights = np.where((color == k) & (spread > threshold), spread, 0.)
        ok = weights.sum(axis=0) > 0
        rows[ok, k] = (np.arange(len(image)) @ weights[:, ok]) / weights[:, ok].sum(axis=0)
    return rows


def status_m():
    """Same interpolation and tail policy as spectral.status_a, alternate filters."""
    name = "status-source.txt"
    data = (secondary.ROOT / name).read_bytes()
    if hashlib.sha256(data).hexdigest() != prepare.sources()[name][0]:
        raise ValueError("Unexpected densitometer data")
    # Parse only the pinned numeric literal. Never execute downloaded code.
    rows, = (ast.literal_eval(n.value) for n in ast.parse(data).body if isinstance(n, ast.Assign)
             and isinstance(n.targets[0], ast.Name) and n.targets[0].id == "STATUS_M"
             and isinstance(n.value, ast.List))
    filters = []
    for row in rows:
        wl, log = np.array(list(row.items())).T
        lo, hi = log[1] - log[0], log[-1] - log[-2]
        support, ordinates = wl[1:-1], log[1:-1]
        curve = CubicSpline(support, ordinates, bc_type=((1, lo), (1, hi)))(spec.NM)
        curve = np.where(spec.NM < support[0], ordinates[0] + lo * (spec.NM-support[0]), curve)
        curve = np.where(spec.NM > support[-1], ordinates[-1] + hi * (spec.NM-support[-1]), curve)
        filters.append(10.**(curve - 5) * spec.INTEGRATE)
    products = np.column_stack(filters)
    return products / products.sum(axis=0)


def audit():
    im = load_chart()
    responses = {"A": spec.status_a(), "M": status_m()}
    chart = spec.table("e100_status_a.csv")
    lo, hi = chart[[0, -1], 0]
    # Horizontal -4..+1 log lux s. Vertical 0..4 D. Axis positions
    # read on this image alone, independently of E-4000 and our predictions.
    x = np.arange(im.shape[1])
    ink = {t: lines(im, t) for t in (50, 75, 100)}
    curves = {}
    for shift in (-2, 0, 2):
        log_h = (x - 118. - shift) * 5 / (712 - 118) - 4.
        h = 10.**log_h
        rays = h[:, None] * np.ones(3)
        all_curves = series_check.ladders(h)
        all_curves["r6"] = r6.slide().transmittance(r6.slide().develop(rays))
        curves[shift] = (log_h, {k: {model: -np.log10(t @ weights) for model, t in all_curves.items()}
                                 for k, weights in responses.items()})

    def evaluate(dx, dy, threshold):
        log_h, predictions = curves[dx]
        measured = (568. + dy - ink[threshold]) / 119.
        inside = (log_h >= lo) & (log_h <= hi)
        use = inside & np.isfinite(measured).all(axis=1)
        if use.sum() < 150:
            raise ValueError("Too few unoccluded columns")
        result = dict(columns=int(inside.sum()), measured=int(use.sum()), shifts_xy=[dx, dy],
                      threshold=threshold)
        for instrument, models in predictions.items():
            result[instrument] = {}
            for model, pred in models.items():
                error = pred[use] - measured[use]
                result[instrument][model] = dict(rms_d=float(rms(error)), channels=rms(error, 0).tolist())
        return result

    trials = [evaluate(dx, dy, t) for dx in curves for dy in (-2, 0, 2) for t in ink]
    return dict(primary=evaluate(0, 0, 75), sensitivity=trials)


if __name__ == "__main__":
    print(json.dumps(audit(), allow_nan=False, indent=2))
