"""Bayer RAW cleanup shared with the native Mac, iPad and Android decoder.

The v1 fingerprint belongs to historical negative stock revisions. The v2
sensor pass is selected independently by the input version in the recipe.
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
CURRENT_VERSION = 2
SUPPORTED_STOCKS = frozenset(NEGATIVES.values())


def mode_from_info(info: dict) -> int:
    """Input version of already decoded pixels, including pre-versioned files."""
    return info.get('raw_noise_version', int(bool(info.get('bayer_chroma_clean'))))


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
    build = hashlib.sha256(fingerprint().encode())
    for name in ("RawDenoise.hpp", "raw_denoise.cpp"):
        build.update((HERE / name).read_bytes())
    path = folder / f"raw-noise-{build.hexdigest()[:20]}.dylib"
    if not path.exists():
        with tempfile.TemporaryDirectory(dir=folder) as temp:
            dest = Path(temp) / path.name
            subprocess.run(
                [
                    "clang++", "-std=c++17", "-O3", "-dynamiclib",
                    str(HERE / "bayer_chroma_clean.cpp"), str(HERE / "raw_denoise.cpp"), "-o", str(dest),
                ],
                check=True,
            )
            os.replace(dest, path)
    lib = C.CDLL(str(path))
    vp, ip = C.c_void_p, C.c_int
    for fn in (lib.fc_bayer_chroma_clean, lib.fc_raw_denoise):
        fn.argtypes = [vp, ip, ip, ip, vp, vp, vp, vp]
        fn.restype = ip
    return lib


def apply_raw_inplace(raw, *, use_daylight: bool, version: int = 1, user_black=None) -> bool:
    """Run v1 chroma-only or v2 adaptive cleanup before demosaicing.

    Return False for unsupported sensors or unmeasurable noise.
    """
    if type(version) is not int or version not in (1, 2):
        raise ValueError("Unsupported RAW noise reduction version")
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

    if version == 2 and hasattr(raw, 'raw_color'):
        # rawpy infers raw_pattern from four rows. LibRaw can encode eight.
        # Check the full period in visible coordinates, without allocating
        # a sensor-sized colour-index array for a handful of samples.
        if raw_h < 8 or raw_w < 2:
            return False
        top, left = raw.sizes.top_margin, raw.sizes.left_margin
        rows = np.array([[raw.raw_color(top + y, left + x) for x in range(2)]
                         for y in range(8)], dtype=np.uint8)
        tile = rows[:2]
        if not np.all(rows.reshape(4, 2, 2) == tile):
            return False
    else:
        tile = np.ascontiguousarray(raw.raw_colors_visible[:2, :2], dtype=np.uint8)
    if tile.shape != (2, 2):
        return False

    bl = np.asarray(raw.black_level_per_channel, dtype=np.float32)
    if bl.size < 4:
        return False
    bl = np.ascontiguousarray(bl[:4], dtype=np.float32)
    if version == 2 and user_black is not None:
        bl = np.full(4, user_black, dtype=np.float32)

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
    fn = lib.fc_raw_denoise if version == 2 else lib.fc_bayer_chroma_clean
    status = fn(
        rv.ctypes.data, raw_w, raw_h, raw_stride,
        tile.ctypes.data, bl.ctypes.data, sat.ctypes.data, wb.ctypes.data,
    )
    if version == 2 and status == 0:
        raise RuntimeError("RAW noise reduction failed")
    return status == 2
