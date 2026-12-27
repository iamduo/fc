"""Compiled Accelerate + GCD + zlib fast path for LUTs, Lab Tech, CPU export, and image I/O."""
from __future__ import annotations

import ctypes as C
import hashlib
import os
from pathlib import Path
import subprocess
import sys
from threading import Lock

import numpy as np

_HERE = Path(__file__).parent
_ROOT = _HERE.parent
_SRC = _HERE / "fast_ops.cpp"
_lock = Lock()
_lib = None
_tried = False

_P, _I, _F, _D = C.c_void_p, C.c_int, C.c_float, C.c_double


def _bind(path: Path):
    lib = C.CDLL(str(path))
    lib.fc_build_trans_factor.argtypes = [_P, _P, _I, _I, _P, _P]
    lib.fc_build_trans_factor.restype = None
    lib.fc_build_spectral_lut.argtypes = [_P, _P, _P, _I, _I, _I, _P]
    lib.fc_build_spectral_lut.restype = _I
    lib.fc_build_print_lut_from_factor.argtypes = [_P, _P, _P, _I, _I, _P]
    lib.fc_build_print_lut_from_factor.restype = None
    lib.fc_build_scanner_lut.argtypes = [_P, _P, _D, _D, _P, _D, _D, _I, _P]
    lib.fc_build_scanner_lut.restype = None
    lib.fc_scene_reduce.argtypes = [_P, _I, _I, _I, _I, _I, _P]
    lib.fc_scene_reduce.restype = _I
    lib.fc_lab_eval_forward.argtypes = [
        _P, _I, _I, _D, _D, _P, _I, _I,
        _P, _P, _I, _D, _D, _P, _P,
        _P, _P,
        _P, _P, _I, _D, _D, _P, _P,
        _P, _P, _D, _D, _P,
    ]
    lib.fc_lab_eval_forward.restype = None
    lib.fc_fast_neutral.argtypes = [_I, _P, _P, _P, _P]
    lib.fc_fast_neutral.restype = None
    lib.fc_fast_expose.argtypes = [_I, _P, _P, _I, _P]
    lib.fc_fast_expose.restype = None
    lib.fc_fast_develop.argtypes = [_I, _P, _P, _F, _P]
    lib.fc_fast_develop.restype = None
    lib.fc_fast_finish.argtypes = [_I, _P, _P, _I, _P, _F, _P, _P, _I, _P, _P]
    lib.fc_fast_finish.restype = None
    lib.fc_alloc.argtypes = [C.c_size_t]
    lib.fc_alloc.restype = _P
    lib.fc_free.argtypes = [_P]
    lib.fc_free.restype = None
    lib.fc_fast_mix_rgb.argtypes = [_P, _P, _I, _I, _I, _P, _P, _I, _P, _P]
    lib.fc_fast_mix_rgb.restype = None
    lib.fc_fast_mix_per_ch.argtypes = [_P, _I, _I, C.POINTER(_I), C.POINTER(_P), C.POINTER(_F), _I, _P, _P]
    lib.fc_fast_mix_per_ch.restype = None
    lib.fc_fast_grain.argtypes = [_P, _I, _I, _P, _I, _P, _F, _F, _P]
    lib.fc_fast_grain.restype = None
    lib.fc_linear_to_rgba16.argtypes = [_P, _I, _P]
    lib.fc_linear_to_rgba16.restype = None
    lib.fc_encode_srgb_u16.argtypes = [_P, _I, _P]
    lib.fc_encode_srgb_u16.restype = _I
    lib.fc_encode_srgb_u8.argtypes = [_P, _I, _P]
    lib.fc_encode_srgb_u8.restype = _I
    lib.fc_write_png16.argtypes = [C.c_char_p, _P, _I, _I, _I]
    lib.fc_write_png16.restype = _I
    lib.fc_write_tiff16.argtypes = [C.c_char_p, _P, _I, _I, _P, _I]
    lib.fc_write_tiff16.restype = _I
    return lib


def library():
    global _lib, _tried
    if _lib is not None:
        return _lib
    if sys.platform != "darwin" or os.environ.get("FC_DISABLE_FAST_OPS") == "1":
        return None
    with _lock:
        if _lib is not None:
            return _lib
        if _tried:
            return None
        _tried = True
        try:
            cache = _ROOT / ".work/kernels"
            cache.mkdir(parents=True, exist_ok=True)
            digest = hashlib.sha256(_SRC.read_bytes()).hexdigest()[:16]
            target = cache / f"fast-ops-{digest}.dylib"
            if not target.is_file():
                tmp = cache / f"{target.name}.{os.getpid()}.tmp"
                subprocess.run(
                    [
                        "clang++", "-O3", "-fno-math-errno", "-std=c++17", "-dynamiclib",
                        "-DACCELERATE_NEW_LAPACK",
                        str(_SRC), "-lz", "-framework", "Accelerate", "-o", str(tmp),
                    ],
                    check=True,
                )
                os.replace(tmp, target)
            _lib = _bind(target)
        except Exception:
            _lib = None
        return _lib


def build_trans_factor(dye: np.ndarray, fmax: np.ndarray, n: int = 33):
    lib = library()
    if lib is None:
        return None
    dye_c = np.ascontiguousarray(dye, dtype=np.float64)
    fmax_c = np.ascontiguousarray(fmax, dtype=np.float64)
    n_band = dye_c.shape[1]
    ab = np.empty((n * n, n_band), dtype=np.float64)
    d = np.empty((n, n_band), dtype=np.float64)
    lib.fc_build_trans_factor(dye_c.ctypes.data, fmax_c.ctypes.data, n_band, n, ab.ctypes.data, d.ctypes.data)
    return ab, d


def build_spectral_lut(dye: np.ndarray, ceiling: np.ndarray, weights: np.ndarray, n: int, mode: int) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    dye_c = np.ascontiguousarray(dye, dtype=np.float64)
    ceil_c = np.ascontiguousarray(ceiling, dtype=np.float64)
    w_c = np.ascontiguousarray(weights, dtype=np.float64)
    out = np.empty((n ** 3, 4), dtype=np.float32)
    ok = lib.fc_build_spectral_lut(
        dye_c.ctypes.data, ceil_c.ctypes.data, w_c.ctypes.data, dye_c.shape[1], n, mode, out.ctypes.data
    )
    if not ok:
        raise RuntimeError("Invalid preview table")
    return out


def build_print_lut_from_factor(factor, lamp: np.ndarray, n: int = 33) -> np.ndarray | None:
    lib = library()
    if lib is None or factor is None:
        return None
    ab, d = factor
    lamp_c = np.ascontiguousarray(lamp, dtype=np.float64)
    out = np.empty((n ** 3, 4), dtype=np.float32)
    lib.fc_build_print_lut_from_factor(ab.ctypes.data, d.ctypes.data, lamp_c.ctypes.data, lamp_c.shape[0], n, out.ctypes.data)
    return out


def build_scanner_lut(unmix, matrix, strength: float, k_hill: float, srgb_to_xyz, e_min: float, e_max: float, n: int) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    u_c = np.ascontiguousarray(unmix, dtype=np.float64)
    m_c = np.ascontiguousarray(matrix, dtype=np.float64)
    xyz_c = np.ascontiguousarray(srgb_to_xyz, dtype=np.float64)
    out = np.empty((n ** 3, 4), dtype=np.float32)
    lib.fc_build_scanner_lut(
        u_c.ctypes.data, m_c.ctypes.data, float(strength), float(k_hill),
        xyz_c.ctypes.data, float(e_min), float(e_max), n, out.ctypes.data,
    )
    return out


def scene_reduce(rgb: np.ndarray, dst_h: int, dst_w: int, n_strat: int) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    arr = np.ascontiguousarray(rgb, dtype=np.float32)
    h, w = arr.shape[:2]
    out = np.empty((dst_h, dst_w, 3), dtype=np.float64)
    ok = lib.fc_scene_reduce(arr.ctypes.data, h, w, dst_h, dst_w, n_strat, out.ctypes.data)
    if not ok:
        raise ValueError("Scene analysis needs finite linear RGB")
    return out


def linear_to_rgba16(rgb: np.ndarray, out: np.ndarray | None = None) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    arr = np.ascontiguousarray(rgb, dtype=np.float32)
    h, w = arr.shape[:2]
    if out is None:
        out = np.empty((h, w, 4), dtype="<u2")
    lib.fc_linear_to_rgba16(arr.ctypes.data, h * w, out.ctypes.data)
    return out


def encode_srgb_u16(rgb: np.ndarray) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    arr = np.ascontiguousarray(rgb, dtype=np.float32)
    out = np.empty(arr.shape, dtype=np.uint16)
    if not lib.fc_encode_srgb_u16(arr.ctypes.data, arr.shape[0] * arr.shape[1], out.ctypes.data):
        raise ValueError("Output contains non-finite pixels")
    return out


def encode_srgb_u8(rgb: np.ndarray) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    arr = np.ascontiguousarray(rgb, dtype=np.float32)
    out = np.empty(arr.shape, dtype=np.uint8)
    if not lib.fc_encode_srgb_u8(arr.ctypes.data, arr.shape[0] * arr.shape[1], out.ctypes.data):
        raise ValueError("Output contains non-finite pixels")
    return out


def write_png16(path: Path | str, rgb: np.ndarray, level: int = 3) -> bool:
    lib = library()
    if lib is None:
        return False
    arr = np.ascontiguousarray(rgb, dtype=np.float32)
    h, w = arr.shape[:2]
    rc = lib.fc_write_png16(os.fsencode(str(path)), arr.ctypes.data, w, h, int(level))
    if rc == -1:
        raise ValueError("Output contains non-finite pixels")
    if rc != 0:
        return False
    return True


def write_tiff16(path: Path | str, rgb: np.ndarray, icc: bytes) -> bool:
    lib = library()
    if lib is None:
        return False
    arr = np.ascontiguousarray(rgb, dtype=np.float32)
    h, w = arr.shape[:2]
    icc_buf = np.frombuffer(icc, dtype=np.uint8) if icc else np.empty(0, dtype=np.uint8)
    rc = lib.fc_write_tiff16(
        os.fsencode(str(path)), arr.ctypes.data, w, h,
        icc_buf.ctypes.data if len(icc_buf) else 0, len(icc_buf),
    )
    if rc == -1:
        raise ValueError("Output contains non-finite pixels")
    if rc != 0:
        return False
    return True
