"""Single-RAW highlight radiance recovery (frozen 15D) via shared C++17 Highlight15D.hpp."""
from __future__ import annotations

import ctypes as C
from functools import lru_cache
from hashlib import sha256
import os
from pathlib import Path
import subprocess
import tempfile

import numpy as np
import rawpy

HERE = Path(__file__).resolve().parent
SOURCES = ("Highlight15D.hpp", "highlight15d.cpp")


class _ImgOther(C.Structure):
    # Public prefix of libraw_imgother_t for LibRaw 0.22.2
    _fields_ = [
        ("iso_speed", C.c_float),
        ("shutter", C.c_float),
        ("aperture", C.c_float),
        ("focal_len", C.c_float),
    ]


@lru_cache(maxsize=1)
def implementation() -> bytes:
    h = sha256()
    for name in SOURCES:
        h.update((HERE / name).read_bytes())
    return h.digest()


@lru_cache(maxsize=1)
def _libraw():
    if rawpy.libraw_version != (0, 22, 2):
        return None
    try:
        lib = C.CDLL(str(Path(rawpy.__file__).with_name("libraw_r.dylib")))
    except OSError:
        return None
    lib.libraw_init.restype = C.c_void_p
    lib.libraw_open_file.argtypes = [C.c_void_p, C.c_char_p]
    lib.libraw_close.argtypes = [C.c_void_p]
    lib.libraw_get_imgother.argtypes = [C.c_void_p]
    lib.libraw_get_imgother.restype = C.POINTER(_ImgOther)
    lib.libraw_get_rgb_cam.argtypes = [C.c_void_p, C.c_int, C.c_int]
    lib.libraw_get_rgb_cam.restype = C.c_float
    lib.libraw_get_pre_mul.argtypes = [C.c_void_p, C.c_int]
    lib.libraw_get_pre_mul.restype = C.c_float
    lib.libraw_get_cam_mul.argtypes = [C.c_void_p, C.c_int]
    lib.libraw_get_cam_mul.restype = C.c_float
    return lib


def raw_metadata(path: Path, *, use_daylight: bool):
    """Read LibRaw rgb_cam, white balance multipliers, and EXIF (aperture, seconds, iso)."""
    lib = _libraw()
    if lib is None:
        return None
    handle = lib.libraw_init(0)
    if not handle:
        return None
    try:
        if lib.libraw_open_file(handle, os.fsencode(path)) != 0:
            return None
        rgb_cam = np.array(
            [[lib.libraw_get_rgb_cam(handle, i, j) for j in range(3)] for i in range(3)],
            dtype=np.float32,
        )
        if use_daylight:
            wb = np.array([lib.libraw_get_pre_mul(handle, j) for j in range(4)], dtype=np.float32)
        else:
            wb = np.array([lib.libraw_get_cam_mul(handle, j) for j in range(4)], dtype=np.float32)
            if not (wb[0] > 1e-5 and wb[1] > 1e-5 and wb[2] > 1e-5):
                wb = np.array([lib.libraw_get_pre_mul(handle, j) for j in range(4)], dtype=np.float32)
        other = lib.libraw_get_imgother(handle).contents
        return rgb_cam, wb, (float(other.aperture), float(other.shutter), float(other.iso_speed))
    finally:
        lib.libraw_close(handle)


@lru_cache(maxsize=1)
def library():
    folder = HERE.parent / ".work" / "kernels"
    folder.mkdir(exist_ok=True, parents=True)
    path = folder / ("highlight15d-" + implementation().hex()[:20] + ".dylib")
    if not path.exists():
        with tempfile.TemporaryDirectory(dir=folder) as temp:
            dest = Path(temp) / path.name
            subprocess.run(
                [
                    "clang++",
                    "-std=c++17",
                    "-O3",
                    "-dynamiclib",
                    str(HERE / "highlight15d.cpp"),
                    "-o",
                    str(dest),
                ],
                check=True,
            )
            os.replace(dest, path)
    lib = C.CDLL(str(path))
    p, i, f, d = C.c_void_p, C.c_int, C.c_float, C.c_double
    lib.fc_15d_open.argtypes = [C.c_char_p]
    lib.fc_15d_open.restype = p
    lib.fc_15d_close.argtypes = [p]
    lib.fc_15d_close.restype = None
    lib.fc_15d_infer_indices.argtypes = [p, i, i, p, p, p, p, p, d, d, d, i, p, p, p, p]
    lib.fc_15d_infer_indices.restype = i
    lib.fc_15d_recover_raw.argtypes = [p, p, i, i, i, p, i, i, p, f, p, p, p, i, d, d, d, i, i, f, p]
    lib.fc_15d_recover_raw.restype = i
    return lib


def capture_raw(raw: rawpy.RawPy) -> dict:
    """Snapshot sensor mosaic and levels BEFORE raw.postprocess() mutates filters."""
    vis = np.ascontiguousarray(raw.raw_image_visible, dtype=np.uint16)
    pat = np.ascontiguousarray(raw.raw_pattern, dtype=np.uint8)
    blk = np.asarray(raw.black_level_per_channel, dtype=np.float32)
    if blk.size < 4:
        blk = np.resize(blk, 4).astype(np.float32)
    white = float(raw.white_level)
    cwhite = raw.camera_white_level_per_channel
    if cwhite is not None and len(cwhite) >= 3:
        nom = np.asarray(
            [cwhite[0], cwhite[1], cwhite[2], cwhite[3] if len(cwhite) > 3 else cwhite[1]],
            dtype=np.float32,
        )
    else:
        nom = np.full(4, white, dtype=np.float32)
    return dict(vis=vis, pat=pat, blk=np.ascontiguousarray(blk, dtype=np.float32),
                white=white, nom=np.ascontiguousarray(nom, dtype=np.float32),
                flip=int(raw.sizes.flip))


class Model:
    def __init__(self, path: Path):
        self.lib = library()
        self.ptr = self.lib.fc_15d_open(os.fsencode(path))
        if not self.ptr:
            raise ValueError("Cannot open 15D highlight recovery pack")

    def __del__(self):
        if getattr(self, "ptr", None):
            self.lib.fc_15d_close(self.ptr)

    def infer_indices(self, inc, sat, anysat, risk, L, idx, settings: dict) -> np.ndarray:
        inc_a = np.ascontiguousarray(inc, dtype=np.float32)
        sat_a = np.ascontiguousarray(sat, dtype=np.uint8)
        any_a = np.ascontiguousarray(anysat, dtype=np.uint8)
        rsk_a = np.ascontiguousarray(risk, dtype=np.uint8)
        L_a = np.ascontiguousarray(L, dtype=np.float32)
        H, W = inc_a.shape[:2]
        iy = np.ascontiguousarray(idx[0], dtype=np.int32)
        ix = np.ascontiguousarray(idx[1], dtype=np.int32)
        ic = np.ascontiguousarray(idx[2], dtype=np.int32)
        out = np.empty(len(iy), dtype=np.float32)
        ok = self.lib.fc_15d_infer_indices(
            self.ptr,
            H,
            W,
            inc_a.ctypes.data,
            sat_a.ctypes.data,
            any_a.ctypes.data,
            rsk_a.ctypes.data,
            L_a.ctypes.data,
            float(settings.get("aperture") or 0.0),
            float(settings.get("seconds") or 0.0),
            float(settings.get("iso") or 0.0),
            len(iy),
            iy.ctypes.data,
            ix.ctypes.data,
            ic.ctypes.data,
            out.ctypes.data,
        )
        if not ok:
            raise RuntimeError("15D highlight recovery inference failed")
        return out

    def apply_to_raw(self, path: Path, raw_or_snap, rgb2020: np.ndarray, *, use_daylight: bool, gain: float = 1.0) -> bool:
        """Apply 15D highlight radiance recovery in-place to linear Rec.2020 float32 buffer."""
        meta = raw_metadata(path, use_daylight=use_daylight)
        if meta is None:
            raise RuntimeError("Could not read LibRaw color transform for 15D highlight recovery")
        rgb_cam, wb, (aperture, seconds, iso) = meta
        snap = raw_or_snap if isinstance(raw_or_snap, dict) else capture_raw(raw_or_snap)
        vis, pat, blk, white, nom, flip = snap["vis"], snap["pat"], snap["blk"], snap["white"], snap["nom"], snap["flip"]
        if pat.shape not in ((2, 2), (6, 6)):
            return False
        rgb_cam_c = np.ascontiguousarray(rgb_cam, dtype=np.float32)
        wb_c = np.ascontiguousarray(wb, dtype=np.float32)
        if rgb2020.dtype != np.float32 or not rgb2020.flags["C_CONTIGUOUS"]:
            raise ValueError("Expected contiguous float32 linear Rec.2020 buffer")
        full_h, full_w = rgb2020.shape[:2]
        rc = self.lib.fc_15d_recover_raw(
            self.ptr,
            vis.ctypes.data,
            vis.shape[0],
            vis.shape[1],
            vis.shape[1],
            pat.ctypes.data,
            pat.shape[0],
            pat.shape[1],
            blk.ctypes.data,
            np.float32(white),
            nom.ctypes.data,
            rgb_cam_c.ctypes.data,
            wb_c.ctypes.data,
            flip,
            aperture,
            seconds,
            iso,
            full_w,
            full_h,
            np.float32(gain),
            rgb2020.ctypes.data,
        )
        if rc == 0:
            raise RuntimeError("15D highlight recovery failed")
        return rc == 2


@lru_cache(maxsize=2)
def model(path: Path) -> Model:
    return Model(path)
