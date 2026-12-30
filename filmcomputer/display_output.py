"""Opt-in Display P3 Wide-Gamut and True Optical Lightbox EDR / Rec.2100 PQ HDR output.

Kept strictly separate from frozen core modules (material.py, slide_view.py,
spectra.py, optics.py, fast.py) so all existing sRGB SDR stock revisions and
legacy .film.json recipes remain 100% bit-identical.
"""
from __future__ import annotations

from dataclasses import replace
from functools import lru_cache
import hashlib
import math
from pathlib import Path

import numpy as np
from scipy.optimize import brentq

from . import material, spectra as sp

OUTPUT_SPACES = ("display_p3", "edr_2_5", "edr_4_0")
SPACE_TO_INT = {None: 0, "srgb": 0, "display_p3": 1, "edr_2_5": 2, "edr_4_0": 3}
EDR_HEADROOM = {"edr_2_5": 2.5, "edr_4_0": 4.0}
SDR_REF_NITS = 203.0

# Display P3 (D65 white exact match to SRGB_TO_XYZ -> 0.0000 neutral gray drift)
P3_TO_XYZ = np.array([
    [0.4865709486482162, 0.26566769316909306, 0.1982172852343625],
    [0.2289745640697488, 0.6917385218365064, 0.079286914093745],
    [0.0, 0.04511338185890264, 1.043944368900976],
], dtype=float)
XYZ_TO_P3 = np.linalg.inv(P3_TO_XYZ)
P3_FROM_SRGB = XYZ_TO_P3 @ sp.SRGB_TO_XYZ
P3_Y = P3_TO_XYZ[1].copy()

# Linear Display P3 -> Linear Rec.2020 (for SMPTE ST 2084 Rec.2100 PQ encoding)
REC2020_FROM_P3 = np.linalg.inv(sp.RGB_TO_XYZ) @ P3_TO_XYZ

# SMPTE ST 2084 PQ constants (peak 10,000 nits)
_PQ_M1 = 2610.0 / 16384.0
_PQ_M2 = 2523.0 / 4096.0 * 128.0
_PQ_C1 = 3424.0 / 4096.0
_PQ_C2 = 2413.0 / 4096.0 * 32.0
_PQ_C3 = 2392.0 / 4096.0 * 32.0


@lru_cache(maxsize=1)
def implementation() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def normalize_space(value: str | None) -> str | None:
    if value is None or value == "" or value == "srgb":
        return None
    if value not in OUTPUT_SPACES:
        raise ValueError(f"Unknown output color space {value!r}")
    return value


def model(base: str, output_space: str | None) -> str:
    space = normalize_space(output_space)
    if space is None:
        return base
    return hashlib.sha256((base + implementation() + f"output-space-{space}-v1").encode()).hexdigest()


def gamut_p3(rgb: np.ndarray) -> np.ndarray:
    """Continuous luminance-preserving Display P3 gamut shoulder (matches material._gamut)."""
    arr = np.asarray(rgb, dtype=float)
    shape = arr.shape
    flat = arr.reshape(-1, 3)
    y = np.clip(flat @ P3_Y, 0.0, 1.0)
    chroma = flat - y[:, None]
    edge = np.maximum(
        chroma.max(axis=1) / np.maximum(1.0 - y, 1e-12),
        -chroma.min(axis=1) / np.maximum(y, 1e-12),
    )
    excess = np.maximum(edge - 0.85, 0.0)
    scale = 1.0 - excess ** 2 / np.maximum((0.15 + excess) * edge, 1e-24)
    return np.clip(y[:, None] + chroma * scale[:, None], 0.0, 1.0).reshape(shape)


def gamut_p3_edr(rgb: np.ndarray, headroom: float) -> np.ndarray:
    """Preserve unclipped EDR highlight headroom [0, headroom] while gently pulling negative P3 chroma."""
    arr = np.asarray(rgb, dtype=float)
    shape = arr.shape
    flat = arr.reshape(-1, 3)
    y = np.maximum(flat @ P3_Y, 0.0)
    low = flat.min(axis=1)
    neg = low < 0.0
    if np.any(neg):
        yn = y[neg]
        scale = yn / np.maximum(yn - low[neg], 1e-12)
        flat = flat.copy()
        flat[neg] = yn[:, None] + (flat[neg] - yn[:, None]) * scale[:, None]
    return np.clip(flat, 0.0, float(headroom)).reshape(shape)


def encode_pq_st2084(linear_p3: np.ndarray, sdr_nits: float = SDR_REF_NITS) -> np.ndarray:
    """Encode unclipped linear Display P3 (1.0 = sdr_nits) to Rec.2100 ST 2084 PQ [0, 1]."""
    rec2020 = np.maximum(np.asarray(linear_p3, dtype=float) @ REC2020_FROM_P3.T, 0.0)
    nits = np.clip(rec2020 * float(sdr_nits) / 10000.0, 0.0, 1.0)
    lm = np.power(nits, _PQ_M1)
    return np.power((_PQ_C1 + _PQ_C2 * lm) / (1.0 + _PQ_C3 * lm), _PQ_M2)


def solve_edr_slide_offset(process: material.Process, headroom: float, lightbox_view_p3: np.ndarray) -> float:
    """Solve scalar log10 exposure offset so exact 18% gray transmits Y_P3 == 0.1800 under headroom*lightbox."""
    if process.paper is not None:
        return 0.0

    def mid_y(delta: float) -> float:
        h = process.offsets + delta
        d = process.film.develop(h[None, :])
        rgb = material._transmit(d, process.film.dye, lightbox_view_p3)[0]
        return float(rgb @ P3_Y) - material._MID

    lo, hi = -2.0, 2.0
    v_lo, v_hi = mid_y(lo), mid_y(hi)
    if v_lo * v_hi > 0.0:
        return 0.0
    return float(brentq(mid_y, lo, hi, xtol=1e-12, rtol=1e-12))


def for_output_space(process: material.Process, output_space: str | None, *, lightbox: bool = False) -> tuple[material.Process, float]:
    """Return ``(adapted_process, headroom)`` in Display P3 (SDR or Optical EDR Lightbox)."""
    space = normalize_space(output_space)
    if space is None:
        return process, 1.0
    view_p3 = process.view @ P3_FROM_SRGB.T
    if space == "display_p3":
        return replace(process, view=view_p3), 1.0
    headroom = EDR_HEADROOM[space]
    if process.paper is not None:
        # Reflective prints have 1.0 paper white ceiling; preserve full P3 gamut cleanly in PQ container.
        return replace(process, view=view_p3), 1.0
    # Slide transparency on Hx D50 clear-film lightbox anchored at exact 0.18 mid-gray (true E-6 density!)
    edr_view = view_p3 * headroom
    delta = solve_edr_slide_offset(process, headroom, edr_view)
    return replace(process, view=edr_view, offsets=process.offsets + delta), headroom
