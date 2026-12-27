"""GCD-parallel LibRaw 0.22.2 RAW decoder and SIMD Lanczos-3 resizer for macOS."""
from __future__ import annotations

import ctypes as C
from functools import lru_cache
import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from threading import Lock

import numpy as np

_HERE = Path(__file__).parent
_ROOT = _HERE.parent
_SRC = _HERE / "fast_raw.cpp"
_LIBRAW_DIR = _ROOT / ".work/ipad/LibRaw-0.22.2"
_PATCHER = _ROOT / "native/patch-libraw-gcd.py"
_lock = Lock()
_lib = None
_tried = False


class FcRawResult(C.Structure):
    _fields_ = [
        ("width", C.c_int),
        ("height", C.c_int),
        ("preview_width", C.c_int),
        ("preview_height", C.c_int),
        ("meter_width", C.c_int),
        ("meter_height", C.c_int),
        ("white_level", C.c_int),
        ("status", C.c_int),
        ("source_peak_fraction", C.c_double),
        ("camera_wb", C.c_double * 4),
        ("daylight_wb", C.c_double * 4),
        ("rgb_xyz", C.c_double * 9),
        ("native_rgb", C.c_void_p),
        ("preview_rgb", C.c_void_p),
        ("meter_rgb", C.c_void_p),
        ("raw16", C.c_void_p),
        ("make", C.c_char * 68),
        ("model", C.c_char * 68),
        ("version", C.c_char * 32),
    ]


def _bind(path: Path):
    lib = C.CDLL(str(path))
    lib.fc_raw_free.argtypes = [C.c_void_p]
    lib.fc_raw_free.restype = None
    lib.fc_resize_lanczos3_f32.argtypes = [
        C.c_void_p, C.c_int, C.c_int, C.c_void_p, C.c_int, C.c_int, C.c_int
    ]
    lib.fc_resize_lanczos3_f32.restype = None
    lib.fc_resize_lanczos3_u16.argtypes = [
        C.c_void_p, C.c_int, C.c_int, C.c_void_p, C.c_int, C.c_int, C.c_int
    ]
    lib.fc_resize_lanczos3_u16.restype = None
    lib.fc_raw_decode.argtypes = [
        C.c_char_p, C.c_int, C.c_int,
        C.c_int, C.c_float, C.c_float,
        C.c_int, C.c_int, C.c_int,
        C.POINTER(FcRawResult),
    ]
    lib.fc_raw_decode.restype = C.c_int
    return lib


def _ensure_libraw_sources() -> Path | None:
    if (_LIBRAW_DIR / "src/demosaic/xtrans_demosaic.cpp").is_file():
        return _LIBRAW_DIR
    archive = _ROOT / ".work/ipad/LibRaw-0.22.2.tar.gz"
    if archive.is_file():
        subprocess.run(["tar", "-xzf", str(archive), "-C", str(archive.parent)], check=True)
        if (_LIBRAW_DIR / "src/demosaic/xtrans_demosaic.cpp").is_file():
            return _LIBRAW_DIR
    return None


def _digest(libraw_dir: Path) -> str:
    h = hashlib.sha256()
    h.update(_SRC.read_bytes())
    if _PATCHER.is_file():
        h.update(_PATCHER.read_bytes())
    h.update(b"libraw-0.22.2-gcd-v1")
    return h.hexdigest()[:16]


def _build() -> Path | None:
    if sys.platform != "darwin":
        return None
    if os.environ.get("FC_DISABLE_FAST_RAW") == "1":
        return None
    libraw_dir = _ensure_libraw_sources()
    if libraw_dir is None:
        return None
    cache = _ROOT / ".work/kernels"
    cache.mkdir(parents=True, exist_ok=True)
    target = cache / f"fast-raw-{_digest(libraw_dir)}.dylib"
    if target.is_file():
        return target
    if _PATCHER.is_file():
        subprocess.run([sys.executable, str(_PATCHER), str(libraw_dir)], check=True, stdout=subprocess.DEVNULL)
    archive_a = cache / f"libraw-gcd-{hashlib.sha256(_PATCHER.read_bytes()).hexdigest()[:12]}.a"
    if not archive_a.is_file():
        objs_dir = Path(tempfile.mkdtemp(prefix="fc_libraw_"))
        try:
            srcs = sorted(
                str(p) for p in (libraw_dir / "src").rglob("*.cpp") if not p.name.endswith("_ph.cpp")
            )
            # Compile LibRaw sources in parallel
            from concurrent.futures import ThreadPoolExecutor

            def compile_one(src_path: str) -> str:
                key = hashlib.md5(src_path.encode()).hexdigest()[:12]
                obj = str(objs_dir / f"{key}.o")
                subprocess.run(
                    [
                        "clang++", "-O3", "-fno-math-errno", "-std=c++17", "-w",
                        "-fPIC", "-DUSE_ZLIB", f"-I{libraw_dir}", "-c", src_path, "-o", obj,
                    ],
                    check=True,
                )
                return obj

            with ThreadPoolExecutor(max_workers=min(12, os.cpu_count() or 4)) as ex:
                objs = list(ex.map(compile_one, srcs))
            tmp_a = cache / f"{archive_a.name}.{os.getpid()}.tmp"
            subprocess.run(["ar", "rcs", str(tmp_a), *objs], check=True)
            os.replace(tmp_a, archive_a)
        finally:
            import shutil
            shutil.rmtree(objs_dir, ignore_errors=True)
    tmp_so = cache / f"{target.name}.{os.getpid()}.tmp"
    subprocess.run(
        [
            "clang++", "-O3", "-fno-math-errno", "-std=c++17", "-dynamiclib",
            "-DUSE_ZLIB", "-DACCELERATE_NEW_LAPACK",
            f"-I{libraw_dir}",
            str(_SRC), str(archive_a),
            "-lz", "-framework", "Accelerate",
            "-o", str(tmp_so),
        ],
        check=True,
    )
    os.replace(tmp_so, target)
    return target


def library():
    global _lib, _tried
    if _lib is not None:
        return _lib
    with _lock:
        if _lib is not None:
            return _lib
        if _tried:
            return None
        _tried = True
        try:
            path = _build()
            if path is not None:
                _lib = _bind(path)
        except Exception:
            _lib = None
        return _lib


def _take_float_array(lib, ptr: int | None, h: int, w: int) -> np.ndarray | None:
    if not ptr:
        return None
    try:
        arr = np.empty((h, w, 3), dtype=np.float32)
        C.memmove(arr.ctypes.data, ptr, h * w * 3 * 4)
        return arr
    finally:
        lib.fc_raw_free(ptr)


def _take_u16_array(lib, ptr: int | None, h: int, w: int) -> np.ndarray | None:
    if not ptr:
        return None
    try:
        arr = np.empty((h, w, 3), dtype=np.uint16)
        C.memmove(arr.ctypes.data, ptr, h * w * 3 * 2)
        return arr
    finally:
        lib.fc_raw_free(ptr)


def resize_lanczos3(a: np.ndarray, dst_w: int, dst_h: int, *, clamp_nonneg: bool = False) -> np.ndarray | None:
    lib = library()
    if lib is None:
        return None
    a = np.ascontiguousarray(a)
    h, w = a.shape[:2]
    dst = np.empty((dst_h, dst_w, 3), dtype=np.float32)
    if a.dtype == np.float32:
        lib.fc_resize_lanczos3_f32(a.ctypes.data, w, h, dst.ctypes.data, dst_w, dst_h, int(clamp_nonneg))
        return dst
    if a.dtype == np.uint16:
        lib.fc_resize_lanczos3_u16(a.ctypes.data, w, h, dst.ctypes.data, dst_w, dst_h, int(clamp_nonneg))
        return dst
    return None


def decode_raw(
    path: Path | str,
    *,
    use_daylight: bool,
    want_meter_sample: bool = False,
    apply_curve: bool = False,
    curve: tuple[float, float] = (0.0, 0.0),
    edge: int = 1440,
    want_native: bool = False,
    want_raw16: bool = False,
) -> dict | None:
    lib = library()
    if lib is None:
        return None
    res = FcRawResult()
    rc = lib.fc_raw_decode(
        os.fsencode(str(path)),
        int(use_daylight),
        int(want_meter_sample),
        int(apply_curve),
        float(curve[0]),
        float(curve[1]),
        int(edge),
        int(want_native),
        int(want_raw16),
        C.byref(res),
    )
    if rc != 0:
        for p in (res.native_rgb, res.preview_rgb, res.meter_rgb, res.raw16):
            if p:
                lib.fc_raw_free(p)
        return None
    w, h = res.width, res.height
    native = _take_float_array(lib, res.native_rgb, h, w)
    preview = _take_float_array(lib, res.preview_rgb, res.preview_height, res.preview_width)
    meter = _take_float_array(lib, res.meter_rgb, res.meter_height, res.meter_width)
    raw16 = _take_u16_array(lib, res.raw16, h, w)
    return {
        "width": w,
        "height": h,
        "native": native,
        "preview": preview,
        "meter": meter,
        "raw16": raw16,
        "camera_wb": [float(res.camera_wb[i]) for i in range(4)],
        "daylight_wb": [float(res.daylight_wb[i]) for i in range(4)],
        "rgb_xyz": np.array([res.rgb_xyz[i] for i in range(9)], dtype=float).reshape(3, 3),
        "white_level": int(res.white_level),
        "source_peak_fraction": float(res.source_peak_fraction),
        "make": res.make.decode("utf-8", "replace"),
        "model": res.model.decode("utf-8", "replace"),
        "libraw_version": res.version.decode("utf-8", "replace"),
    }
