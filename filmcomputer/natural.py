"""Clean-room HNCS-architecture digital color finish (Natural).

Mirrors filmcomputer/NaturalColor.hpp and native/iPad/Core/Preview.metal across
Python, Mac, iPad, and Android while keeping legacy `neutral` and every film stock
bit-identical:
  1. Wide linear opponent projection (Rec.2020 -> Y, Cb, Cr) with exact inverse.
  2. Compact 65x65x2 float32 Scaled2DLUT (33.8 KB) over (Cb/Y, Cr/Y) with exact
     power-of-two grid spacing (1/16) so neutral (0,0) lands on node (20,24).
  3. Exposure-scaled quadratic low-luminance shadow desaturation (Y < 0.22).
  4. Open-shadow medium-format base gradation anchored at 0.18 -> 0.18 and
     diffuse white y=1.0 -> 0.74 (L* ~ 89), plus optional 0-EV UltraHDR Rec.2020.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
import hashlib
from pathlib import Path
import numpy as np

from . import material, spectra as sp

REC2020_Y = np.array([0.2627002120, 0.6779980715, 0.0593017165], dtype=np.float64)
_KB = float(REC2020_Y[2])
_KR = float(REC2020_Y[0])
_KG = float(REC2020_Y[1])
_CB_DEN = 2.0 * (1.0 - _KB)
_CR_DEN = 2.0 * (1.0 - _KR)

RGB_TO_YCBCR = np.array([
    [_KR,                 _KG,                 _KB],
    [-_KR / _CB_DEN,     -_KG / _CB_DEN,      0.5],
    [0.5,                -_KG / _CR_DEN,     -_KB / _CR_DEN],
], dtype=np.float64)

YCBCR_TO_RGB = np.linalg.inv(RGB_TO_YCBCR)
_OUT_CB = YCBCR_TO_RGB[:, 1].copy()
_OUT_CR = YCBCR_TO_RGB[:, 2].copy()
SRGB_Y = np.array([0.2126390059, 0.7151686788, 0.0721923154], dtype=np.float64)


@lru_cache(maxsize=4)
def fingerprint(profile_name: str = 'natural_standard') -> str:
    h = hashlib.sha256(f'natural:{profile_name}'.encode())
    for fn in ('natural.py', 'NaturalColor.hpp'):
        p = Path(__file__).with_name(fn)
        if p.is_file():
            h.update(p.read_bytes())
    return h.hexdigest()


def linear_to_lstar(y: np.ndarray) -> np.ndarray:
    y = np.maximum(y, 0.0)
    return np.where(y <= 0.00885645168, 9.03296296296 * y, 1.16 * np.cbrt(y) - 0.16)


def lstar_to_linear(lstar: np.ndarray) -> np.ndarray:
    lstar = np.maximum(lstar, 0.0)
    return np.where(lstar <= 0.08, lstar / 9.03296296296, ((lstar + 0.16) / 1.16) ** 3)


@dataclass(frozen=True)
class Scaled2DLUT:
    table: np.ndarray
    cb_min: float
    cb_max: float
    cr_min: float
    cr_max: float

    @property
    def ncr(self) -> int:
        return int(self.table.shape[0])

    @property
    def ncb(self) -> int:
        return int(self.table.shape[1])

    def lookup(self, cb: np.ndarray, cr: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
        sx = (self.ncb - 1) / (self.cb_max - self.cb_min)
        sy = (self.ncr - 1) / (self.cr_max - self.cr_min)
        fx = np.clip((cb - self.cb_min) * sx, 0.0, self.ncb - 1.0)
        fy = np.clip((cr - self.cr_min) * sy, 0.0, self.ncr - 1.0)
        ix = np.minimum(fx.astype(np.int32), self.ncb - 2)
        iy = np.minimum(fy.astype(np.int32), self.ncr - 2)
        tx = fx - ix
        ty = fy - iy
        tbl = self.table
        c00 = tbl[iy, ix]
        c01 = tbl[iy, ix + 1]
        c10 = tbl[iy + 1, ix]
        c11 = tbl[iy + 1, ix + 1]
        col0 = c00 + (c10 - c00) * ty[..., None]
        col1 = c01 + (c11 - c01) * ty[..., None]
        res = col0 + (col1 - col0) * tx[..., None]
        return res[..., 0], res[..., 1]


@dataclass(frozen=True)
class NaturalProfile:
    name: str
    sectors: tuple[tuple[float, float, float, float], ...]
    global_chroma: float = 1.18
    chroma_roll_knee: float = 1.15
    chroma_roll_cap: float = 2.40
    shadow_desat_limit: float = 0.22
    shadow_desat_strength: float = 0.14
    mid_contrast: float = 0.06
    white_headroom_ev: float = 2.8
    diffuse_white_target: float = 0.74
    highlight_per_channel_mix: float = 0.28


PROFILES: dict[str, NaturalProfile] = {
    'natural_standard': NaturalProfile(
        name='Natural Standard',
        sectors=(
            (130.0, 22.0, -4.2, 1.02),
            (166.0, 18.0, -1.5, 0.98),
            (208.0, 28.0, +0.5, 1.00),
            (342.0, 32.0, -1.8, 1.06),
            (314.0, 20.0, -0.8, 1.02),
        ),
        global_chroma=1.18,
        shadow_desat_limit=0.22,
        shadow_desat_strength=0.14,
        mid_contrast=0.06,
        white_headroom_ev=2.8,
        diffuse_white_target=0.74,
        highlight_per_channel_mix=0.28,
    ),
    'natural_soft': NaturalProfile(
        name='Natural Soft',
        sectors=(
            (130.0, 22.0, -3.5, 1.01),
            (166.0, 18.0, -1.2, 0.99),
            (208.0, 28.0, +0.4, 1.00),
            (342.0, 32.0, -1.5, 1.04),
            (314.0, 20.0, -0.5, 1.01),
        ),
        global_chroma=1.12,
        shadow_desat_limit=0.20,
        shadow_desat_strength=0.10,
        mid_contrast=0.03,
        white_headroom_ev=3.0,
        diffuse_white_target=0.72,
        highlight_per_channel_mix=0.22,
    ),
    'natural_repro': NaturalProfile(
        name='Natural Reproduction',
        sectors=(),
        global_chroma=1.0,
        chroma_roll_knee=2.5,
        chroma_roll_cap=5.0,
        shadow_desat_limit=0.22,
        shadow_desat_strength=0.0,
        mid_contrast=0.0,
        white_headroom_ev=3.2,
        diffuse_white_target=0.76,
        highlight_per_channel_mix=0.05,
    ),
}


def _angular_gaussian(angle_deg: np.ndarray, center_deg: float, sigma_deg: float) -> np.ndarray:
    diff = (angle_deg - center_deg + 180.0) % 360.0 - 180.0
    return np.exp(-0.5 * (diff / sigma_deg) ** 2)


@lru_cache(maxsize=8)
def build_chroma_lut(profile_name: str = 'natural_standard', grid_size: int = 65) -> Scaled2DLUT:
    """Bake clean-room 2D chromaticity field into a 65x65x2 float32 Scaled2DLUT (33.8 KB)."""
    prof = PROFILES[profile_name]
    cb_min, cb_max = -1.25, 2.75
    cr_min, cr_max = -1.50, 2.50
    cbs = np.linspace(cb_min, cb_max, grid_size, dtype=np.float64)
    crs = np.linspace(cr_min, cr_max, grid_size, dtype=np.float64)
    cb_g, cr_g = np.meshgrid(cbs, crs)

    rad = np.hypot(cb_g, cr_g)
    ang_deg = np.degrees(np.arctan2(cr_g, cb_g)) % 360.0
    pin = (rad * rad) / (rad * rad + 0.0004)

    d_ang = np.zeros_like(rad)
    c_mult = np.full_like(rad, prof.global_chroma)
    for center_deg, sigma_deg, rot_deg, mult in prof.sectors:
        w = _angular_gaussian(ang_deg, center_deg, sigma_deg)
        d_ang += w * rot_deg
        c_mult *= 1.0 + w * (mult - 1.0)

    scaled_rad = rad * (1.0 + pin * (c_mult - 1.0))
    if prof.chroma_roll_cap < 3.5:
        excess = np.maximum(scaled_rad - prof.chroma_roll_knee, 0.0)
        head = max(prof.chroma_roll_cap - prof.chroma_roll_knee, 1e-6)
        new_rad = np.where(
            scaled_rad <= prof.chroma_roll_knee,
            scaled_rad,
            prof.chroma_roll_knee + head * excess / (head + excess),
        )
    else:
        new_rad = scaled_rad

    new_ang = np.radians(ang_deg + pin * d_ang)
    mcb = np.where(rad > 1e-12, new_rad * np.cos(new_ang), 0.0)
    mcr = np.where(rad > 1e-12, new_rad * np.sin(new_ang), 0.0)
    table = np.stack([mcb, mcr], axis=-1).astype(np.float32)
    return Scaled2DLUT(table=table, cb_min=cb_min, cb_max=cb_max, cr_min=cr_min, cr_max=cr_max)


def pack_params(profile_name: str = 'natural_standard') -> tuple[np.ndarray, np.ndarray]:
    """Return (lut_f32[65,65,2], params_f32[9]) matching fc::natural::Params in NaturalColor.hpp."""
    prof = PROFILES[profile_name]
    lut = build_chroma_lut(profile_name)
    params = np.array([
        lut.cb_min, lut.cb_max, lut.cr_min, lut.cr_max,
        prof.shadow_desat_limit, prof.shadow_desat_strength,
        prof.mid_contrast, prof.diffuse_white_target, prof.highlight_per_channel_mix,
    ], dtype=np.float32)
    return lut.table, params


def _base_gradation_1d(y: np.ndarray, prof: NaturalProfile) -> np.ndarray:
    y = np.maximum(y, 0.0)
    y_mid = 0.18
    w_t = float(prof.diffuse_white_target)
    t = np.maximum(y - y_mid, 0.0) / (1.0 - y_mid)
    p = 1.65
    alpha = ((1.0 - y_mid) / max(w_t - y_mid, 1e-4)) ** p - 1.0
    y_comp = np.where(
        y <= y_mid,
        y,
        y_mid + (1.0 - y_mid) * t / np.power(1.0 + alpha * np.power(t, p), 1.0 / p),
    )
    l = linear_to_lstar(y_comp)
    l_mid = float(linear_to_lstar(np.array(y_mid)))
    if prof.mid_contrast != 0.0:
        u = l - l_mid
        l = np.clip(l + prof.mid_contrast * (l * (1.0 - l)) * np.tanh(u / 0.25), 0.0, 1.0)
    return lstar_to_linear(l)


def low_luma_desat_weight(y_linear: np.ndarray, prof: NaturalProfile, ev_gain: float = 1.0) -> np.ndarray:
    if prof.shadow_desat_strength <= 0.0:
        return np.ones_like(y_linear, dtype=np.float64)
    limit = max(prof.shadow_desat_limit / max(float(ev_gain), 1e-4), 1e-6)
    u = np.clip(1.0 - y_linear / limit, 0.0, 1.0)
    return np.maximum(1.0 - prof.shadow_desat_strength * (u * u), 0.0)


def forward(
    rgb_rec2020: np.ndarray,
    *,
    profile: str = 'natural_standard',
    ev: float = 0.0,
    return_hdr_rec2020: bool = False,
    output_space: str | None = None,
) -> np.ndarray:
    """Render scene-linear Rec.2020 through the clean-room HNCS-architecture pipeline."""
    from . import display_output
    prof = PROFILES[profile]
    lut = build_chroma_lut(profile)
    ev_gain = float(2.0 ** ev)
    out_space = display_output.normalize_space(output_space)
    is_edr = out_space in ('edr_2_5', 'edr_4_0')

    x_in = np.maximum(np.asarray(rgb_rec2020, dtype=np.float64), 0.0)
    x = x_in * ev_gain if ev != 0.0 else x_in

    ycc = x @ RGB_TO_YCBCR.T
    Y = ycc[..., 0]
    Cb = ycc[..., 1]
    Cr = ycc[..., 2]

    pos = Y > 1e-12
    inv_Y = np.where(pos, 1.0 / np.maximum(Y, 1e-12), 0.0)
    mcb, mcr = lut.lookup(Cb * inv_Y, Cr * inv_Y)
    w_low = low_luma_desat_weight(Y, prof, ev_gain=1.0)
    cb2 = np.where(pos, mcb * Y * w_low, 0.0)
    cr2 = np.where(pos, mcr * Y * w_low, 0.0)

    rec_sculpted = np.maximum(np.stack([
        Y + _OUT_CB[0] * cb2 + _OUT_CR[0] * cr2,
        Y + _OUT_CB[1] * cb2 + _OUT_CR[1] * cr2,
        Y + _OUT_CB[2] * cb2 + _OUT_CR[2] * cr2,
    ], axis=-1), 0.0)

    if return_hdr_rec2020 or is_edr:
        y_s = rec_sculpted @ REC2020_Y
        l_base = linear_to_lstar(np.minimum(y_s, 1.0))
        l_mid = float(linear_to_lstar(np.array(0.18)))
        l_hdr = np.clip(l_base + prof.mid_contrast * (l_base * (1.0 - l_base)) * np.tanh((l_base - l_mid) / 0.25), 0.0, 1.0)
        y_base = lstar_to_linear(l_hdr)
        excess = np.maximum(y_s - 1.0, 0.0)
        y_hdr = np.where(y_s <= 1.0, y_base, 1.0 + 5.0 * excess / (5.0 + excess))
        ratio = np.where(y_s > 1e-12, y_hdr / np.maximum(y_s, 1e-12), 0.0)
        rec_hdr = rec_sculpted * ratio[..., None]
        if return_hdr_rec2020:
            return rec_hdr.astype(np.float32)
        p3_lin = (rec_hdr @ sp.REC_TO_SCREEN) @ display_output.P3_FROM_SRGB.T
        return display_output.gamut_p3_edr(p3_lin, display_output.EDR_HEADROOM[out_space]).astype(np.float32)

    y_s = rec_sculpted @ REC2020_Y
    y_toned = _base_gradation_1d(y_s, prof)
    ratio = np.where(y_s > 1e-12, y_toned / np.maximum(y_s, 1e-12), 0.0)
    rec_luma = rec_sculpted * ratio[..., None]

    if prof.highlight_per_channel_mix > 0.0:
        rec_per_ch = _base_gradation_1d(rec_sculpted, prof)
        hi_w = np.clip((y_s - 0.50) / 1.10, 0.0, 1.0)
        hi_w = hi_w * hi_w * (3.0 - 2.0 * hi_w) * prof.highlight_per_channel_mix
        rec_out = rec_luma * (1.0 - hi_w[..., None]) + rec_per_ch * hi_w[..., None]
    else:
        rec_out = rec_luma

    srgb_lin = rec_out @ sp.REC_TO_SCREEN
    if out_space == 'display_p3':
        p3_lin = srgb_lin @ display_output.P3_FROM_SRGB.T
        return display_output.gamut_p3(p3_lin).astype(np.float32)
    return material._gamut(srgb_lin.reshape(-1, 3)).reshape(srgb_lin.shape).astype(np.float32)


def render(
    rgb_rec2020: np.ndarray,
    controls=None,
    *,
    profile: str = 'natural_standard',
    return_hdr_rec2020: bool = False,
    output_space: str | None = None,
) -> np.ndarray:
    """Film Computer Controls-compatible entry point for the clean-room Natural finish."""
    if controls is None:
        return forward(rgb_rec2020, profile=profile, return_hdr_rec2020=return_hdr_rec2020, output_space=output_space)
    bias = np.array([float(controls.warmth), float(controls.tint)], dtype=np.float64)
    x = np.maximum(np.asarray(rgb_rec2020, dtype=np.float64), 0.0)
    if np.any(bias != 0.0):
        x = x * np.exp2(material._NEUTRAL_BIAS @ bias)
    return forward(x, profile=profile, ev=float(controls.film_ev), return_hdr_rec2020=return_hdr_rec2020, output_space=output_space)


def build_hdr_gain_map(sdr_srgb_lin: np.ndarray, hdr_rec2020: np.ndarray) -> dict:
    """Compute ISO 21496-1 / UltraHDR log2 gain map metrics from paired SDR & HDR renders."""
    y_sdr = np.maximum(sdr_srgb_lin @ SRGB_Y, 1e-4)
    y_hdr = np.maximum(hdr_rec2020 @ REC2020_Y, 1e-4)
    gain_ev = np.maximum(np.log2((y_hdr + 0.015) / (y_sdr + 0.015)), 0.0)
    return {
        'gain_map_ev': gain_ev.astype(np.float32),
        'gain_max_ev': float(np.percentile(gain_ev, 99.9)),
        'gain_p99_ev': float(np.percentile(gain_ev, 99.0)),
        'hdr_pixels_pct': float(np.mean(y_hdr > 1.0) * 100.0),
        'peak_nits_ratio': float(np.percentile(y_hdr, 99.95)),
    }
