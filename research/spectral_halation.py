"""Phase 1 prototype: spectral layered-transport halation for CineStill 800T.

Kept strictly outside ``filmcomputer/`` so all released stock hashes, frozen
renderer modules, and prior recipes remain byte-for-byte untouched.

Physical model (all stack parameters are explicit modeled hypotheses; Kodak and
CineStill do not publish unprocessed layer absorption or remjet-free PSF):
  1. Downward pass through the unprocessed emulsion stack:
     Blue AgBrI -> Yellow Carey Lea filter -> Green AgBrI -> Red AgBrI.
  2. Clear cellulose triacetate (CTA) base (d ≈ 127 um, n ≈ 1.485) backed by an
     air interface (exact unpolarized Fresnel reflectance + total internal
     reflection beyond theta_c = arcsin(1/n) ≈ 42.3 deg) and a matte-black
     camera pressure plate (broad diffuse return).
  3. Upward pass in reverse order (Red first -> Green -> Yellow filter -> Blue).

Because wavelength integration and 2-D spatial convolution are both linear, they
commute. Each spatial bounce mode ``m`` is pre-integrated into a 2-D chromaticity
exposure LUT (reusing ``spectra.reconstruction`` and ``fast.fc_expose``), so the
renderer evaluates full 81-band spectral weighting while blurring only 3 channels
per bounce mode.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
import math

import numpy as np
from scipy.fft import irfft2, next_fast_len, rfft2
from scipy.ndimage import gaussian_filter
from scipy.optimize import least_squares

from filmcomputer import (
    balance,
    fast,
    filters,
    grain_v2,
    material,
    optics,
    spectra as sp,
    stocks,
)
from filmcomputer.types import Controls

MODES = ('zero', 'current', 'tir_rgb', 'spectral_gauss', 'spectral_tir')


@dataclass(frozen=True)
class FilmStack:
    """Modeled (unmeasured) optical parameters for unprocessed CineStill 800T."""

    # Clear CTA cinema base (5 mil = 127 um), standard refractive index.
    base_um: float = 127.0
    n_base: float = 1.485
    base_od_550: float = 0.008

    # Peak single-pass sensitizing-dye optical density per emulsion layer
    # (distinct from external sensitivity S_k; fast T-grain red layer transmits
    # more than green/blue).
    dye_od_peak: tuple[float, float, float] = (0.20, 0.72, 0.45)  # (R, G, B)

    # Non-sensitizing turbidity / trim-dye attenuation at 550 nm per layer,
    # rising toward shorter wavelengths as (550 / lambda)^turbidity_power.
    turbidity_od_550: tuple[float, float, float] = (0.06, 0.48, 0.20)  # (R, G, B)
    turbidity_power: float = 1.40

    # Intrinsic AgBrI UV/blue absorption per emulsion layer (steep edge ~468 nm).
    agx_od_blue: float = 0.55
    agx_edge_nm: float = 468.0
    agx_width_nm: float = 14.0

    # Yellow Carey Lea colloidal silver filter between Blue and Green layers.
    yellow_od_blue: float = 1.45
    yellow_od_floor: float = 0.015
    yellow_edge_nm: float = 496.0
    yellow_width_nm: float = 16.0

    # Fraction of surviving downward flux scattered diffusely (Lambertian) by
    # the turbid AgBrI emulsion before entering the base; remainder stays
    # ballistic (near-normal lens cone: ~4% Fresnel + pressure-plate bounce).
    scatter_fraction: float = 0.78
    # Matte-black camera pressure plate diffuse reflectance (sub-critical rays).
    plate_reflectance: float = 0.09

    # Lateral emulsion scatter sigma (um) softening the TIR ring + double pass.
    emulsion_blur_um: float = 58.0
    # Broad pressure-plate diffuse bounce sigma (um).
    plate_sigma_um: float = 340.0
    # Weak exponential attenuation in the base/interface to bound extreme r.
    base_radial_od_per_mm: float = 0.25
    # Fraction of upward TIR flux diffusely back-scattered by the turbid red
    # emulsion into subsequent CTA-base bounces: K_spec / (1 - rho * K_1).
    diffuse_rescatter: float = 0.30
    # Coherent specular bounce reflectance at the emulsion-base interface.
    specular_bounce_reflectance: float = 0.12
    # Number of coherent specular bounces k = 1..specular_bounces.
    specular_bounces: int = 4

    @property
    def critical_angle_rad(self) -> float:
        return math.asin(1.0 / self.n_base)

    @property
    def critical_radius_um(self) -> float:
        return 2.0 * self.base_um * math.tan(self.critical_angle_rad)

    @property
    def tir_flux_fraction(self) -> float:
        """Exact fraction of Lambertian-scattered flux above theta_c."""
        return 1.0 - 1.0 / (self.n_base * self.n_base)


DEFAULT_STACK = FilmStack()


def _sigmoid(x: np.ndarray) -> np.ndarray:
    return 1.0 / (1.0 + np.exp(np.clip(x, -60.0, 60.0)))


def fresnel_unpolarized(cos_theta_i: np.ndarray, n1: float, n2: float = 1.0) -> np.ndarray:
    """Exact unpolarized Fresnel reflectance from medium n1 into n2 (TIR -> 1)."""
    ci = np.clip(np.asarray(cos_theta_i, dtype=float), 0.0, 1.0)
    sin2_i = np.maximum(0.0, 1.0 - ci * ci)
    sin2_t = (n1 / n2) ** 2 * sin2_i
    tir = sin2_t >= 1.0
    ct = np.sqrt(np.maximum(0.0, 1.0 - np.minimum(sin2_t, 1.0)))
    rs = (n1 * ci - n2 * ct) / np.maximum(n1 * ci + n2 * ct, 1e-12)
    rp = (n1 * ct - n2 * ci) / np.maximum(n1 * ct + n2 * ci, 1e-12)
    r = 0.5 * (rs * rs + rp * rp)
    return np.where(tir, 1.0, r)


def _layer_transmittances(stack: FilmStack = DEFAULT_STACK) -> dict[str, np.ndarray]:
    """Compute single-pass normal-incidence transmittances T(lambda) (81 bands)."""
    wl = sp.WAVELENGTH
    v500 = material._profile('kodak_vision3_500t')
    sens = v500.sensitivity  # (81, 3) in (R, G, B) order

    agx = stack.agx_od_blue * _sigmoid((wl - stack.agx_edge_nm) / stack.agx_width_nm)
    yellow_od = stack.yellow_od_floor + (
        stack.yellow_od_blue - stack.yellow_od_floor
    ) * _sigmoid((wl - stack.yellow_edge_nm) / stack.yellow_width_nm)
    turb_scale = (550.0 / wl) ** stack.turbidity_power

    # Estimate normalized per-layer dye shapes. For Red and Green, sens already
    # includes upstream yellow/AgX filtering; keep peaks bounded cleanly.
    t_layers = []
    for c in range(3):
        s_norm = sens[:, c] / max(float(sens[:, c].max()), 1e-12)
        od = (
            stack.dye_od_peak[c] * s_norm
            + stack.turbidity_od_550[c] * turb_scale
            + agx
        )
        t_layers.append(10.0 ** (-od))

    t_r, t_g, t_b = t_layers
    t_y = 10.0 ** (-yellow_od)
    base_od = stack.base_od_550 * (550.0 / wl) ** 0.8 + 0.06 * _sigmoid((wl - 392.0) / 8.0)
    t_base = 10.0 ** (-base_od)
    return {'R': t_r, 'G': t_g, 'B': t_b, 'Y': t_y, 'base': t_base}


def _mode_flux_weights(stack: FilmStack = DEFAULT_STACK) -> tuple[float, float, float]:
    """Integrate Lambertian angular flux against exact Fresnel reflectance.

    Returns ``(f_fresnel_tir, f_plate, mean_sec_tir)`` where:
      - ``f_fresnel_tir``: fraction of downward flux returned by base-air Fresnel + TIR
      - ``f_plate``: fraction returned after exiting to the diffuse pressure plate
      - ``mean_sec_tir``: flux-weighted mean 1/cos(theta) for the Fresnel+TIR rays
    """
    theta = np.linspace(0.0, 0.5 * math.pi - 1e-4, 4096)
    ct = np.cos(theta)
    st = np.sin(theta)
    # Lambertian flux weight: 2 * cos(theta) * sin(theta) dtheta integrates to 1.
    w = 2.0 * ct * st
    rf = fresnel_unpolarized(ct, stack.n_base, 1.0)
    f_tir_diff = float(np.trapezoid(w * rf, theta))
    # Sub-critical transmitted light hits pressure plate (approx 0.92 re-entry).
    f_plate_diff = float(np.trapezoid(w * (1.0 - rf), theta)) * stack.plate_reflectance * 0.92
    sec_clipped = np.minimum(1.0 / np.maximum(ct, 0.25), 2.4)
    mean_sec = float(np.trapezoid(w * rf * sec_clipped, theta) / max(f_tir_diff, 1e-12))
    # Ballistic fraction strikes the base near normal (small Fresnel + plate).
    rf0 = float(fresnel_unpolarized(np.array([1.0]), stack.n_base, 1.0)[0])
    sf = stack.scatter_fraction
    f_tir = sf * f_tir_diff
    f_plate = sf * f_plate_diff + (1.0 - sf) * (rf0 + (1.0 - rf0) * stack.plate_reflectance * 0.92)
    return f_tir, f_plate, mean_sec


def _oblique_capture(t: np.ndarray, sec: float) -> np.ndarray:
    """Beer-Lambert oblique absorption enhancement ``(1 - T^sec) / (1 - T)``."""
    return np.where(1.0 - t > 1e-8, (1.0 - t ** sec) / np.maximum(1.0 - t, 1e-12), sec)


@lru_cache(maxsize=8)
def spectral_return_weights(stack: FilmStack = DEFAULT_STACK) -> tuple[np.ndarray, np.ndarray]:
    """Return ``(W_tir, W_plate)`` of shape ``(81, 3)`` multiplying external ``S_k``.

    Because external sensitivity ``S_k(lambda) = T_above_k(lambda) * S_k^int(lambda)``,
    upstream transmittances cancel cleanly when forming the upward-pass return.
    Returned oblique rays traverse each layer with path factor ``sec = 1/cos(theta)``,
    raising their latent-image capture probability by ``(1 - T_k^sec) / (1 - T_k)``:
      - Red   (bottom): T_R * cap(T_R, sec)
      - Green (middle): T_G * T_R^(1+sec) * cap(T_G, sec)
      - Blue  (top):    T_B * (T_Y * T_G * T_R)^(1+sec) * cap(T_B, sec)
    """
    t = _layer_transmittances(stack)
    f_tir, f_plate, sec_tir = _mode_flux_weights(stack)
    sec_plate = 1.12  # near-normal sub-critical cone + diffuse return

    def stack_factor(sec: float) -> np.ndarray:
        tb = t['base'] ** (2.0 * sec)
        w_r = tb * t['R'] * _oblique_capture(t['R'], sec)
        w_g = tb * t['G'] * (t['R'] ** (1.0 + sec)) * _oblique_capture(t['G'], sec)
        w_b = tb * t['B'] * ((t['Y'] * t['G'] * t['R']) ** (1.0 + sec)) * _oblique_capture(t['B'], sec)
        return np.stack([w_r, w_g, w_b], axis=1)

    w_tir = f_tir * stack_factor(sec_tir)
    w_plate = f_plate * stack_factor(sec_plate)
    return w_tir, w_plate


@lru_cache(maxsize=8)
def reference_return_ratios(stack: FilmStack = DEFAULT_STACK) -> tuple[np.ndarray, np.ndarray]:
    """Effective per-layer return ratios ``(r_tir, r_plate)`` under 3200 K tungsten."""
    film = stocks.process('cinestill800t').film
    ref = stocks.reference_white('cinestill800t')[:, None]
    denom = (ref * film.sensitivity).sum(axis=0)
    w_tir, w_plate = spectral_return_weights(stack)
    r_tir = (ref * w_tir * film.sensitivity).sum(axis=0) / denom
    r_plate = (ref * w_plate * film.sensitivity).sum(axis=0) / denom
    return r_tir, r_plate


def _filter_spectrum(filter_code: str | None) -> np.ndarray:
    if not filter_code:
        return np.ones_like(sp.WAVELENGTH)
    return filters.transmission(filter_code)


@lru_cache(maxsize=32)
def exposure_tables(
    filter_code: str | None = None,
    stack: FilmStack = DEFAULT_STACK,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Pre-integrated 2-D chromaticity LUTs ``(tbl_dir, tbl_tir, tbl_plate)``."""
    film = stocks.process('cinestill800t').film
    sens = film.sensitivity
    i, j, _, basis = sp.reconstruction(0)
    d55 = sp._cie()[1][:, None]
    filt = _filter_spectrum(filter_code)[:, None]
    denom = (stocks.reference_white('cinestill800t')[:, None] * sens).sum(axis=0)
    w_tir, w_plate = spectral_return_weights(stack)

    def build(eff_sens: np.ndarray) -> np.ndarray:
        tbl = np.zeros((sp.N + 2, sp.N + 2, 3), dtype=float)
        tbl[i, j] = basis @ (d55 * filt * eff_sens) / denom
        return fast._quad(tbl)

    return build(sens), build(w_tir * sens), build(w_plate * sens)


@lru_cache(maxsize=64)
def radial_kernels(
    pitch_um: float,
    stack: FilmStack = DEFAULT_STACK,
) -> tuple[np.ndarray, np.ndarray, int]:
    """Build normalized 2-D radial PSFs ``(k_tir, k_plate, radius_px)``.

    ``k_tir`` integrates exact unpolarized Fresnel + TIR reflectance over the
    clear base geometry ``r = 2 * d * tan(theta)`` and softens with the
    two-pass emulsion scatter Gaussian ``emulsion_blur_um``.
    ``k_plate`` is the broad diffuse pressure-plate Gaussian veil.
    """
    pitch = max(float(pitch_um), 0.5)
    multi = (stack.diffuse_rescatter > 0.0 or stack.specular_bounces > 1)
    max_r_um = max(
        stack.critical_radius_um + 5.5 * stack.emulsion_blur_um,
        4.6 * stack.plate_sigma_um,
        4500.0 if multi else 0.0,
    )
    rad = max(8, min(int(math.ceil(max_r_um / pitch)), 512 if multi else 384))
    coords = np.arange(-rad, rad + 1, dtype=np.float64) * pitch
    yy, xx = np.meshgrid(coords, coords, indexing='ij')
    r = np.hypot(xx, yy)
    r_max = rad * pitch
    # Smooth circular cosine taper on the outer 10-12% so extreme HDR point sources
    # never reveal the square kernel boundary.
    taper_start = 0.90 if multi else 0.88
    t_edge = np.clip((r - taper_start * r_max) / max((1.0 - taper_start) * r_max, 1e-6), 0.0, 1.0)
    taper = 0.5 * (1.0 + np.cos(math.pi * t_edge))

    # Exact base-air Fresnel + TIR 2-D PSF (coherent specular bounces k = 1..N)
    # for Lambertian-scattered light.
    k_tir = np.zeros_like(r)
    k1_raw = None
    n_spec = max(1, int(stack.specular_bounces))
    for k in range(1, n_spec + 1):
        two_kd = 2.0 * k * stack.base_um
        s = r / two_kd
        cos_t = 1.0 / np.sqrt(1.0 + s * s)
        rf = fresnel_unpolarized(cos_t, stack.n_base, 1.0)
        path_mm = (two_kd * np.sqrt(1.0 + s * s)) / 1000.0
        atten = 10.0 ** (-stack.base_radial_od_per_mm * path_mm)
        kk = (rf ** k) * (stack.specular_bounce_reflectance ** (k - 1)) * atten / (
            ((1.0 + s * s) ** 2) * (k * k)
        )
        if k == 1:
            k1_raw = kk.copy()
        k_tir += kk
    # Soften by two-pass emulsion scatter sigma (in pixels).
    sig_em_px = stack.emulsion_blur_um / pitch
    if sig_em_px > 0.2:
        k_tir = gaussian_filter(k_tir, sig_em_px, mode='constant', cval=0.0)
    if stack.diffuse_rescatter > 0.0 and k1_raw is not None:
        k1 = gaussian_filter(k1_raw, sig_em_px, mode='constant', cval=0.0) if sig_em_px > 0.2 else k1_raw
        k1_sum = max(float(k1.sum()), 1e-18)
        k1 = k1 / k1_sum
        sz = 2 * rad + 1
        n_fft = next_fast_len(2 * sz)
        k1_pad = np.zeros((n_fft, n_fft), dtype=np.float64)
        k1_pad[:sz, :sz] = k1
        k1_pad = np.roll(k1_pad, (-rad, -rad), axis=(0, 1))
        ks_pad = np.zeros((n_fft, n_fft), dtype=np.float64)
        ks_pad[:sz, :sz] = k_tir / max(float(k_tir.sum()), 1e-18)
        ks_pad = np.roll(ks_pad, (-rad, -rad), axis=(0, 1))
        K1 = rfft2(k1_pad)
        k_full = np.roll(
            irfft2(rfft2(ks_pad) / (1.0 - stack.diffuse_rescatter * K1), s=(n_fft, n_fft)),
            (rad, rad),
            axis=(0, 1),
        )
        k_tir = k_full[:sz, :sz]
    k_tir = np.maximum(k_tir * taper, 0.0)
    k_tir /= max(float(k_tir.sum()), 1e-18)

    # Broad diffuse pressure-plate bounce.
    k_plate = np.exp(-0.5 * (r / stack.plate_sigma_um) ** 2) * taper
    k_plate /= max(float(k_plate.sum()), 1e-18)
    return k_tir.astype(np.float32), k_plate.astype(np.float32), rad


def fit_signed_gaussians(
    stack: FilmStack = DEFAULT_STACK,
    n_terms: int = 4,
) -> tuple[np.ndarray, np.ndarray, float]:
    """Fit ``k_tir`` with a sum of ``n_terms`` signed 2-D Gaussians (for Metal/C++).

    Returns ``(weights, sigmas_um, rel_l2_error)`` where ``weights.sum() ≈ 1``.
    """
    pitch = 10.0
    k_tir, _, rad = radial_kernels(pitch, stack)
    r = np.arange(0, rad + 1, dtype=float) * pitch
    target = k_tir[rad, rad:].astype(float) / (pitch * pitch)
    # Weight residuals by sqrt(2*pi*r) to match 2-D L2 energy error.
    area_w = np.sqrt(np.maximum(2.0 * math.pi * r * pitch, pitch * pitch))
    init_sig = np.geomspace(max(stack.emulsion_blur_um * 1.1, 40.0), 480.0, n_terms)
    init_w = np.full(n_terms, 1.0 / n_terms)
    init_w[0] = -0.8
    init_w[1] = 1.6

    def eval_g(params):
        w = params[:n_terms]
        s = np.exp(params[n_terms:])
        basis = np.exp(-0.5 * (r[:, None] / s[None, :]) ** 2) / (2.0 * math.pi * s[None, :] ** 2)
        return basis @ w

    x0 = np.concatenate([init_w, np.log(init_sig)])
    lo = np.concatenate([np.full(n_terms, -20.0), np.full(n_terms, np.log(15.0))])
    hi = np.concatenate([np.full(n_terms, 20.0), np.full(n_terms, np.log(1500.0))])
    res = least_squares(lambda p: (eval_g(p) - target) * area_w, x0, bounds=(lo, hi), max_nfev=4000)
    w = res.x[:n_terms]
    s = np.exp(res.x[n_terms:])
    order = np.argsort(s)
    w, s = w[order], s[order]
    pred = eval_g(res.x)
    rel_l2 = float(np.linalg.norm((pred - target) * area_w) / np.linalg.norm(target * area_w))
    return w, s, rel_l2


def _convolve_fft_reflect(plane: np.ndarray, kernel: np.ndarray, pad: int) -> np.ndarray:
    """Exact 2-D convolution with reflect padding via float32 rfft2."""
    h, w = plane.shape
    padded = np.pad(plane, ((pad, pad), (pad, pad)), mode='reflect')
    ph, pw = padded.shape
    kh, kw = kernel.shape
    fh = next_fast_len(ph)
    fw = next_fast_len(pw)
    k_full = np.zeros((fh, fw), dtype=np.float32)
    k_full[:kh, :kw] = kernel
    k_full = np.roll(k_full, (-(kh // 2), -(kw // 2)), axis=(0, 1))
    out = irfft2(rfft2(padded, s=(fh, fw)) * rfft2(k_full, s=(fh, fw)), s=(fh, fw))
    return out[pad : pad + h, pad : pad + w].astype(np.float32, copy=False)


def _convolve_rgb_kernels(
    field_rgb: np.ndarray,
    kernel: np.ndarray,
    pad: int,
) -> np.ndarray:
    """Convolve a 3-channel (H, W, 3) float32 image with one shared 2-D kernel."""
    h, w, _ = field_rgb.shape
    kh, kw = kernel.shape
    # Cap pad for tiny synthetic images while still staying reflect-valid.
    pad_h = min(pad, max(h - 1, 0))
    pad_w = min(pad, max(w - 1, 0))
    # For valid reflection when kernel is larger than the image, use edge mode.
    mode = 'reflect' if (pad <= h - 1 and pad <= w - 1) else 'edge'
    if mode == 'edge':
        pad_h = pad_w = pad
    fh = next_fast_len(h + 2 * pad_h)
    fw = next_fast_len(w + 2 * pad_w)
    k_full = np.zeros((fh, fw), dtype=np.float32)
    k_full[:kh, :kw] = kernel
    k_full = np.roll(k_full, (-(kh // 2), -(kw // 2)), axis=(0, 1))
    kf = rfft2(k_full, s=(fh, fw))
    out = np.empty_like(field_rgb, dtype=np.float32)
    for c in range(3):
        padded = np.pad(field_rgb[:, :, c], ((pad_h, pad_h), (pad_w, pad_w)), mode=mode)
        conv = irfft2(rfft2(padded, s=(fh, fw)) * kf, s=(fh, fw))
        out[:, :, c] = conv[pad_h : pad_h + h, pad_w : pad_w + w]
    return out


def _blur_two_gauss(field_rgb: np.ndarray, opt: optics.Optics, pitch: float) -> np.ndarray:
    """Current v1 two-scale Gaussian halo PSF applied to a 3-channel return field."""
    out = np.empty_like(field_rgb, dtype=np.float32)
    tmp = np.empty(field_rgb.shape[:2], dtype=np.float32)
    tmp2 = np.empty_like(tmp)
    s1 = opt.return_um / pitch
    s2 = opt.return_um * 2.6 / pitch
    for c in range(3):
        optics._blur(field_rgb[:, :, c], s1, tmp)
        optics._blur(field_rgb[:, :, c], s2, tmp2)
        out[:, :, c] = 0.76 * tmp + 0.24 * tmp2
    return out


def render(
    rgb: np.ndarray,
    *,
    mode: str = 'spectral_tir',
    controls: Controls = Controls(),
    halation: float = 0.7,
    diffusion: float = 1.0,
    grain: float = 0.7,
    gate_mm: float = 36.0,
    seed: int = 137,
    one_light: bool = False,
    filter_code: str | None = None,
    preserve_uniform: bool = True,
    stack: FilmStack = DEFAULT_STACK,
    return_exposure: bool = False,
) -> np.ndarray:
    """Render CineStill 800T with the selected halation model.

    If ``return_exposure=True``, returns the pre-development linear layer
    exposures ``(H, W, 3)`` instead of the finished linear sRGB print.
    """
    if mode not in MODES:
        raise ValueError(f'Unknown halation mode {mode!r}; expected one of {MODES}')

    x = fast._f(material._inputs(rgb, 'cinestill800t', controls, 0))
    h, w, _ = x.shape
    n = h * w
    if not n:
        return np.empty_like(x)

    native = fast._library()
    grid = 81
    p_base, _, curve, inverse, _, _, paper, paper_inv, view, matrix = stocks.prepared(
        'cinestill800t', grid
    )
    p = balance.process('cinestill800t', one_light=one_light)
    tbl_dir, tbl_tir, tbl_plate = exposure_tables(filter_code, stack)

    field = np.empty_like(x, dtype=np.float32)
    native.fc_expose(n, x.ctypes.data, field.ctypes.data, sp.N, tbl_dir.ctypes.data)

    pitch = gate_mm * 1000.0 / max(h, w)
    opt = stocks.optic('cinestill800t')
    plane = np.empty((h, w), np.float32)
    scratch = np.empty_like(plane)

    # 1. Direct emulsion MTF diffusion (kept identical across all modes).
    if diffusion:
        fast._scatter(field, plane, scratch, pitch, opt, 0.0, diffusion, inhibit=False)

    # 2. Halation stage.
    if halation > 0.0 and mode != 'zero':
        if mode == 'current':
            fast._scatter(field, plane, scratch, pitch, opt, halation, 0.0, inhibit=False)
        elif mode == 'tir_rgb':
            # Ablation: same v1 RGB return fractions, replaced with TIR + plate PSF.
            f_v1 = np.asarray(opt.return_fraction, dtype=np.float32)
            r_v1 = f_v1 / np.maximum(1.0 - f_v1, 1e-6)
            r_tir_ref, r_plate_ref = reference_return_ratios(stack)
            split = (r_tir_ref / np.maximum(r_tir_ref + r_plate_ref, 1e-12)).astype(np.float32)
            k_tir, k_plate, rad = radial_kernels(pitch, stack)
            b_tir = _convolve_rgb_kernels(field, k_tir, rad)
            b_plate = _convolve_rgb_kernels(field, k_plate, rad)
            ret = b_tir * (r_v1 * split)[None, None, :] + b_plate * (r_v1 * (1.0 - split))[None, None, :]
            denom = (1.0 + halation * r_v1) if preserve_uniform else (1.0 + r_v1)
            field = (field + halation * ret) / denom[None, None, :]
        elif mode in ('spectral_gauss', 'spectral_tir'):
            r_tir_ref, r_plate_ref = reference_return_ratios(stack)
            r_tot = (r_tir_ref + r_plate_ref).astype(np.float32)
            h_tir = np.empty_like(x, dtype=np.float32)
            h_plate = np.empty_like(x, dtype=np.float32)
            native.fc_expose(n, x.ctypes.data, h_tir.ctypes.data, sp.N, tbl_tir.ctypes.data)
            native.fc_expose(n, x.ctypes.data, h_plate.ctypes.data, sp.N, tbl_plate.ctypes.data)
            if mode == 'spectral_gauss':
                ret = _blur_two_gauss(h_tir + h_plate, opt, pitch)
            else:
                k_tir, k_plate, rad = radial_kernels(pitch, stack)
                ret = _convolve_rgb_kernels(h_tir, k_tir, rad) + _convolve_rgb_kernels(
                    h_plate, k_plate, rad
                )
            denom = (1.0 + halation * r_tot) if preserve_uniform else (1.0 + r_tot)
            field = (field + halation * ret) / denom[None, None, :]
    elif mode in ('tir_rgb', 'spectral_gauss', 'spectral_tir') and not preserve_uniform:
        if mode == 'tir_rgb':
            f_v1 = np.asarray(opt.return_fraction, dtype=np.float32)
            r_tot = f_v1 / np.maximum(1.0 - f_v1, 1e-6)
        else:
            r_tir_ref, r_plate_ref = reference_return_ratios(stack)
            r_tot = (r_tir_ref + r_plate_ref).astype(np.float32)
        field = field / (1.0 + r_tot)[None, None, :]

    field = np.ascontiguousarray(field, dtype=np.float32)
    if return_exposure:
        return field

    # 3. Development, adjacency, grain, and Endura print (identical to v1).
    bias = np.array([controls.warmth, controls.tint])
    shift = fast._f(p.offsets + material._LOG2 * controls.film_ev)
    native.fc_develop(n, field.ctypes.data, shift.ctypes.data, p.strength, curve.ctypes.data)
    if diffusion:
        fast._scatter(field, plane, scratch, pitch, opt, 0.0, diffusion, inhibit=True)
    del plane, scratch
    if grain:
        weights = grain_v2.kernel(opt.grain_um, pitch)
        radius = len(weights) // 2
        taps = fast._f(weights[radius:])
        keys = np.random.Philox(seed=seed).state['state']['key']
        gain = grain * opt.concentration_rms
        native.fc_grain(
            field.ctypes.data, h, w, keys.ctypes.data, radius, taps.ctypes.data,
            gain, opt.correlation, inverse.ctypes.data,
        )
    light = balance.print_lut('cinestill800t', *bias, one_light=one_light)
    native.fc_finish(
        n, field.ctypes.data, inverse.ctypes.data, fast._GRID_LIGHT, light.ctypes.data,
        material._LOG2 * controls.print_ev, paper.ctypes.data, paper_inv.ctypes.data,
        grid, view.ctypes.data, matrix.ctypes.data,
    )
    return field
