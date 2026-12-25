"""Spectral reference for E100 R2. All sampled spectra run from 380 to 780 nm."""
from functools import lru_cache
import hashlib
import io
import json

import colour
import numpy as np
from scipy.interpolate import CubicSpline

from filmcomputer import spectra as sp
from research import camera_fidelity, e100_status, e100_density_chart, e100_spatial
from research.e100 import charts

NM = np.arange(380, 781)
GRID = colour.SpectralShape(380, 780, 1)
# Simpson integration on a regular 1 nm grid. Exposure weights already include dλ.
INTEGRATE = np.array([1., *([4., 2.] * 199), 4., 1.]) / 3
INPUTS = {
    charts.PATH.name: "1f3e415e08e57b6872d199adec2b31eef4df3e306c3362928a2d3befe316af29",
    "e100_status_a.csv": e100_density_chart.HASHES["e100_status_a.csv"],
    "e100_mtf.csv": e100_spatial.MTF_SHA256,
    "status_a.json": e100_status.DIGEST,
    "westland.csv": "29a7014b969f2539013dd81d71e150710d194cdec0b01fa9cf9c23dda6e91271",
    **{camera + ".csv": camera_fidelity.HASHES[camera + ".csv"] for camera in camera_fidelity.CAMERAS},
}


def checked(name):
    data = (charts.PATH.parent / name).read_bytes()
    if hashlib.sha256(data).hexdigest() != INPUTS[name]:
        raise ValueError(f"Unexpected E100 data in {name}")
    return data


@lru_cache(maxsize=6)
def table(name):
    values = np.loadtxt(io.BytesIO(checked(name)), delimiter=",", skiprows=1)
    values.setflags(write=False)
    return values


@lru_cache(maxsize=1)
def observer_xyz():
    cmf = colour.MSDS_CMFS["CIE 1931 2 Degree Standard Observer"].copy().align(GRID).values
    return cmf * INTEGRATE[:, None]


def spectrum(values):
    data = np.asarray(values, dtype=float)
    if data.ndim < 1 or data.shape[-1] != len(NM) or not np.all(np.isfinite(data)) or np.any(data < 0):
        raise ValueError("Expected finite nonnegative spectra at 380…780 nm in 1 nm steps")
    return data


def light(samples):
    """Normalize a light spectrum to unit CIE luminance. Its scale is arbitrary."""
    samples = spectrum(samples)
    if samples.ndim != 1:
        raise ValueError("Expected one illuminant")
    value = samples @ observer_xyz()[:, 1]
    if not value > 0:
        raise ValueError("A light must have nonzero visible luminance")
    return samples / value


@lru_cache(maxsize=64)
def lamp(name):
    if isinstance(name, (int, float)):
        if not 4000 <= name <= 25000:
            raise ValueError("Daylight temperature must be between 4000 and 25000 K")
        xy = colour.temperature.CCT_to_xy_CIE_D(name)
        source = colour.sd_CIE_illuminant_D_series(xy)
    else:
        source = colour.SDS_ILLUMINANTS[name]
    # Piecewise-linear interpolation preserves positivity even for narrow LED peaks.
    result = light(np.interp(NM, source.wavelengths, source.values))
    result.setflags(write=False)
    return result


@lru_cache(maxsize=1)
def film_weights():
    """Layer response per unit D55 exposure. For 18% D55 gray each response is .18."""
    measured = table(charts.PATH.name)
    if not np.array_equal(measured[:, 0], NM):
        raise ValueError("Wrong E100 wavelength grid")
    w = measured[:, 1:4]
    return w / (lamp("D55") @ w)


def expose_spectra(reflectance, illuminant):
    """Forward integral, with no camera, chromatic reconstruction or display RGB."""
    return spectrum(reflectance) @ (light(illuminant)[:, None] * film_weights())


@lru_cache(maxsize=2)
def sensor_weights(camera):
    if camera not in camera_fidelity.CAMERAS:
        raise ValueError("Expected x2d or q1")
    rows = table(camera + ".csv")
    weights = np.stack([np.interp(NM, rows[:, 0], c, left=0, right=0) for c in rows[:, 1:].T], axis=1)
    # The estimates stop at 400 and 700 nm. Integrate only across that interval.
    weights *= INTEGRATE[:, None]
    weights[(NM == 400) | (NM == 700)] *= .5
    return weights


def camera_matrix(camera, illuminant):
    """Reflectance to camera-linear readings after as-shot neutral balancing."""
    matrix = light(illuminant)[:, None] * sensor_weights(camera)
    if np.any(matrix.sum(axis=0) <= 0):
        raise ValueError("Light does not excite all camera channels")
    return matrix / matrix.sum(axis=0)


@lru_cache(maxsize=1)
def status_a():
    """1 nm approximation to a Status A transmission densitometer.

    Use the tabulated log spectral products, continue the end slopes, interpolate
    in the log domain and integrate with Simpson weights. This is a numerical
    approximation, not an assertion of certified ISO instrument compliance.
    """
    filters = []
    for row in json.loads(checked("status_a.json")):
        wl, log = np.array([(int(k), v) for k, v in row.items()]).T
        lo, hi = (log[1] - log[0]), (log[-1] - log[-2])
        support, ordinates = wl[1:-1], log[1:-1]
        curve = CubicSpline(support, ordinates, bc_type=((1, lo), (1, hi)))(NM)
        curve = np.where(NM < support[0], ordinates[0] + lo * (NM - support[0]), curve)
        curve = np.where(NM > support[-1], ordinates[-1] + hi * (NM - support[-1]), curve)
        filters.append(10.**(curve - 5) * INTEGRATE)
    products = np.column_stack(filters)
    return products / products.sum(axis=0)


def observer(illuminant, clear=None):
    """D50 or user-supplied light, Bradford adaptation to a linear sRGB monitor."""
    weights = observer_xyz() * light(illuminant)[:, None]
    white = weights.sum(axis=0) if clear is None else spectrum(clear) @ weights
    gain = (sp.CONE @ sp.SRGB_TO_XYZ.sum(axis=1)) / (sp.CONE @ white)
    if not np.all(gain > 0) or not np.isfinite(gain).all():
        raise ValueError("Unusable adaptation white")
    adapt = np.linalg.solve(sp.CONE, gain[:, None] * sp.CONE)
    return weights @ np.linalg.solve(sp.SRGB_TO_XYZ, adapt).T
