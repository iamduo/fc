"""A violet-absorption hypothesis evaluated off the rendering path.

Fit a shared optical density only on R5's original 3 × 192 positions.
Check genuinely different spectral bands in ten other archives that
give spectra but no Status A readings. Keep all prior outcomes unchanged.
"""
import argparse
import json
from pathlib import Path

import colour
import numpy as np
from scipy.optimize import least_squares, nnls
from scipy.special import expit

from research.e100 import (balance, film, optics, r6, r7_history, r7_k3, r10_check, r17,
                           series_archive, series_check, series_clear, spectral as spec, targets)
from research.e100.r6_check import rms
from research.e100.target_check import appearance


def attenuation(wavelengths, parameters):
    amplitude, center, width = parameters
    return amplitude * expit((center-np.asarray(wavelengths))/width)


def selection():
    """Preserve R5's separation of calibration and reserved positions."""
    held = optics.reserved_ids()
    for name in optics.CALIBRATION:
        g = targets.batch(name)
        mask = np.array([key not in held for key in g.ids])
        if len(mask) != 288 or mask.sum() != 192:
            raise ValueError("Invalid calibration mask")
        yield g, mask


def fit():
    x = targets.WAVE[:7]
    slide = r6.slide()
    residuals = []
    for g, use in selection():
        observed = -np.log10(g.transmission[use, :7])
        amounts = r7_k3.infer_dyes(g.densities[use])
        residuals.append(observed - amounts @ slide.basis[:, :61:10])
    y = np.median(np.vstack(residuals), axis=0)
    result = least_squares(lambda params: attenuation(x, params)-y,
                           [1., 400., 10.], bounds=([0., 350., 1.], [4., 450., 50.]))
    if not result.success:
        raise ArithmeticError("Violet absorption fit failed")
    return result.x


def hypotheses():
    old = r6.slide()
    curve = r17.neutral_curve()
    return dict(bare=old, edge=optics.Slide(curve.log_h, curve.amounts, old.basis,
                                            attenuation(spec.NM, fit())))


def infer_visible(measured, slide):
    """Use exactly the middle 25 bands. Predict all other wavelengths independently."""
    use = (targets.WAVE >= 450) & (targets.WAVE <= 690)
    design = slide.basis[:, ::10][:, use].T
    density = -np.log10(measured[:, use]) - slide.fixed[::10][use]
    amounts = np.linalg.lstsq(design, density.T, rcond=None)[0].T
    for i in np.flatnonzero((amounts < 0.).any(1)):
        amounts[i] = nnls(design, density[i])[0]
    return slide.transmittance(amounts)[:, ::10]


def unseen(folder, slides):
    """Do not compute density labels from the spectrum being predicted."""
    by_file, all_errors, subset = {}, {k: [] for k in slides}, []
    for name in series_archive.HASHES:
        with series_archive.archive(name, folder) as z:
            _, ids, _, batch = series_archive.labels(z, name)
            if batch is not None or name == "E020429":
                continue
            text = z.read(f"{name}/EXTRAS/{name}.cgt").decode("latin1").replace("\r", "")
        if ('MATERIAL "For Kodak Ektachrome Product Family"' not in text
                or "light D50, viewing angle 2" not in text):
            raise ValueError("Unknown spectral source")
        opal = 'DIFFUSE_GEOMETRY "opal"' in text
        if opal:
            subset.append(len(by_file))
        body = text.split("\nBEGIN_DATA\n")[1].split("END_DATA")[0].split()
        rows = np.asarray(body).reshape(288, 91)
        trans = rows[:, 10::2].astype(float)*.01
        if (not np.array_equal(rows[:, 0], ids) or not np.all(rows[:, 9::2].astype(float) == targets.WAVE)
                or not np.all((trans > 0.) & (trans <= 1.))):
            raise ValueError("Unexpected CGT samples")
        by_file[name] = dict(cgt_geometry=opal)
        for key, slide in slides.items():
            delta = -np.log10(infer_visible(trans, slide)/trans)
            all_errors[key].append(delta)
            by_file[name][key] = bands(delta)
    if len(by_file) != 10 or len(subset) != 8:
        raise ValueError("Unexpected spectral-only group")
    return dict(files=by_file, all={k: bands(np.vstack(v)) for k, v in all_errors.items()},
                explicit_opal={k: bands(np.vstack(np.stack(v)[subset])) for k, v in all_errors.items()})


def bands(d):
    """Indices refer to 380–780 at 10 nm spacing."""
    return dict(n=len(d), violet_380_440=float(rms(d[:, :7])), violet_400_430=float(rms(d[:, 2:6])),
                visible_400_700=float(rms(d[:, 2:33])), inside_450_690=float(rms(d[:, 7:32])),
                deep_red_710_780=float(rms(d[:, 33:])), error_400=float(np.median(d[:, 2])))


def check_mixture(densities, transmission, lab, slides):
    result = {}
    for k, slide in slides.items():
        amounts = r7_k3._inverse(densities, slide)
        predicted = slide.transmittance(amounts)
        error = -np.log10(predicted[:, ::10]/transmission)
        color = colour.delta_E(appearance(predicted, "D50"), lab)
        result[k] = dict(spectral=bands(error), delta_e00=r10_check.distribution(color),
                         status_rms=float(rms(slide.measure(amounts)-densities)))
    return result


def kodak(slides):
    """Keep the amount scale and exposures frozen. No second density calibration."""
    chart = spec.table("e100_status_a.csv")
    aim = spec.table(spec.charts.PATH.name)[:, 7]
    reference = appearance(10.**-aim, "D50")
    rays = np.repeat((10.**chart[:, 0])[:, None], 3, axis=1)
    amounts = r17.develop(rays)
    one = r17.develop(np.full(3, series_check.visual_one()))
    result = {}
    both = (spec.NM >= 400) & (spec.NM <= 700)
    for key, slide in slides.items():
        error = slide.measure(amounts) - chart[:, 1:]
        v = slide.transmittance(np.ones(3))
        mismatch = -np.log10(v)-aim
        actual = -np.log10(slide.transmittance(one) @ balance.visual())
        result[key] = dict(rms_d=float(rms(error)), rgb=rms(error, 0).tolist(), gross_d=float(actual),
                           unit_visible_d=float(rms(mismatch[both])),
                           unit_delta_e00=float(colour.delta_E(appearance(v, "D50"), reference)))
    return result


def check_group(groups, slides):
    axis = film.GRAY_H*np.exp2(np.linspace(-8, 6, 4097))
    levels = r17.neutral_curve().develop(np.repeat(axis[:, None], 3, axis=1))
    strip = np.vstack([g.lab[[list(g.ids).index(f"GS{i}") for i in range(24)]] for g in groups])
    row = {}
    for k, slide in slides.items():
        colors = appearance(slide.transmittance(levels), "D50")
        pred = series_clear.match(colors, strip)
        row[k] = dict(grays=series_clear.summarize(pred, strip),
                      clearest=series_clear.summarize(pred[::24], strip[::24]))
    data = [np.vstack([getattr(g, col) for g in groups]) for col in ("densities", "transmission", "lab")]
    return dict(neutral=row, conditional=check_mixture(*data, slides))


def audit(folder):
    slides = hypotheses()
    held = [np.vstack([getattr(g, k)[~use] for g, use in selection()])
            for k in ("densities", "transmission", "lab")]
    newer = [targets.batch(n) for n in targets.HASHES if n not in optics.CALIBRATION]
    return dict(parameters=fit().tolist(), calibration_positions=576,
                reserved_positions=check_mixture(*held, slides), unobserved_bands=unseen(folder, slides),
                kodak=kodak(slides), recent=check_group(newer, slides),
                historic=check_group(r7_history.unique_batches(), slides),
                early=check_group(series_archive.unique(folder)[-1], slides))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=series_archive.ROOT)
    print(json.dumps(audit(parser.parse_args().folder), allow_nan=False, indent=2))
