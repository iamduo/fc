"""Variance-calibrated, strictly chroma-only pre-film Bayer shadow noise cleanup.

Compiled directly from ``BayerChromaClean.hpp`` so Python/CLI and native
Mac/iPad/Android C++ (``native/iPad/Core/Input.cpp``) execute identical math.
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
SOURCES = ("BayerChromaClean.hpp", "bayer_chroma_clean.cpp")
SUPPORTED_STOCKS = frozenset(NEGATIVES.values())


def supports_stock(stock: str) -> bool:
    return stock in SUPPORTED_STOCKS


@lru_cache(maxsize=1)
def fingerprint() -> str:
    h = hashlib.sha256()
    for name in SOURCES:
        h.update((HERE / name).read_bytes())
    return h.hexdigest()


def model(base: str, enabled: bool) -> str:
    if not enabled:
        return base
    return hashlib.sha256((base + fingerprint() + "bayer-chroma-clean-v1").encode()).hexdigest()


@lru_cache(maxsize=1)
def _library():
    folder = HERE.parent / ".work" / "kernels"
    folder.mkdir(exist_ok=True, parents=True)
    path = folder / f"bayer-chroma-{fingerprint()[:20]}.dylib"
    if not path.exists():
        with tempfile.TemporaryDirectory(dir=folder) as temp:
            dest = Path(temp) / path.name
            subprocess.run(
                [
                    "clang++", "-std=c++17", "-O3", "-dynamiclib",
                    str(HERE / "bayer_chroma_clean.cpp"), "-o", str(dest),
                ],
                check=True,
            )
            os.replace(dest, path)
    lib = C.CDLL(str(path))
    vp, ip = C.c_void_p, C.c_int
    lib.fc_bayer_chroma_clean.argtypes = [vp, ip, ip, ip, vp, vp, vp, vp]
    lib.fc_bayer_chroma_clean.restype = ip
    return lib


def apply_raw_inplace(raw, *, use_daylight: bool) -> bool:
    """Clean high-ISO Bayer shadow chroma noise in-place on rawpy's unpacked mosaic
    BEFORE ``raw.postprocess()``. Leaves luminance wavelets and clipped highlights untouched.

    Returns True if cleanup was applied, False if skipped (non-Bayer or degenerate).
    """
    if getattr(raw, "num_colors", 0) != 3:
        return False
    pat = np.asarray(raw.raw_pattern)
    if pat.ndim != 2 or pat.shape != (2, 2):
        return False
    rv = raw.raw_image_visible
    if rv.ndim != 2 or rv.dtype != np.uint16 or not rv.flags["WRITEABLE"]:
        return False
    if rv.strides[1] != 2 or (rv.strides[0] % 2) != 0:
        return False
    raw_h, raw_w = int(rv.shape[0]), int(rv.shape[1])
    raw_stride = int(rv.strides[0] // 2)

    rc = raw.raw_colors_visible
    tile = np.ascontiguousarray(rc[:2, :2], dtype=np.uint8)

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
    sat = np.ascontiguousarray(sat, dtype=np.float32)

    if use_daylight:
        wb = np.asarray(raw.daylight_whitebalance[:3], dtype=np.float32)
    else:
        cw = np.asarray(raw.camera_whitebalance[:3], dtype=np.float32)
        wb = cw if float(cw[0]) > 1e-5 else np.asarray(raw.daylight_whitebalance[:3], dtype=np.float32)
    wb = np.ascontiguousarray(wb, dtype=np.float32)

    lib = _library()
    status = lib.fc_bayer_chroma_clean(
        rv.ctypes.data, raw_w, raw_h, raw_stride,
        tile.ctypes.data, bl.ctypes.data, sat.ctypes.data, wb.ctypes.data,
    )
    return status == 2
