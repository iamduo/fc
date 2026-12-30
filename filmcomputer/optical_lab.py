"""Opt-in Optical Lab physics: Decoupled Chemical Acutance, Classic MF Glass,
Zone System Push/Pull Chemistry, and Scene Light Spectral Priors.

Kept strictly separate from frozen core modules (material.py, optics.py,
spectra.py, fast.py, fast_kernel.cpp, papers.py, balance.py, stocks.py,
emulsions.py, review.py, grain_v2.py, grain_sampling.py) so all 75 prior
stock revisions and legacy .film.json recipes retain 100% bit-identical
hashes and replay when all options remain at their off/default values.
"""
from __future__ import annotations

from dataclasses import dataclass, replace
from functools import lru_cache
import hashlib
import math
from pathlib import Path

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import gaussian_filter
from scipy.optimize import least_squares
from scipy.spatial import ConvexHull

from . import catalog, material, negative_fidelity, optics, spectra as sp

HERE = Path(__file__).resolve().parent
_LOG2 = math.log10(2.0)

# Option wire values (None / default omitted from recipes for legacy replay)
GLASS_MODES = ("subtle", "vintage")
DEV_MODES = ("pull_1", "push_1", "push_2")
SCENE_LIGHTS = ("tungsten", "fluorescent", "warm_led", "sodium")

GLASS_TO_INT = {None: 0, "off": 0, "subtle": 1, "vintage": 2}
DEV_TO_INT = {None: 0, "normal": 0, "pull_1": -1, "push_1": 1, "push_2": 2}
LIGHT_TO_INT = {None: 0, "daylight": 0, "tungsten": 1, "fluorescent": 2, "warm_led": 3, "sodium": 4}

# MF2A — Decoupled Chemical Acutance parameters (band-limited density-space tanh DoG)
ACUTANCE_INNER_UM = 4.0
ACUTANCE_OUTER_UM = 36.0
ACUTANCE_K_NEG = (0.188, 0.201, 0.151)
ACUTANCE_KNEE_NEG = 0.08
ACUTANCE_K_REV = (0.175, 0.175, 0.155)
ACUTANCE_KNEE_REV = 0.22

# MF2B — Pre-emulsion linear-light Classic MF Glass parameters
GLASS_PARAMS = {
    "subtle": (0.012, 0.022),   # (veiling_glare_frac, spherical_bloom_frac)
    "vintage": (0.025, 0.045),  # classic single-coated Planar/Tessar strength
}
GLASS_VG_SIGMA_FRAC = 0.05      # 5.0% of full frame width
GLASS_SB_SIGMA_FRAC = 0.0035    # 0.35% of full frame width

# MF4A + T2.2 — Development chemistry parameters (exact MF4A Pull + Kodak E-4040 Push ratios)
DEV_SPECS = {
    "pull_1": {
        "code": -1,
        "neg_gamma": (0.78, 0.78, 0.78),
        "pos_gamma": (0.78, 0.78, 0.78),
        "ev_shift": 1.0,
        "sh_cross": (0.0, 0.0, 0.0),
        "grain_um_scale": 1.0,
        "grain_rms_scale": 1.0,
        "grain_corr_delta": 0.0,
    },
    "push_1": {
        "code": 1,
        "neg_gamma": (1.21, 1.19, 1.24),
        "pos_gamma": (1.18, 1.18, 1.21),
        "ev_shift": -0.35,
        "sh_cross": (0.0, 0.024, -0.014),
        "grain_um_scale": 1.143,
        "grain_rms_scale": 1.113,
        "grain_corr_delta": 0.04,
    },
    "push_2": {
        "code": 2,
        "neg_gamma": (1.36, 1.33, 1.40),
        "pos_gamma": (1.34, 1.34, 1.39),
        "ev_shift": -0.70,
        "sh_cross": (0.0, 0.048, -0.028),
        "grain_um_scale": 1.310,
        "grain_rms_scale": 1.208,
        "grain_corr_delta": 0.08,
    },
}

# Standard CIE 81-band illuminant SPDs (380-780 nm, 5 nm step, normalized to unit CIE Y).
# Embedded directly so runtime has zero external dependency on colour-science.
_CIE_LED_B3 = np.array([
    0.0, 0.0, 3.415e-05, 6.83e-05, 0.00017075, 0.00037565, 0.00085376, 0.00191242,
    0.00409804, 0.00809362, 0.01447973, 0.02448577, 0.04135602, 0.06044603, 0.06444162, 0.04979114,
    0.0338088, 0.02571518, 0.02055848, 0.0174508, 0.01765571, 0.01987548, 0.02311975, 0.02691044,
    0.03053037, 0.0335356, 0.03592612, 0.03777023, 0.039307, 0.04074131, 0.04224392, 0.04381484,
    0.04545405, 0.04709327, 0.04869833, 0.05013264, 0.05149866, 0.05265977, 0.05368427, 0.05453803,
    0.05525519, 0.05590404, 0.056348, 0.05651875, 0.056348, 0.05573329, 0.05464048, 0.05306957,
    0.05108885, 0.04873248, 0.04603461, 0.04309768, 0.03999, 0.03681403, 0.03363805, 0.03049622,
    0.02745684, 0.02458822, 0.02192449, 0.01943152, 0.01714345, 0.01509443, 0.01325032, 0.01157695,
    0.01007434, 0.00874248, 0.00758137, 0.00655686, 0.0056348, 0.00488349, 0.00420049, 0.00361993,
    0.00310768, 0.00266372, 0.00232222, 0.00198072, 0.00170752, 0.00146846, 0.00126356, 0.00109281,
    0.00095621,
], dtype=float)

_CIE_FL11 = np.array([
    0.00310757, 0.0021514, 0.00157086, 0.00126352, 0.00440524, 0.04330114, 0.00542972, 0.0061127,
    0.00840069, 0.01137167, 0.01533297, 0.11590226, 0.04142294, 0.02373367, 0.02455325, 0.0243142,
    0.02294824, 0.02093344, 0.01864544, 0.01635745, 0.01932843, 0.04879916, 0.05108715, 0.0306318,
    0.01611841, 0.00795676, 0.00501993, 0.00375641, 0.00303928, 0.00283438, 0.0040296, 0.01673309,
    0.13519654, 0.24874251, 0.11136042, 0.02568017, 0.00966421, 0.00669324, 0.00570291, 0.01512808,
    0.03852026, 0.05040417, 0.04347189, 0.03326129, 0.02503134, 0.03319299, 0.18874243, 0.14540714,
    0.0450086, 0.0449403, 0.04186688, 0.01745022, 0.00706888, 0.0079909, 0.0122254, 0.0102789,
    0.00846899, 0.00730792, 0.00525897, 0.00454184, 0.00498578, 0.00662494, 0.00682983, 0.0040979,
    0.00461014, 0.01400116, 0.01905523, 0.00857144, 0.0019465, 0.00092203, 0.00078543, 0.00071713,
    0.00081958, 0.00081958, 0.00068298, 0.00081958, 0.00109277, 0.00088788, 0.00054639, 0.00040979,
    0.00030734,
], dtype=float)

_CIE_HP1 = np.array([
    0.00129766, 0.00150255, 0.00170745, 0.00184404, 0.00211724, 0.00293681, 0.00259532, 0.00286851,
    0.0032783, 0.00354466, 0.00402275, 0.00504722, 0.00538871, 0.00388615, 0.0088036, 0.00456913,
    0.00293681, 0.01419231, 0.0088719, 0.00456913, 0.00095617, 0.00102447, 0.00218553, 0.01241656,
    0.03841075, 0.00198064, 0.00143426, 0.00914509, 0.00143426, 0.00136596, 0.00150255, 0.00157085,
    0.00177575, 0.00348319, 0.00777913, 0.01057252, 0.01419231, 0.03800096, 0.17349719, 0.03834245,
    0.07634341, 0.20351412, 0.09735868, 0.22868874, 0.12935625, 0.08044128, 0.05458369, 0.07382322,
    0.03199757, 0.02606248, 0.02217633, 0.01937612, 0.01732718, 0.01569486, 0.01391911, 0.01350933,
    0.01214337, 0.01146039, 0.01309954, 0.01227996, 0.00934998, 0.00682296, 0.0055936, 0.00518381,
    0.00477402, 0.00463743, 0.00443253, 0.00436424, 0.00415934, 0.00409105, 0.00395445, 0.00395445,
    0.00395445, 0.00395445, 0.00436424, 0.00409105, 0.00381785, 0.02183484, 0.01903463, 0.00402275,
    0.00456913,
], dtype=float)


@lru_cache(maxsize=1)
def implementation() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def normalize_glass(value: str | None) -> str | None:
    if value is None or value == "" or value == "off":
        return None
    if value not in GLASS_MODES:
        raise ValueError(f"Unknown lens glass mode {value!r}")
    return value


def normalize_dev(value: str | None) -> str | None:
    if value is None or value == "" or value == "normal":
        return None
    if value not in DEV_MODES:
        raise ValueError(f"Unknown development process {value!r}")
    return value


def normalize_light(value: str | None) -> str | None:
    if value is None or value == "" or value == "daylight":
        return None
    if value not in SCENE_LIGHTS:
        raise ValueError(f"Unknown scene light prior {value!r}")
    return value


def is_active(
    *,
    chemical_acutance: bool = False,
    lens_glass: str | None = None,
    dev_process: str | None = None,
    scene_light: str | None = None,
) -> bool:
    return bool(
        chemical_acutance
        or normalize_glass(lens_glass) is not None
        or normalize_dev(dev_process) is not None
        or normalize_light(scene_light) is not None
    )


def model(
    base: str,
    *,
    chemical_acutance: bool = False,
    lens_glass: str | None = None,
    dev_process: str | None = None,
    scene_light: str | None = None,
) -> str:
    """Fold active opt-in Optical Lab switches into renderer_sha256.

    When all four switches are at their off/default values, returns ``base``
    unchanged so every legacy recipe keeps its exact prior hash.
    """
    glass = normalize_glass(lens_glass)
    dev = normalize_dev(dev_process)
    light = normalize_light(scene_light)
    if not (chemical_acutance or glass or dev or light):
        return base
    tag = implementation()
    out = base
    if chemical_acutance:
        out = hashlib.sha256((out + tag + "chemical-acutance-v1").encode()).hexdigest()
    if glass:
        out = hashlib.sha256((out + tag + f"lens-glass-{glass}-v1").encode()).hexdigest()
    if dev:
        out = hashlib.sha256((out + tag + f"dev-process-{dev}-v1").encode()).hexdigest()
    if light:
        out = hashlib.sha256((out + tag + f"scene-light-{light}-v1").encode()).hexdigest()
    return out


# ---------------------------------------------------------------------------
# T1.1 — Illuminant-Conditioned 81-Band Max-Entropy Reconstruction
# ---------------------------------------------------------------------------

def illuminant_spd(code: str) -> np.ndarray:
    """Return 81-band SPD on spectra.WAVELENGTH (380-780 nm, 5 nm), unit CIE Y."""
    cmf, d55, _ = sp._cie()
    if code == "daylight":
        power = d55.copy()
    elif code == "tungsten":
        wl = sp.WAVELENGTH
        power = (550.0 / wl) ** 5 / np.expm1(1.438776877e7 / (3200.0 * wl))
    elif code == "fluorescent":
        power = _CIE_FL11.copy()
    elif code == "warm_led":
        power = _CIE_LED_B3.copy()
    elif code == "sodium":
        power = _CIE_HP1.copy()
    else:
        raise ValueError(f"Unknown scene light prior {code!r}")
    y = float(power @ cmf[:, 1])
    return power / max(y, 1e-30)


def _solve_entropy_backtracking(q: np.ndarray, target: np.ndarray, prior: np.ndarray) -> np.ndarray:
    uv = q[:, :2]
    xy = target[:, :2]
    dual = np.zeros_like(xy)
    powers = np.column_stack((uv[:, 0] ** 2, uv[:, 1] ** 2, uv[:, 0] * uv[:, 1]))
    result = np.empty((len(target), len(prior)), dtype=float)
    remaining = np.arange(len(target))

    def obj_and_mass(x: np.ndarray, goal: np.ndarray):
        logits = x @ uv.T
        peak = logits.max(axis=1)
        w = np.exp(logits - peak[:, None]) * prior
        total = w.sum(axis=1)
        return np.log(total) + peak - np.sum(x * goal, axis=1), w / total[:, None]

    for _ in range(150):
        x, goal = dual[remaining], xy[remaining]
        before, mass = obj_and_mass(x, goal)
        mean = mass @ uv
        err = goal - mean
        done = np.max(np.abs(err), axis=1) < 1e-11
        result[remaining[done]] = mass[done]
        remaining = remaining[~done]
        if not remaining.size:
            return result
        a, b, c = (mass @ powers).T
        a -= mean[:, 0] ** 2
        b -= mean[:, 1] ** 2
        c -= mean[:, 0] * mean[:, 1]
        delta = np.column_stack((b * err[:, 0] - c * err[:, 1], a * err[:, 1] - c * err[:, 0]))
        delta /= np.maximum(a * b - c * c, 1e-28)[:, None]
        delta = delta[~done]
        delta /= np.maximum(1.0, np.abs(delta).max(axis=1, keepdims=True) / 5.0)
        moving = remaining.copy()
        bound = before[~done]
        for _ in range(45):
            test = dual[moving] + delta
            after, _ = obj_and_mass(test, xy[moving])
            keep = after <= bound + 1e-13
            dual[moving[keep]] = test[keep]
            if keep.all():
                break
            moving, bound, delta = moving[~keep], bound[~keep], delta[~keep] * 0.5

    raise RuntimeError(f"Scene light spectral solver did not converge ({len(remaining)} nodes)")


def _inset_infeasible_nodes(rgb: np.ndarray, q: np.ndarray, margin: float = 0.99) -> np.ndarray:
    hull = ConvexHull(q[:, :2]).equations
    A, b = hull[:, :2], hull[:, 2]
    center = np.array([1.0 / 3.0, 1.0 / 3.0])
    out = rgb.copy()
    outside = (out[:, :2] @ A.T + b).max(axis=1) > -1e-9
    c_val = center @ A.T + b
    for idx in np.flatnonzero(outside):
        d = out[idx, :2] - center
        denom = d @ A.T
        pos = denom > 1e-15
        t_max = float(np.min(-c_val[pos] / denom[pos]))
        t = min(margin, margin * t_max)
        out[idx] = center[0] + t * (out[idx] - center[0])
    return out


@lru_cache(maxsize=8)
def illuminant_mesh(code: str) -> tuple[np.ndarray, np.ndarray]:
    """Return ``(mesh_38x38x81, spd_81)`` where ``mesh[i, j]`` holds reflectance
    reconstruction weights ``R(lambda)`` for Rec.2020 chromaticity node ``(i, j)``.
    """
    spd = illuminant_spd(code)
    obs = sp.observer(spd, sp.RGB_TO_XYZ)
    sums = obs.sum(axis=1)
    active = sums > 1e-12
    q_act = obs[active] / sums[active, None]
    prior = sums[active]

    n = sp.N
    i, j = np.indices((n + 2, n + 2)).reshape(2, -1)
    inside = i + j <= n + 1
    i, j = i[inside], j[inside]
    rgb = np.column_stack((i, j, n - i - j)) / float(n)
    rgb = np.clip(rgb, 1e-4, 1.0)
    rgb /= rgb.sum(axis=1, keepdims=True)
    rgb_safe = _inset_infeasible_nodes(rgb, q_act, margin=0.99)

    mass = _solve_entropy_backtracking(q_act, rgb_safe, prior)
    basis_act = mass / prior[None, :]
    basis = np.zeros((len(i), len(spd)), dtype=float)
    basis[:, active] = basis_act
    mesh = np.zeros((n + 2, n + 2, len(spd)), dtype=float)
    mesh[i, j] = basis
    return mesh, spd


def exposure_table_for_light(
    sensitivity: np.ndarray,
    scene_light: str,
    filter_transmission: np.ndarray | None = None,
) -> np.ndarray:
    """Build (38, 38, 3) exposure LUT under illuminant ``scene_light`` (neutral-invariant)."""
    mesh, spd = illuminant_mesh(scene_light)
    sens = np.asarray(sensitivity, dtype=float)
    filt = np.asarray(filter_transmission, dtype=float)[:, None] if filter_transmission is not None else 1.0
    # Neutral reflectance R(lambda) == 1 under illuminant L produces film exposure [1, 1, 1]
    denom = (spd[:, None] * filt * sens).sum(axis=0)
    return (mesh @ (spd[:, None] * filt * sens)) / np.maximum(denom, 1e-30)


# ---------------------------------------------------------------------------
# MF2B — Pre-Emulsion Linear-Light Classic MF Glass
# ---------------------------------------------------------------------------

def apply_mf_glass_linear(
    rgb: np.ndarray,
    glass_mode: str | None,
    *,
    full_width_px: float | None = None,
    vg_field: np.ndarray | None = None,
) -> np.ndarray:
    """Energy-conserving pre-emulsion linear Rec.2020 veiling glare + spherical bloom."""
    mode = normalize_glass(glass_mode)
    if mode is None:
        return np.asarray(rgb, dtype=np.float32)
    vg_frac, sb_frac = GLASS_PARAMS[mode]
    h, w = rgb.shape[:2]
    ref_w = float(w if full_width_px is None else full_width_px)
    sb_sigma = GLASS_SB_SIGMA_FRAC * ref_w
    vg_sigma = GLASS_VG_SIGMA_FRAC * ref_w
    keep = 1.0 - vg_frac - sb_frac
    out = np.empty((h, w, 3), dtype=np.float32)
    sb = np.empty((h, w), dtype=np.float32)
    vg = np.empty((h, w), dtype=np.float32)
    for c in range(3):
        ch = np.maximum(np.asarray(rgb[:, :, c], dtype=np.float32), 0.0)
        optics._blur(ch, sb_sigma, sb)
        if vg_field is not None:
            vg_ch = vg_field[:, :, c]
        else:
            optics._blur(ch, vg_sigma, vg)
            vg_ch = vg
        out[:, :, c] = keep * ch + sb_frac * sb + vg_frac * vg_ch
    return out


# ---------------------------------------------------------------------------
# MF2A — Decoupled Chemical Acutance (Band-Limited Density-Space tanh DoG)
# ---------------------------------------------------------------------------

def apply_chemical_acutance_inplace(
    field: np.ndarray,
    pitch_um: float,
    amount: float,
    is_paper: bool,
) -> None:
    """Band-limited Eberhard/Mackie developer exhaustion in film density space."""
    if amount <= 0.0:
        return
    k_vec = ACUTANCE_K_NEG if is_paper else ACUTANCE_K_REV
    knee = ACUTANCE_KNEE_NEG if is_paper else ACUTANCE_KNEE_REV
    s_in = ACUTANCE_INNER_UM / max(pitch_um, 1e-6)
    s_out = ACUTANCE_OUTER_UM / max(pitch_um, 1e-6)
    h, w = field.shape[:2]
    inner_buf = np.empty((h, w), dtype=np.float32)
    outer_buf = np.empty((h, w), dtype=np.float32)
    for c in range(3):
        x = field[:, :, c]
        if s_in > 0.05:
            optics._blur(x, s_in, inner_buf)
        else:
            inner_buf[:] = x
        optics._blur(x, s_out, outer_buf)
        shift = inner_buf - outer_buf
        x += float(k_vec[c] * amount) * knee * np.tanh(shift / knee)


# ---------------------------------------------------------------------------
# MF4A + T2.2 — Zone System Pull (-1) & Push (+1, +2) Chemistry
# ---------------------------------------------------------------------------

def transform_film_layer(
    film: material.Layer,
    offsets: np.ndarray,
    dev_process: str | None,
    is_paper: bool,
) -> tuple[material.Layer, np.ndarray]:
    """Return ``(transformed_layer, transformed_offsets)`` matching Material.hpp."""
    mode = normalize_dev(dev_process)
    if mode is None:
        return film, np.asarray(offsets, dtype=float)
    spec = DEV_SPECS[mode]
    off = np.asarray(offsets, dtype=float)
    x_base = np.linspace(film.lo, film.hi, 1001)
    x = np.unique(np.concatenate([x_base, np.clip(off, film.lo, film.hi)]))
    d_orig = film.develop(np.repeat(x[:, None], 3, axis=1))
    if is_paper:
        g = np.asarray(spec["neg_gamma"], dtype=float)
        sh_x = np.asarray(spec["sh_cross"], dtype=float)
        ev_shift = float(spec["ev_shift"])
        if mode == "pull_1":
            d_new = np.maximum(d_orig * g[None, :], 0.0)
        else:
            d_min = film.develop(np.full((1, 3), film.lo))[0]
            # Smooth toe weight peaking in deep shadows (below -1 EV)
            w_sh = 1.0 / (1.0 + np.exp(np.clip((x[:, None] - (off[None, :] - 0.30)) / 0.15, -40.0, 40.0)))
            d_new = np.maximum(
                d_min[None, :] + g[None, :] * np.maximum(d_orig - d_min[None, :], 0.0) + sh_x[None, :] * w_sh,
                0.0,
            )
        new_offsets = off + ev_shift * _LOG2
        return material._layer(film.sensitivity, film.dye, film.base, x, d_new, False), new_offsets
    else:
        g = np.asarray(spec["pos_gamma"], dtype=float)
        d_mid = film.develop(off[None, :])[0]
        d_new = np.maximum(d_mid[None, :] + g[None, :] * (d_orig - d_mid[None, :]), 0.0)
        return material._layer(film.sensitivity, film.dye, film.base, x, d_new, True), off.copy()


def transform_optic(optic: optics.Optics, dev_process: str | None) -> optics.Optics:
    mode = normalize_dev(dev_process)
    if mode is None:
        return optic
    spec = DEV_SPECS[mode]
    if spec["grain_um_scale"] == 1.0 and spec["grain_rms_scale"] == 1.0 and spec["grain_corr_delta"] == 0.0:
        return optic
    return replace(
        optic,
        grain_um=float(optic.grain_um * spec["grain_um_scale"]),
        concentration_rms=float(optic.concentration_rms * spec["grain_rms_scale"]),
        correlation=float(min(0.92, optic.correlation + spec["grain_corr_delta"])),
    )


def retime_negative_process(
    proc: material.Process,
    film_new: material.Layer,
    offsets_new: np.ndarray,
    *,
    asymmetric_dir: bool = False,
    dir_k: np.ndarray | None = None,
) -> material.Process:
    """Re-solve tungsten enlarger filtration for pulled/pushed negative so 18% gray = 0.1800."""
    if proc.paper is None:
        return replace(proc, film=film_new, offsets=offsets_new)
    wl = sp.WAVELENGTH
    source = (550.0 / wl) ** 5 / np.expm1(1.438776877e7 / (3200.0 * wl))
    source /= source.sum()
    basis = np.stack([sp.gauss(656, 47), sp.gauss(547, 43), sp.gauss(445, 42)], axis=1)
    basis /= basis.sum(axis=1, keepdims=True)
    light_base = (source * (10.0 ** (-film_new.base)))[:, None] * proc.paper.sensitivity

    def see(pe: np.ndarray) -> np.ndarray:
        return material._transmit(proc.paper.develop(pe[None, :]), proc.paper.dye, proc.view)[0]

    grey = material._solve(lambda pe: see(pe) - material._MID)
    central = film_new.develop(offsets_new[None, :])[0]
    central_t = 10.0 ** (-central @ film_new.dye)

    def expose(b: np.ndarray) -> np.ndarray:
        return np.log10(np.maximum((central_t * (10.0 ** (basis @ b))) @ light_base, 1e-30))

    adj = least_squares(lambda b: expose(b) - grey, np.zeros(3), gtol=1e-12)
    lamp = light_base * (10.0 ** (basis @ adj.x))[:, None]

    def view_at(dv: np.ndarray) -> np.ndarray:
        return np.log2(np.maximum(see(expose(adj.x + dv)), 1e-30))

    tangent = np.column_stack([(view_at(v) - view_at(-v)) / 0.002 for v in 0.001 * np.eye(3)])
    filters_mat = basis @ np.linalg.solve(tangent, material._BIAS)
    return replace(proc, film=film_new, offsets=offsets_new, lamp=lamp, filters=filters_mat)


def margin(pitch_um: float, *, chemical_acutance: bool, diffusion: float, lens_glass: str | None, full_width_px: int) -> int:
    """Extra spatial padding needed by active Optical Lab options on native crops."""
    pad = 0
    if chemical_acutance and diffusion > 0.0:
        pad += max(1, math.ceil(4.0 * (ACUTANCE_OUTER_UM / max(pitch_um, 1e-6)) + 4.0))
        pad += max(1, math.ceil(4.0 * (ACUTANCE_INNER_UM / max(pitch_um, 1e-6)) + 4.0))
    if normalize_glass(lens_glass) is not None:
        sb_sig = GLASS_SB_SIGMA_FRAC * float(full_width_px)
        pad += max(1, math.ceil(4.0 * sb_sig + 4.0))
    return pad
