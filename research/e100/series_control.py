"""Compare frozen neutral curves against v3 Lightbox in the installed app environment.

The independent models never call this module. Fixed exposure, assumed RAW
meter placement, and equal-lightness comparisons are three different tests.
"""
import argparse
from collections import defaultdict
import io
import json
from pathlib import Path
import re
from zipfile import ZipFile

import colour
import numpy as np

from filmcomputer import material, slide_view, spectra, versions
from filmcomputer.types import Controls
from research.e100 import film, optics, r6, r7_history, r7_k3, r10a, r10_check, series_check
from research.e100 import series_external, spectral as spec, targets
from research.e100.r6_check import rms
from research.e100.target_check import appearance


def release():
    key = "reversal"
    renderer = slide_view.fingerprint(key)
    if versions.stock_revision(key, renderer) != "ektachrome100-v3-lightbox":
        raise ValueError("Expected Film Computer v3 Lightbox")
    p = material._process(key)
    table = material._table(key, 0)
    dyes = np.array([np.interp(spec.NM, spectra.WAVELENGTH, d) for d in (*p.film.dye, p.film.base)])
    meter = r10a.meter()

    def transmit(h):
        level = h * meter["meter_level"] / meter["h_m"]
        rgb = level[:, None] * np.ones(3)
        amount = material._density(spectra.expose(rgb, table), p, Controls(), np.zeros(2))
        return 10.**(-(amount @ dyes[:3] + dyes[3]))

    bounds = np.array([p.film.lo, p.film.hi])
    amounts = p.film.develop(bounds[:, None] * np.ones(3))
    return renderer, transmit, optics.Slide(bounds, amounts, dyes[:3], dyes[3])


def optical_test():
    """Inputs are measured Status A only. Leave the Lab and spectral columns out.

    Preserve physical bounds and the same instrument for all models, including
    impossible colors. Also report the subset inside all four models.
    """
    renderer, _, released = release()
    dyes = r10_check.fc_dyes()
    steps = r6.slide().amounts
    slides = dict(fc=released, r5=optics.slide(), kodak_1nm=r6.slide(),
                  r10b=optics.Slide(r6.slide().log_h, steps-steps[-1], dyes[:3], dyes[3]))

    def evaluate(groups):
        readings = np.vstack([g.densities for g in groups])
        reference = np.vstack([g.lab for g in groups])
        trans = np.vstack([g.transmission for g in groups])
        colored = np.concatenate([~np.char.startswith(g.ids, "GS") for g in groups])
        visible = (targets.WAVE >= 400) & (targets.WAVE <= 700)
        common = np.ones(len(reference), bool)
        data = {}
        # For a second diagnostic, remove neutral endpoint constraints but keep
        # each fixed absorption and never use negative dye. E100's individual
        # curves fold the clear contribution into the effective dye amounts.
        # Thus a "free" mixture can use quite different ranges between models.
        def estimate(key, predicted):
            error = -np.log10(predicted @ spec.status_a()) - readings
            fits = abs(error).max(axis=1) <= .005
            optical = -np.log10(predicted[:, ::10]/trans)[:, visible]
            delta = colour.delta_E(appearance(predicted, "D50"), reference)
            data[key] = dict(residual=error, inside=fits, spectral=optical, delta=delta)
            return fits

        limits = {}
        for name, model in slides.items():
            dark, clear = model.amounts[[0, -1]]
            pred = r10_check.recovered(readings, model.basis, model.fixed + clear@model.basis, dark-clear)
            common &= estimate(name, pred)
            amounts = r7_k3._inverse(readings, model)
            estimate(name+"_free", model.transmittance(amounts))
            limits[name] = dict(below=(amounts[colored] < clear).sum(axis=0).tolist(),
                                above=(amounts[colored] > dark).sum(axis=0).tolist())

        def subset(mask):
            row = dict(count=int(mask.sum()), scores={})
            for k, study in data.items():
                row["scores"][k] = dict(delta_e00=r10_check.distribution(study["delta"][mask]),
                                        rms_d=float(rms(study["spectral"][mask])),
                                        rms_d_420_680=float(rms(study["spectral"][mask, 2:-2])),
                                        status_rms_d=float(rms(study["residual"][mask])),
                                        outside=int((~study["inside"][mask]).sum()))
            return row

        return dict(violations_by_dye=limits, all_steps=subset(np.ones_like(common)), colors=subset(colored),
                    common_colors=subset(common & colored), gray_strip=subset(~colored))

    newer = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    return dict(renderer=renderer, recent=evaluate(newer), historic=evaluate(r7_history.unique_batches()))


def production(name):
    with ZipFile(io.BytesIO(targets.verified(name))) as archive:
        text = archive.read(f"{name}/{name}.txt").decode("latin1")
    date, = re.findall(r'\bPROD_DATE\s+"(\d{4}:\d{2})"', text)
    return date.replace(":", "-")


def compare(folder=None):
    renderer, fc, _ = release()

    def curves(h):
        prior = r10_check.spectra_at(h)
        return dict(**series_check.ladders(h), fc=fc(h), r10b=prior["r10b_meter"])

    axis = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))
    lab = {k: appearance(t, "D50") for k, t in curves(axis).items()}
    if any(np.diff(c[:, 0]).min() < -1.e-7 for c in lab.values()):
        raise ValueError("Nonmonotone ladder")

    def measure(strips):
        return series_check.gray_test(np.vstack(list(strips)), interval=series_external.INTERVAL, curves=lab)

    chart = spec.table("e100_status_a.csv")
    h = 10.**chart[:, 0]

    def error(t):
        delta = -np.log10(t @ spec.status_a()) - chart[:, 1:]
        return dict(rms_d=float(rms(delta)), channels=rms(delta, 0).tolist())

    common = curves(h)
    baseline = r10_check.spectra_at(h)
    # Do not invent a direct physical exposure API for v3.
    physical = dict(**series_check.ladders(h), r10b=baseline["r10b_layer"])
    metered = dict(fc=common["fc"], r8=baseline["r8_meter"], r10a=common["r8_r10a"],
                   r10b=common["r10b"], r11_r16=common["r11_r16"])
    result = dict(renderer=renderer, fixed_h={k: error(t) for k, t in physical.items()},
                  registered_meter={k: error(t) for k, t in metered.items()})

    def strip(g):
        return g.lab[np.char.startswith(g.ids, "GS")]

    recent = {n: strip(targets.batch(n)) for n in targets.HASHES if n not in optics.CALIBRATION}
    group = defaultdict(list)
    for name, steps in recent.items():
        group[production(name)].append(steps)
    result["recent"] = measure(recent.values())
    result["production"] = {k: measure(v) for k, v in group.items()}
    result["files"] = {k: measure([v]) for k, v in recent.items()}
    result["historic"] = measure(strip(g) for g in r7_history.unique_batches())
    if folder is not None:
        for family in ("E3", "E1"):
            _, batches = series_external.legacy_batches(folder, family)
            result[family.lower()] = measure(batches.values())
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, help="Optional folder containing the pinned Q60 archive")
    parser.add_argument("--optics", action="store_true", help="Run only the conditional color test")
    args = parser.parse_args()
    print(json.dumps(optical_test() if args.optics else compare(args.folder), allow_nan=False, indent=2))
