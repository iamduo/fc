"""Compare the width of the visible red fringe to real positive scans.

Constrain apparent lamp size and intensity with green only. The red profile
never determines the nuisance parameters or any stock coefficient. This is
a shape diagnostic with idealized lamps, not a measurement of a film PSF.
"""
import argparse
from functools import lru_cache
from io import BytesIO
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter1d, map_coordinates
from scipy.special import i0e

from filmcomputer import photo
from . import chemistry as chem, coupled, halation, interaction, prepare, source, transport
from .texture_check import scan

# Single white streetlights in the Commons photograph, excluding traffic
# signals, signs, posts and an additional light truncated by the frame edge.
STREET = [(1432, 813), (2333, 794), (4445, 992), (2081, 1004), (2500, 1008),
          (3489, 1063), (1269, 1106), (1915, 1103), (2182, 1107), (3291, 1131), (1942, 1158)]
BULB = {8: (2298, 1777), 10: (2409, 1787), 12: (2441, 1816),
        14: (2569, 1827), 16: (2616, 1820)}
# Remaining four exposures. Centers by green centroid in the central lamp, before scoring.
RESERVED = {9: (2310, 1809), 11: (2375, 1822), 13: (2542, 1821), 15: (2606, 1814)}
STEP = 10.
R = np.arange(0., 2601., STEP)
EVS = np.arange(2., 15.1, .5)


def normalized(profile):
    smooth = gaussian_filter1d(profile, 1.5, axis=-2)
    background = np.median(smooth[..., R >= 2200., :], axis=-2, keepdims=True)
    above = smooth - background
    return above / np.maximum(above[..., :1, :], .001)


def radial(image, center):
    """Median over 192 directions. Work on the encoded scan's apparent halo."""
    x, y = center
    angle = np.arange(192) * 2 * np.pi / 192
    radius = R[:, None] * image.shape[1] / 36000.
    row = y + radius*np.sin(angle)
    col = x + radius*np.cos(angle)
    profile = np.stack([np.median(map_coordinates(image[..., i], (row, col),
                                                  order=1, mode="constant", cval=0), axis=1)
                        for i in (0, 1)], axis=1)
    return normalized(profile/255.)


def crossing(profile, value=.20):
    """First downward crossing with linear interpolation, in film µm."""
    idx = np.flatnonzero(profile < value)
    if not len(idx) or not idx[0]:
        raise ValueError("Unresolved lamp width")
    k = idx[0]
    a, b = profile[k-1:k+1]
    return float(R[k-1] + STEP*(a - value)/(a-b))


@lru_cache(maxsize=3)
def return_mass(model):
    """Circular average of the two scatter PSFs. Flux in 2.5 µm annuli."""
    if model == "v5":
        from filmcomputer import halation as control, stocks
        ref = stocks.reference_white("cinestill800t")[:, None]
        sens = stocks.process("cinestill800t").film.sensitivity
        tir, plate = control.spectral_weights()
        q = np.stack([(ref*sens*m).sum(0) / (ref*sens).sum(0) for m in (tir, plate)])
        direct = 1./(1+q.sum(0))
        radii = np.arange(1.25, 7000., 2.5)

        def gaussian(sigma):
            energy = radii * np.exp(-.5*(radii/sigma)**2)
            return energy/energy.sum()

        base = sum(w*gaussian(s) for w, s in zip(control.TIR_WEIGHTS, control.TIR_SIGMAS_UM))
        weight = base[:, None]*q[0] + gaussian(control.PLATE_SIGMA_UM)[:, None]*q[1]
        return direct, radii, weight*direct
    if model not in ("r3", "r5", "r8"):
        raise ValueError("Unknown backing model")
    module = halation if model == "r3" else transport
    direct, base, plate = (chem.lamp("T3200") @ module.weights(1.)).reshape(3, 3)
    kernels = coupled.kernels(STEP) if model == "r8" else module.kernels(STEP)
    x = np.arange(len(kernels[0]))-len(kernels[0])//2
    index = np.rint(np.hypot(x[:, None], x)*STEP/2.5).astype(int).ravel()
    rings = np.stack([np.bincount(index, weights=k.ravel()) for k in kernels], axis=1)
    radii = np.arange(len(rings)) * 2.5
    return direct, radii, rings[:, :3]*base + rings[:, 3:]*plate


def lamp_fields(disc, model, veil):
    # Both models omit short-range emulsion blur, grain, adjacency and print
    # optics here. Source widths include an unknown amount of lens blur.
    direct, radii, rings = return_mass(model)
    sizes = np.arange(600., 1121., 20.) if disc else np.geomspace(10., 310., 30)
    r = R[:, None]
    for width in sizes:
        if disc:
            # Portion of a concentric ring contained in a shifted uniform disc.
            cosine = (r**2 + radii**2 - width**2) / np.maximum(2*r*radii, 1.e-12)
            fraction = np.arccos(cosine.clip(-1., 1.))/np.pi
            central = np.clip((width - r)/STEP + .5, 0., 1.)
        else:
            # Exact azimuthal average of a shifted Gaussian.
            fraction = np.exp(-.5*((r-radii)/width)**2) * i0e(r*radii/width**2)
            central = np.exp(-.5*(r/width)**2)
        exposure = central * direct + fraction @ rings
        if veil:
            # Stress test only. Redirect a small fixed fraction of flux
            # into a wide lens skirt with the same spectrum as the lamp.
            spread = np.hypot(375., width / 2. if disc else width)
            scale = (.5 if disc else 1.) * (width/spread)**2
            outer = np.exp(-.5*((r-radii)/spread)**2) * i0e(r*radii/spread**2)
            lens = np.exp(-.5*(r/spread)**2) * direct + outer @ rings
            exposure = (1.-veil)*exposure + veil*scale*lens
        yield width, exposure


def simulate(disc, model, veil):
    sizes, fields = zip(*lamp_fields(disc, model, veil))
    signal = np.stack(fields)[:, None, ...]*np.exp2(EVS)[None, :, None, None]
    x = (chem.MID * (signal + 2.**-8)).reshape(-1, 3)
    if model == "v5":
        from filmcomputer import balance, material
        from filmcomputer.types import Controls
        process = balance.process("cinestill800t", one_light=True)
        controls, bias = Controls(), np.zeros(2)
        dye = material._density(x, process, controls, bias)
        linear = material._finish(dye, process, controls, bias)
    else:
        f = chem.film()
        lamp = chem.enlarger(np.full(3, chem.REFERENCE))
        dye = f.develop(interaction.effective(chem.REFERENCE+np.log10(x/chem.MID)))
        linear = np.empty_like(dye)
        for i in range(0, len(x), 8192):
            linear[i:i+8192] = chem.print_exact(dye[i:i+8192], lamp)
    profiles = normalized(photo.encode_srgb(linear).reshape(-1, len(R), 3)[..., :2])
    return profiles, np.repeat(sizes, len(EVS)), np.tile(EVS, len(sizes))


def match(profile, models, shared_green=None):
    candidates, sizes, evs = models
    residual = candidates[..., 1]-profile[None, :, 1]
    score = np.sqrt(np.mean(residual[:, R <= 2000.]**2, axis=1))
    if shared_green is not None:
        pooled = shared_green-profile[None, :, 1]
        selected = np.argmin(np.mean(pooled[:, R <= 2000.]**2, axis=1))
    else:
        selected = np.argmin(score)
    fit = candidates[selected]
    measured = crossing(profile[:, 0])-crossing(profile[:, 1])
    simulated = crossing(fit[:, 0])-crossing(fit[:, 1])
    # No red measurements select the size or peak. Check both edge position
    # and the profile throughout a fixed band beyond the observed green edge.
    edge = crossing(profile[:, 1], .5)
    annulus = (R >= edge) & (R < edge + 1000.)
    diff = (fit[annulus, 0] - fit[annulus, 1]) - (profile[annulus, 0] - profile[annulus, 1])
    red = fit[annulus, 0] - profile[annulus, 0]
    # In the measured edge coordinates, compare a narrow rim and the next
    # band separately. A large error of either sign can cancel in the mean.
    offset = R[annulus] - edge
    if not len(offset) or offset[-1] < 1000.-STEP:
        raise ValueError("Insufficient background outside the measured light")
    bands = {f"bias_{lo}_{hi}": float(diff[(offset >= lo) & (offset < hi)].mean())
             for lo, hi in ((0, 100), (100, 300), (300, 1000))}

    def width(v, level):
        return crossing(v[:, 0], level) - crossing(v[:, 1], level)

    return dict(green_fit=float(score[selected]), measured_um=measured, predicted_um=simulated,
                width_10_um=width(fit, .1)-width(profile, .1),
                width_50_um=width(fit, .5)-width(profile, .5),
                fringe_rmse=float(np.sqrt(np.mean(diff**2))), red_rmse=float(np.sqrt(np.mean(red**2))),
                mean_bias=float(diff.mean()), **bands,
                green_radius=crossing(profile[:, 1]), red_radius=crossing(profile[:, 0]),
                error_um=simulated-measured, assumed_peak_ev=float(evs[selected]),
                assumed_size_um=float(sizes[selected]))


def compare(profiles, disc, released, veil, *, include_r8=False):
    results = {}
    modes = ["r3", "r5", "v5"] if released else ["r3", "r5"]
    models = {mode: simulate(disc, mode, veil) for mode in modes}
    # A separate stress test forces the same source for all renderers. Fit
    # the average predicted green profile once, still with no red information.
    common = np.mean([m[0][..., 1] for m in models.values()], axis=0)
    # Freeze the original estimates of lamp size and peak. Adding an
    # experiment must not improve its score by changing the shared light.
    if include_r8:
        models["r8"] = simulate(disc, "r8", veil)
    for mode, model in models.items():
        rows = [match(p, model) for p in profiles]
        shared = [match(p, model, common) for p in profiles]
        medians = {k: float(np.median([r[k] for r in rows])) for k in rows[0]}
        robust = {k: float(np.median([abs(r[k]) for r in shared]))
                  for k in ("width_10_um", "error_um", "width_50_um", "fringe_rmse", "red_rmse", "mean_bias")}
        results[mode] = dict(common_median_absolute=robust,
            common_source_error=float(np.median([abs(r["error_um"]) for r in shared])),
            common_source_rows=shared, medians=medians, median_abs_error=float(np.median([abs(r["error_um"]) for r in rows])),
            rows=rows)
    return results


def evaluate(root=None, released=False, veil=0., *, include_r8=False):
    if not 0 <= veil < 1:
        raise ValueError("Invalid fraction of veiling light")
    image = np.asarray(Image.open(BytesIO(source.checked("night.jpg", prepare.AUDIT))))
    if image.shape != (3365, 4969, 3):
        raise ValueError("Unexpected road scan")
    # Trim the outer edge of each polar sweep only if the full image cannot
    # support it. All selected centers have a complete 2.6 mm background.
    road = [radial(image, point) for point in STREET]
    out = dict(street=compare(road, False, released, veil, include_r8=include_r8))
    if root:
        for key, indices in (("bulb", BULB), ("reserved", RESERVED)):
            lamps = [radial(scan(root, i), point) for i, point in indices.items()]
            out[key] = compare(lamps, True, released, veil, include_r8=include_r8)
    return out


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--folder", type=Path, help="Also evaluate nine CS-413 bulb exposures")
    p.add_argument("--released", action="store_true")
    p.add_argument("--coupled", action="store_true", help="Also compare R8 with the original source estimates")
    p.add_argument("--veil", type=float, default=0., help="Fraction of flux in a broad lens skirt")
    opts = p.parse_args()
    print(json.dumps(evaluate(root=opts.folder, released=opts.released, veil=opts.veil,
                              include_r8=opts.coupled), indent=2, allow_nan=False))
