"""Recheck texture statistics using the six public PhotonFolly E100 TIFFs.

https://www.photonfolly.com/analog/examples/Kodak_Ektachrome_100/Kodak_Ektachrome_100.html
Supply the files in example order. Only aggregate numerical results are emitted.
These are developed, scanned pictures. Scene detail, scanner response, color
management, and any processing all contribute. They cannot identify pure grain.
"""
import argparse
import io
import json
from pathlib import Path

import numpy as np
from PIL import ImageCms
from scipy.fft import fft2
from scipy.optimize import least_squares, minimize_scalar
from scipy.signal import fftconvolve
import tifffile

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import benchmark, emulsion, optics, r3, r5, r5_check, render, spectral as spec

HASHES = (
    "62bf957478d67fd2dc768394c822c61a0414c6c5e5902f3632b3810aa93c17a0",
    "00d67b507d08161ec7104fec864a39c2f853cd88edf199f163365ca23e82a259",
    "ae5799f8970bbe38b376e2266eb81b13aa062124629261a5ab490855dc070d86",
    "883aa4653174d8249037d038aa0aaba351dc5ff7aa49feaa19ed50a793dde3f6",
    "52ebbe117e51884f63336165dab51c16268f3b3510aa23e8a4f26b305150151c",
    "358d0253985aea53cc4b1d0ae5e317dffccf2bf78373b0869d6f68a845fd4b5a",
)
PITCH = 36000 / 5362  # approximate, assuming the scan covers a full 35 mm frame
N = 48
# Approximate linear Adobe RGB (1998) to linear sRGB, both referred to D65.
MATRIX = np.array([[1.39835, -.39835, 0.], [0., 1., 0.], [0., -.04293, 1.04293]])


def tiles(image):
    """Disjoint 48-pixel squares, avoiding the outer edges and clipped channels."""
    height, width = image.shape[:2]
    w, h = (width//N-2)*N, (height//N-2)*N
    for y in range(N, h+N, 4*N):
        band = image[y:min(y+4*N, h+N), N:w+N].reshape(-1, N, w//N, N, 3)
        x = band.transpose(0, 2, 1, 3, 4).reshape(-1, N, N, 3).astype(float) / 65535
        keep = (x.min(axis=(1, 2, 3)) > .035) & (x.max(axis=(1, 2, 3)) < .984)
        linear = (x[keep]**(563/256)) @ MATRIX.T
        valid = linear[linear.min(axis=(1, 2, 3)) > .005]
        if len(valid):
            yield valid


def features(linear, *, screen):
    """Detrend each channel, taper the edges and measure above three cycles/tile."""
    lab = benchmark.lab(linear)
    values = np.concatenate((-np.log10(linear), lab), axis=-1).transpose(0, 3, 1, 2)
    coords = np.arange(N) - (N-1)/2
    values = values - values.mean(axis=(2, 3), keepdims=True)
    for axis in (coords[None, :], coords[:, None]):
        slope = (values * axis).sum(axis=(2, 3), keepdims=True) / (N * coords.dot(coords))
        values -= axis * slope
    window = np.hanning(N)
    ft = fft2(values * window * window[:, None], axes=(-2, -1)) / window.dot(window)
    k = np.fft.fftfreq(N)
    radius = np.hypot(k[None, :], k[:, None])
    band = radius >= 3/N
    power = np.abs(ft)**2
    selected = power[:, :, band]
    total = selected.sum(axis=2)
    keep = np.all(total > 1.e-15, axis=1)
    if screen:
        # Suppress lighting gradients, periodic detail and strong edges. These
        # thresholds select natural pictures only, never the simulation itself.
        lightness = lab[..., 0].mean(axis=(1, 2))
        keep &= (lightness > 18) & (lightness < 85) & (total[:, 3] < (3*N)**2)
        keep &= power[:, 3, ~band].sum(axis=1) < .25 * total[:, 3]
        keep &= selected[:, 3, :].max(axis=1) < 100 * selected[:, 3, :].mean(axis=1)
    normalized = ft[keep][:, :3, band] / np.sqrt(total[keep, :3, None])
    corr = (normalized @ normalized.conj().transpose(0, 2, 1)).real
    # Wiener–Khinchin with the same band limit, averaging horizontal and vertical.
    lag = (np.cos(2*np.pi*k)[None, :] + np.cos(2*np.pi*k)[:, None]) / 2
    adjacent = (selected[keep, 3:] @ lag[band]) / total[keep, 3:]
    ratio = np.sqrt(total[keep, 4:].sum(axis=1) / total[keep, 3])
    spread = np.sqrt(total[keep, 3:]) / N
    if not len(corr):
        return np.empty((0, 15))
    # Within-patch contrast before and after a numerical 48 µm aperture.
    # The scanned values include the unknown tone curve and residual scene
    # texture. Compare ratios separately from physical E100 instrument RMS.
    y = linear[keep] @ spec.sp.SRGB_TO_XYZ[1]
    filtered = fftconvolve(y, spatial._aperture(PITCH)[None], mode="valid", axes=(1, 2))

    def spread_y(light):
        d = -np.log10(light)
        axis = np.arange(d.shape[-1], dtype=float) - (d.shape[-1]-1)/2
        d -= d.mean(axis=(1, 2), keepdims=True)
        for v in (axis[None, :], axis[:, None]):
            d -= v * (d*v).sum(axis=(1, 2), keepdims=True)/(len(axis)*axis.dot(axis))
        return d.std(axis=(1, 2))

    full, smooth = spread_y(y), spread_y(filtered)
    return np.column_stack((corr[:, *np.triu_indices(3, 1)], adjacent, ratio, spread,
                            full, smooth, linear[keep].mean(axis=(1, 2))))


def scan(path, digest):
    if photo.sha256(path) != digest:
        raise ValueError("Expected the six original public example files in order")
    with tifffile.TiffFile(path) as f:
        page = f.pages[0]
        profile = ImageCms.ImageCmsProfile(io.BytesIO(page.tags[34675].value))
        if (ImageCms.getProfileName(profile).strip() != "Adobe RGB (1998)"
                or max(page.shape) != 5362 or page.dtype != np.uint16):
            raise ValueError("Unexpected scan or color space")
        image = f.asarray()
    return np.vstack([features(rgb, screen=True) for rgb in tiles(image)])


def predict(rho):
    """Linearized log-RGB correlation at visual density one before any scanner."""
    ref, _ = emulsion.reference()
    slide = optics.slide()
    t = slide.transmittance(ref)
    weights = slide.observer("lightbox")
    jacobian = ref[:, None] * ((slide.basis*t) @ weights) / (t @ weights)
    pixel, _ = emulsion.covariances(PITCH, rho)
    cov = jacobian.T @ pixel @ jacobian
    sigma = np.sqrt(np.diag(cov))
    return (cov/np.outer(sigma, sigma))[np.triu_indices(3, 1)]


def report(values):
    median = np.median(values, axis=0)
    return dict(count=len(values), log_rg_rb_gb=median[:3].tolist(),
                adjacent_lab=median[3:6].tolist(), chroma_over_lightness=float(median[6]),
                std_lab=median[7:10].tolist(),
                apparent_rms_48=float(1000*median[11]),
                pixel_over_aperture=float(np.median(values[:, 10]/values[:, 11])))


def matched_patches(rgb, *, repeats=8):
    """Stress the texture comparison at the comparison patches' own mean RGB.

    Only solve for a constant starting concentration. Keep the emulsion,
    seed sequence, observer and measurement fixed. This is a second diagnostic
    of texture, not a scene-to-film test.
    """
    slide = optics.slide()
    weights = slide.observer("lightbox")
    minimum, maximum = slide.amounts[-1], slide.amounts[0]

    def solve(target):
        def residual(a):
            return slide.transmittance(a) @ weights - target

        start = np.clip(-np.log10(target), minimum, maximum)
        fit = least_squares(residual, start, bounds=(minimum, maximum), gtol=1.e-12)
        if not fit.success:
            raise ArithmeticError("Unresolved color in comparison scans")
        return fit.x

    amounts = np.stack([solve(color) for color in rgb])
    predicted = render.screen(slide.transmittance(amounts) @ weights)
    bias = np.linalg.norm(benchmark.lab(predicted)-benchmark.lab(rgb), axis=1)
    result = dict(count=len(rgb), peak_mean_delta76=float(np.max(bias)))
    values = np.broadcast_to(amounts[None, None, :, None, :], (repeats, N, len(rgb), N, 3))
    constant = values.reshape(-1, N*len(rgb), 3)
    for label, view in (("r4", r3._view), ("r5", r5._view)):
        noisy = view([(0, constant)], constant.shape, PITCH, (0, 0), 1., 137, "lightbox", None)
        rows = noisy.reshape(repeats, N, len(rgb), N, 3).transpose(0, 2, 1, 3, 4)
        measured = features(rows.reshape(-1, N, N, 3).astype(float), screen=False)
        result[label] = report(measured)
    return result


def run(paths):
    scans = [scan(path, sha) for path, sha in zip(paths, HASHES, strict=True)]
    fit = scans[2]
    compare = np.vstack([rows for i, rows in enumerate(scans) if i != 2])

    def rmse(diff):
        return float(np.sqrt(np.mean(diff**2)))

    target = np.median(fit[:, :3], axis=0)
    rho = minimize_scalar(lambda r: rmse(predict(r)-target), bounds=(0, 1), method="bounded").x
    result = dict(patches=[len(x) for x in scans], example_3=report(fit), other=report(compare),
                  estimate=float(rho), rounded=float(round(rho, 1)))
    for revision in (4, 5):
        image, _ = r5_check.patch(PITCH, 1., N*12, 137, revision)
        rows = image.reshape(12, N, 12, N, 3).transpose(0, 2, 1, 3, 4).reshape(-1, N, N, 3)
        simulated = features(rows, screen=False)
        delta = np.median(simulated, axis=0)-np.median(compare, axis=0)
        result[f"r{revision}"] = dict(**report(simulated), channel_rmse=rmse(delta[:3]),
                                      adjacent_rmse=rmse(delta[3:6]))
    result["matched"] = matched_patches(compare[:, 12:15])
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scans", type=Path, nargs=6)
    print(json.dumps(run(parser.parse_args().scans), indent=2, allow_nan=False))
