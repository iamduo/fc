"""Deterministic, zero-ML local color-line partial-clipping recovery for RAW inputs.

Compiled directly from ``PartialHighlight.hpp`` so Mac Python/CLI and iPad C++
(``native/iPad/Core/Input.cpp``) execute the exact same algorithm.
"""
from __future__ import annotations

import ctypes as C
from functools import lru_cache
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

import numpy as np

from .types import NEGATIVES

HERE = Path(__file__).resolve().parent
SOURCES = ("PartialHighlight.hpp", "partial_highlight.cpp")
HIGHLIGHT_RECOVERY_STOCKS = frozenset(NEGATIVES.values())


def supports_stock(stock: str) -> bool:
    return stock in HIGHLIGHT_RECOVERY_STOCKS


@lru_cache(maxsize=1)
def fingerprint() -> str:
    h = hashlib.sha256()
    for name in SOURCES:
        h.update((HERE / name).read_bytes())
    return h.hexdigest()


def model(base: str, enabled: bool) -> str:
    if not enabled:
        return base
    return hashlib.sha256((base + fingerprint() + "partial-highlight-v2").encode()).hexdigest()


@lru_cache(maxsize=1)
def _library():
    folder = HERE.parent / ".work" / "kernels"
    folder.mkdir(exist_ok=True, parents=True)
    path = folder / f"partial-highlight-{fingerprint()[:20]}.dylib"
    if not path.exists():
        with tempfile.TemporaryDirectory(dir=folder) as temp:
            dest = Path(temp) / path.name
            subprocess.run(
                [
                    "clang++", "-std=c++17", "-O3", "-dynamiclib",
                    str(HERE / "partial_highlight.cpp"), "-o", str(dest),
                ],
                check=True,
            )
            os.replace(dest, path)
    lib = C.CDLL(str(path))
    vp, ip = C.c_void_p, C.c_int
    lib.fc_partial_highlight_apply.argtypes = [
        vp, ip, ip, ip, ip, ip, vp, vp, vp, vp, vp, vp, vp, ip, vp, ip, ip
    ]
    lib.fc_partial_highlight_apply.restype = ip
    return lib


_REC2020_RGB = np.array([
    [0.627452, 0.329249, 0.043299],
    [0.069109, 0.919531, 0.011360],
    [0.016398, 0.088030, 0.895572],
], dtype=np.float64)


def apply_raw_inplace(raw, rgb_float: np.ndarray, *, use_daylight: bool, bradford_mat: np.ndarray | None = None) -> bool:
    """Apply deterministic partial-clipping color-line recovery in-place to a
    display-oriented float32 Rec.2020 buffer (in [0, 1] before exposure gain or curve).

    Returns True if any clipped tiles were processed, False if skipped or unclipped.
    """
    if getattr(raw, "num_colors", 0) != 3:
        return False
    rv = raw.raw_image_visible
    if rv.ndim != 2 or rv.dtype != np.uint16:
        return False
    pat = np.asarray(raw.raw_pattern)
    if pat.ndim != 2:
        return False
    pat_h, pat_w = int(pat.shape[0]), int(pat.shape[1])
    if not (2 <= pat_h <= 6 and 2 <= pat_w <= 6):
        return False
    rc = raw.raw_colors_visible
    tile = np.ascontiguousarray(rc[:pat_h, :pat_w], dtype=np.uint8)

    raw_h, raw_w = int(rv.shape[0]), int(rv.shape[1])
    # raw_image_visible can be a strided slice of raw_image
    if rv.strides[1] != 2 or (rv.strides[0] % 2) != 0:
        rv = np.ascontiguousarray(rv, dtype=np.uint16)
    raw_stride = int(rv.strides[0] // 2)

    bl = np.asarray(raw.black_level_per_channel, dtype=np.float32)
    if bl.size < 4:
        return False
    bl = np.ascontiguousarray(bl[:4], dtype=np.float32)
    wl_val = float(raw.white_level)
    wl = np.full(4, wl_val, dtype=np.float32)
    ch_wl = raw.camera_white_level_per_channel
    if ch_wl is not None and len(ch_wl) >= 4:
        sat = np.asarray(ch_wl[:4], dtype=np.float32)
        sat = np.where((sat > bl) & (sat < wl), sat, wl).astype(np.float32)
    else:
        sat = wl.copy()

    if bradford_mat is not None:
        cm = np.ascontiguousarray(
            np.linalg.solve(_REC2020_RGB, np.asarray(bradford_mat, dtype=np.float64)),
            dtype=np.float32,
        )
    else:
        cm = np.ascontiguousarray(np.asarray(raw.color_matrix[:3, :3], dtype=np.float32))
    cxyz = np.ascontiguousarray(np.asarray(raw.rgb_xyz_matrix[:3, :3], dtype=np.float32))
    if use_daylight:
        wb = np.asarray(raw.daylight_whitebalance[:3], dtype=np.float32)
    else:
        cw = np.asarray(raw.camera_whitebalance[:3], dtype=np.float32)
        wb = cw if float(cw[0]) > 1e-5 else np.asarray(raw.daylight_whitebalance[:3], dtype=np.float32)
    wb = np.ascontiguousarray(wb, dtype=np.float32)

    flip = int(raw.sizes.flip)
    disp_h, disp_w = int(rgb_float.shape[0]), int(rgb_float.shape[1])
    if not rgb_float.flags["C_CONTIGUOUS"] or rgb_float.dtype != np.float32:
        raise ValueError("rgb_float must be a C-contiguous float32 array")

    lib = _library()
    status = lib.fc_partial_highlight_apply(
        rv.ctypes.data, raw_w, raw_h, raw_stride,
        pat_w, pat_h, tile.ctypes.data,
        bl.ctypes.data, wl.ctypes.data, sat.ctypes.data,
        cm.ctypes.data, cxyz.ctypes.data, wb.ctypes.data,
        flip, rgb_float.ctypes.data, disp_w, disp_h,
    )
    return status == 2
