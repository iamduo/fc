"""Spectral layered-transport halation for remjet-free film stocks.

Kept separate from the frozen ``optics.py``, ``material.py``, ``spectra.py``,
and ``fast_kernel.cpp`` modules so all prior stock fingerprints never drift.

Model summary (all unprocessed stack parameters are explicit modeled hypotheses;
Kodak and CineStill do not publish unprocessed layer absorption or remjet-free
halation PSF):
  1. Downward pass through Blue -> Yellow Carey Lea filter -> Green -> Red
     with Beer-Lambert dye, turbidity, and intrinsic AgBrI attenuation.
  2. Clear cellulose triacetate (CTA) base (127 um, n = 1.485): exact
     unpolarized Fresnel reflectance + total internal reflection beyond
     theta_c = 42.3 deg (r_c = 231.4 um), plus diffuse camera pressure-plate
     return for sub-critical transmitted rays.
  3. Upward pass in reverse order (Red first -> Green -> Yellow -> Blue) with
     oblique Beer-Lambert capture enhancement ``(1 - T^sec) / (1 - T)``.

Because wavelength integration and 2-D spatial convolution commute, each bounce
mode is pre-integrated into a 38x38 chromaticity exposure LUT (reusing
``spectra.reconstruction(0)``). The softened multi-bounce Fresnel+TIR radial
PSF (coherent specular bounces k = 1..4 plus exact infinite diffuse
emulsion-base re-scatter out to 4.5 mm) is fitted with a float32-stable,
strictly non-negative 8-term separable signed Gaussian sum (``sum(w) = 1``
exact, ``|w| <= 4.0``, 1.93% radial L2 error, 0.013 dex log-RMSE across 4.5
decades, max sigma 1457.0 um) plus one Gaussian for the diffuse pressure-plate
tail, so Python reference, C++, Mac Metal, and iPad Metal execute the exact
same separable blur primitive without 2-D FFTs.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
import hashlib
import math
from pathlib import Path

import numpy as np

from . import filters, material, spectra as sp

SPECTRAL_STOCKS = frozenset(('cinestill800t',))

# Tuned 8-term float32-stable constrained separable Gaussian fit to the exact
# multi-bounce Fresnel+TIR + infinite diffuse emulsion-base re-scatter PSF of
# DEFAULT_STACK (sum(weights) == 1.0 exact, |w| <= 4.0, min_val > 0 everywhere,
# relative 2-D L2 error 0.0193, log10 RMSE 0.013 dex).
TIR_WEIGHTS = (1.71914, -4.0, 3.45555, -1.8872, 1.20773, 0.36046, 0.12121, 0.02311)
TIR_SIGMAS_UM = (110.9, 125.8, 155.8, 200.7, 251.7, 494.5, 829.2, 1457.0)
PLATE_SIGMA_UM = 340.0
MAX_SIGMA_UM = max(*TIR_SIGMAS_UM, PLATE_SIGMA_UM)

# Match cinestill800t-v2's calibration: the unchanged global default Halation
# slider (0.7) maps to 1.0x physical remjet-free return (32.3% red / 3.4% green
# at 3200 K), while keeping the stack inside the 20-35% physical triacetate TIR
# range and staying strictly bounded (< 1.0) through slider 2.0 (57.7% red).
DEFAULT_SLIDER = 0.7


def effective_amount(amount: float) -> float:
    return float(amount) / DEFAULT_SLIDER


@dataclass(frozen=True)
class FilmStack:
    """Modeled (unmeasured) optical parameters for unprocessed CineStill 800T."""

    base_um: float = 127.0
    n_base: float = 1.485
    base_od_550: float = 0.008
    dye_od_peak: tuple[float, float, float] = (0.20, 0.72, 0.45)  # (R, G, B)
    turbidity_od_550: tuple[float, float, float] = (0.06, 0.48, 0.20)  # (R, G, B)
    turbidity_power: float = 1.40
    agx_od_blue: float = 0.55
    agx_edge_nm: float = 468.0
    agx_width_nm: float = 14.0
    yellow_od_blue: float = 1.45
    yellow_od_floor: float = 0.015
    yellow_edge_nm: float = 496.0
    yellow_width_nm: float = 16.0
    scatter_fraction: float = 0.78
    plate_reflectance: float = 0.09
    emulsion_blur_um: float = 58.0
    plate_sigma_um: float = PLATE_SIGMA_UM
    base_radial_od_per_mm: float = 0.25
    diffuse_rescatter: float = 0.30
    specular_bounce_reflectance: float = 0.12
    specular_bounces: int = 4


DEFAULT_STACK = FilmStack()


def has_spectral(stock: str) -> bool:
    return stock in SPECTRAL_STOCKS


def support_radius(pitch_um: float) -> int:
    """Finite spatial support in pixels for the parallel separable halo terms."""
    sigma = MAX_SIGMA_UM / max(float(pitch_um), 1e-6)
    return max(1, math.ceil(4.0 * sigma + 4.0))


@lru_cache(maxsize=1)
def fingerprint() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def _sigmoid(x: np.ndarray) -> np.ndarray:
    return 1.0 / (1.0 + np.exp(np.clip(x, -60.0, 60.0)))


def _fresnel_unpolarized(cos_theta_i: np.ndarray, n1: float, n2: float = 1.0) -> np.ndarray:
    ci = np.clip(np.asarray(cos_theta_i, dtype=float), 0.0, 1.0)
    sin2_i = np.maximum(0.0, 1.0 - ci * ci)
    sin2_t = (n1 / n2) ** 2 * sin2_i
    tir = sin2_t >= 1.0
    ct = np.sqrt(np.maximum(0.0, 1.0 - np.minimum(sin2_t, 1.0)))
    rs = (n1 * ci - n2 * ct) / np.maximum(n1 * ci + n2 * ct, 1e-12)
    rp = (n1 * ct - n2 * ci) / np.maximum(n1 * ct + n2 * ci, 1e-12)
    return np.where(tir, 1.0, 0.5 * (rs * rs + rp * rp))


def _oblique_capture(t: np.ndarray, sec: float) -> np.ndarray:
    return np.where(1.0 - t > 1e-8, (1.0 - t ** sec) / np.maximum(1.0 - t, 1e-12), sec)


@lru_cache(maxsize=8)
def spectral_weights(stock: str = 'cinestill800t') -> tuple[np.ndarray, np.ndarray]:
    """Return ``(W_tir, W_plate)`` of shape ``(81, 3)`` multiplying external ``S_k``."""
    if stock not in SPECTRAL_STOCKS:
        raise ValueError(f'{stock!r} does not use spectral layered-transport halation')
    stack = DEFAULT_STACK
    wl = sp.WAVELENGTH
    sens = material._profile('kodak_vision3_500t').sensitivity

    agx = stack.agx_od_blue * _sigmoid((wl - stack.agx_edge_nm) / stack.agx_width_nm)
    yellow_od = stack.yellow_od_floor + (
        stack.yellow_od_blue - stack.yellow_od_floor
    ) * _sigmoid((wl - stack.yellow_edge_nm) / stack.yellow_width_nm)
    turb = (550.0 / wl) ** stack.turbidity_power
    t_r, t_g, t_b = (
        10.0 ** (-(stack.dye_od_peak[c] * (sens[:, c] / max(float(sens[:, c].max()), 1e-12))
                   + stack.turbidity_od_550[c] * turb + agx))
        for c in range(3)
    )
    t_y = 10.0 ** (-yellow_od)
    t_base = 10.0 ** (-(stack.base_od_550 * (550.0 / wl) ** 0.8 + 0.06 * _sigmoid((wl - 392.0) / 8.0)))

    theta = np.linspace(0.0, 0.5 * math.pi - 1e-4, 4096)
    ct, st = np.cos(theta), np.sin(theta)
    w = 2.0 * ct * st
    rf = _fresnel_unpolarized(ct, stack.n_base, 1.0)
    f_tir_diff = float(np.trapezoid(w * rf, theta))
    f_plate_diff = float(np.trapezoid(w * (1.0 - rf), theta)) * stack.plate_reflectance * 0.92
    sec_clipped = np.minimum(1.0 / np.maximum(ct, 0.25), 2.4)
    sec_tir = float(np.trapezoid(w * rf * sec_clipped, theta) / max(f_tir_diff, 1e-12))
    rf0 = float(_fresnel_unpolarized(np.array([1.0]), stack.n_base, 1.0)[0])
    sf = stack.scatter_fraction
    f_tir = sf * f_tir_diff
    f_plate = sf * f_plate_diff + (1.0 - sf) * (rf0 + (1.0 - rf0) * stack.plate_reflectance * 0.92)

    def factor(sec: float) -> np.ndarray:
        tb = t_base ** (2.0 * sec)
        wr = tb * t_r * _oblique_capture(t_r, sec)
        wg = tb * t_g * (t_r ** (1.0 + sec)) * _oblique_capture(t_g, sec)
        wb = tb * t_b * ((t_y * t_g * t_r) ** (1.0 + sec)) * _oblique_capture(t_b, sec)
        return np.stack([wr, wg, wb], axis=1)

    return f_tir * factor(sec_tir), f_plate * factor(1.12)


@lru_cache(maxsize=8)
def reference_ratios(stock: str = 'cinestill800t') -> np.ndarray:
    """Total per-layer return ratio ``r_tir + r_plate`` under the stock's reference white."""
    from . import stocks
    sens = stocks.process(stock).film.sensitivity
    ref = stocks.reference_white(stock)[:, None]
    denom = (ref * sens).sum(axis=0)
    w_tir, w_plate = spectral_weights(stock)
    return (ref * (w_tir + w_plate) * sens).sum(axis=0) / denom


@lru_cache(maxsize=32)
def _default_tables(stock: str, filter_code: str | None) -> tuple[np.ndarray, np.ndarray]:
    from . import stocks
    return exposure_tables(stock, stocks.process(stock).film.sensitivity, filter_code)


def exposure_tables(
    stock: str,
    sensitivity: np.ndarray | None = None,
    filter_code: str | None = None,
) -> tuple[np.ndarray, np.ndarray]:
    """Return pre-integrated ``(tbl_tir, tbl_plate)`` of shape ``(38, 38, 3)``."""
    if sensitivity is None:
        return _default_tables(stock, filter_code)
    from . import stocks
    sens = np.asarray(sensitivity, dtype=float)
    i, j, _, basis = sp.reconstruction(0)
    d55 = sp._cie()[1][:, None]
    filt = filters.transmission(filter_code)[:, None] if filter_code else 1.0
    denom = (stocks.reference_white(stock)[:, None] * sens).sum(axis=0)
    w_tir, w_plate = spectral_weights(stock)

    def build(w_mode: np.ndarray) -> np.ndarray:
        tbl = np.zeros((sp.N + 2, sp.N + 2, 3), dtype=float)
        tbl[i, j] = basis @ (d55 * filt * w_mode * sens) / denom
        return tbl

    return build(w_tir), build(w_plate)


def apply_reference(
    field: np.ndarray,
    tile: np.ndarray,
    tbl_tir: np.ndarray,
    tbl_plate: np.ndarray,
    pitch: float,
    amount: float,
    ratios: np.ndarray,
    temp: np.ndarray,
) -> None:
    """In-place spectral TIR + plate halation using the reference ``optics._blur``."""
    if amount <= 0.0:
        return
    eff = effective_amount(amount)
    from . import optics
    h, w, _ = field.shape
    step = max(1, material._TILE // max(w, 1))
    h_buf = np.empty((h, w, 3), dtype=np.float32)

    def expose_into(tbl: np.ndarray) -> None:
        for start in range(0, h, step):
            block = tile[start:start + step].reshape(-1, 3)
            h_buf[start:start + step].reshape(-1, 3)[:] = sp.expose(
                np.maximum(block.astype(float), 0.0), tbl
            )

    expose_into(tbl_tir)
    for weight, sigma_um in zip(TIR_WEIGHTS, TIR_SIGMAS_UM):
        sigma = sigma_um / pitch
        gain = float(eff * weight)
        for c in range(3):
            if sigma <= 0.001:
                field[:, :, c] += gain * h_buf[:, :, c]
            else:
                optics._blur(h_buf[:, :, c], sigma, temp)
                field[:, :, c] += gain * temp

    expose_into(tbl_plate)
    sigma = PLATE_SIGMA_UM / pitch
    gain = float(eff)
    for c in range(3):
        if sigma <= 0.001:
            field[:, :, c] += gain * h_buf[:, :, c]
        else:
            optics._blur(h_buf[:, :, c], sigma, temp)
            field[:, :, c] += gain * temp

    denom = (1.0 + float(eff) * np.asarray(ratios, dtype=np.float32))
    np.maximum(field, 0.0, out=field)
    field /= denom[None, None, :]


def apply_fast(
    field: np.ndarray,
    rgb: np.ndarray,
    tbl_tir_quad: np.ndarray,
    tbl_plate_quad: np.ndarray,
    pitch: float,
    amount: float,
    ratios: np.ndarray,
    plane: np.ndarray,
    temp: np.ndarray,
) -> None:
    """In-place spectral TIR + plate halation using the compiled ``fc_mix`` kernel."""
    if amount <= 0.0:
        return
    eff = effective_amount(amount)
    from . import fast
    h, w, _ = field.shape
    n = h * w
    native = fast._library()
    h_buf = np.empty((h, w, 3), dtype=np.float32)

    def accumulate(sigma_um: float, gain: float) -> None:
        sigma = sigma_um / pitch
        if sigma <= 0.001:
            field[:] += gain * h_buf
            return
        radius, taps = fast._kernel(sigma)
        for c in range(3):
            # amount=0 leaves h_buf intact while leaving the blurred channel in plane.
            native.fc_mix(h_buf.ctypes.data, plane.ctypes.data, temp.ctypes.data,
                          h, w, c, radius, taps.ctypes.data, 0.0, 0)
            field[:, :, c] += gain * plane

    native.fc_expose(n, rgb.ctypes.data, h_buf.ctypes.data, sp.N, tbl_tir_quad.ctypes.data)
    for weight, sigma_um in zip(TIR_WEIGHTS, TIR_SIGMAS_UM):
        accumulate(sigma_um, float(eff * weight))

    native.fc_expose(n, rgb.ctypes.data, h_buf.ctypes.data, sp.N, tbl_plate_quad.ctypes.data)
    accumulate(PLATE_SIGMA_UM, float(eff))

    denom = (1.0 + float(eff) * np.asarray(ratios, dtype=np.float32))
    np.maximum(field, 0.0, out=field)
    field /= denom[None, None, :]
