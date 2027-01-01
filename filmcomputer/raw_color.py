"""Clean-room CIE-1960 Planckian white balance and DNG 1.6 dual-illuminant / Bradford input.

Built 100% from public standards (mirrors filmcomputer/RawColor.hpp for Mac/iPad/Android):
- Planck's blackbody law + CIE 1931 2-degree CMFs -> CIE 1960 (u, v) locus & isotherms.
- Adobe DNG 1.6 Specification Section 6: iterative scene white point estimation, mired
  interpolation between CalibrationIlluminant1/2 ColorMatrix1/2, and Bradford chromatic
  adaptation from scene white to D65 -> linear Rec.2020.
- TIFF SubIFD BlackLevel tag (50714) recovery for RAWs where LibRaw reports black_level=0
  (e.g. Phocus-denoised Hasselblad .3FR files with a 4096 black pedestal).

Zero ColorChecker shots required and zero proprietary manufacturer LUTs used.
"""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
import hashlib
import math
from pathlib import Path
import numpy as np
import rawpy
import tifffile as tf

from . import spectra as sp

XYZ_D50 = np.array([0.96422, 1.0, 0.82521], dtype=np.float64)
XYZ_D65 = np.array([0.95047, 1.0, 1.08883], dtype=np.float64)
XYZ_TO_REC2020 = np.linalg.inv(sp.RGB_TO_XYZ)
BRADFORD = sp.CONE

DNG_ILLUMINANT_K = {
    1: 5500.0,
    2: 4200.0,
    3: 2856.0,
    4: 5500.0,
    9: 5500.0,
    10: 6500.0,
    11: 7500.0,
    17: 2856.0,
    18: 4874.0,
    19: 6774.0,
    20: 5503.0,
    21: 6504.0,
    22: 7504.0,
    23: 5003.0,
    24: 3200.0,
}


@lru_cache(maxsize=1)
def implementation() -> str:
    h = hashlib.sha256(b'raw_color_v1')
    for fn in ('raw_color.py', 'RawColor.hpp', 'lens_shading.py'):
        p = Path(__file__).with_name(fn)
        if p.is_file():
            h.update(p.read_bytes())
    return h.hexdigest()


def bradford_adapt(src_xyz: np.ndarray, dst_xyz: np.ndarray = XYZ_D65) -> np.ndarray:
    """3x3 Bradford chromatic adaptation matrix from src_xyz white to dst_xyz white."""
    src_c = BRADFORD @ np.asarray(src_xyz, dtype=np.float64)
    dst_c = BRADFORD @ np.asarray(dst_xyz, dtype=np.float64)
    return np.linalg.solve(BRADFORD, np.diag(dst_c / np.maximum(src_c, 1e-12)) @ BRADFORD)


@lru_cache(maxsize=1)
def _planckian_table() -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Build clean-room CIE 1960 (u, v) Planckian locus & unit isotherm normals."""
    cmf, _, _ = sp._cie()
    wl = sp.WAVELENGTH
    mireds = np.concatenate([
        np.arange(15.0, 100.0, 2.5),
        np.arange(100.0, 651.0, 5.0),
    ])
    uv = np.empty((len(mireds), 2), dtype=np.float64)
    for i, m in enumerate(mireds):
        T = 1e6 / m
        spd = (550.0 / wl) ** 5 / np.expm1(1.438776877e7 / (T * wl))
        xyz = spd @ cmf
        denom = xyz[0] + 15.0 * xyz[1] + 3.0 * xyz[2]
        uv[i, 0] = 4.0 * xyz[0] / denom
        uv[i, 1] = 6.0 * xyz[1] / denom

    tangents = np.gradient(uv, axis=0)
    normals = np.column_stack([-tangents[:, 1], tangents[:, 0]])
    norms = np.hypot(normals[:, 0], normals[:, 1])[:, None]
    normals /= np.maximum(norms, 1e-18)
    return mireds, uv, normals


def uv_to_xyz(u: float, v: float) -> np.ndarray:
    """Convert CIE 1960 (u, v) chromaticity to CIE XYZ with Y = 1."""
    v_safe = max(float(v), 1e-9)
    return np.array([1.5 * u / v_safe, 1.0, (2.0 - 0.5 * u - 5.0 * v_safe) / v_safe], dtype=np.float64)


def xyz_to_uv(xyz: np.ndarray) -> tuple[float, float]:
    """Convert CIE XYZ to CIE 1960 (u, v)."""
    x, y, z = float(xyz[0]), float(xyz[1]), float(xyz[2])
    denom = max(x + 15.0 * y + 3.0 * z, 1e-12)
    return (4.0 * x / denom, 6.0 * y / denom)


def cct_tint_to_uv(cct: float, duv: float = 0.0) -> tuple[float, float]:
    """Map correlated color temperature (K) and CIE 1960 Duv tint to (u, v)."""
    mireds, uv, normals = _planckian_table()
    m = float(np.clip(1e6 / max(float(cct), 1000.0), mireds[0], mireds[-1]))
    idx = int(np.searchsorted(mireds, m, side='right') - 1)
    idx = max(0, min(idx, len(mireds) - 2))
    t = (m - mireds[idx]) / (mireds[idx + 1] - mireds[idx])
    p = (1.0 - t) * uv[idx] + t * uv[idx + 1]
    n = (1.0 - t) * normals[idx] + t * normals[idx + 1]
    n /= max(float(np.hypot(n[0], n[1])), 1e-18)
    out = p + float(duv) * n
    return float(out[0]), float(out[1])


def uv_to_cct_tint(u: float, v: float) -> tuple[float, float]:
    """Invert CIE 1960 (u, v) to (CCT_K, Duv) via exact Robertson isotherm bracketing."""
    mireds, uv, normals = _planckian_table()
    pt = np.array([float(u), float(v)], dtype=np.float64)
    tangents = np.column_stack([normals[:, 1], -normals[:, 0]])
    d = np.sum((pt[None, :] - uv) * tangents, axis=1)

    if d[0] <= 0.0:
        k, tk = 0, 0.0
    elif d[-1] >= 0.0:
        k, tk = len(mireds) - 2, 1.0
    else:
        cross = np.flatnonzero((d[:-1] > 0.0) & (d[1:] <= 0.0))
        if len(cross):
            k = int(cross[0])
            denom = d[k] - d[k + 1]
            tk = float(d[k] / denom) if abs(denom) > 1e-18 else 0.0
        else:
            k = int(np.argmin(np.abs(d[:-1])))
            tk = 0.0

    a, b = uv[k], uv[k + 1]
    na, nb = normals[k], normals[k + 1]
    for _ in range(4):
        p = (1.0 - tk) * a + tk * b
        n = (1.0 - tk) * na + tk * nb
        t_vec = np.array([n[1], -n[0]])
        err = float(np.dot(pt - p, t_vec))
        dp = b - a
        dn = nb - na
        dt_vec = np.array([dn[1], -dn[0]])
        deriv = float(-np.dot(dp, t_vec) + np.dot(pt - p, dt_vec))
        if abs(deriv) < 1e-18:
            break
        tk = float(np.clip(tk - err / deriv, 0.0, 1.0))

    m = float(mireds[k] + tk * (mireds[k + 1] - mireds[k]))
    p = (1.0 - tk) * a + tk * b
    n = (1.0 - tk) * na + tk * nb
    n /= max(float(np.hypot(n[0], n[1])), 1e-18)
    duv = float(np.dot(pt - p, n))
    return (1e6 / m, duv)


def cct_tint_to_gains(cct: float, duv: float, xyz_to_cam: np.ndarray) -> np.ndarray:
    """Compute green-normalized camera WB gains [R, 1.0, B] for a (CCT, Duv) illuminant."""
    u, v = cct_tint_to_uv(cct, duv)
    raw_neutral = np.asarray(xyz_to_cam, dtype=np.float64) @ uv_to_xyz(u, v)
    raw_neutral = np.maximum(raw_neutral, 1e-6)
    return raw_neutral[1] / raw_neutral


def gains_to_cct_tint(gains: np.ndarray, xyz_to_cam: np.ndarray) -> tuple[float, float]:
    """Invert camera WB gains [R, G, B] to physical scene (CCT_K, Duv)."""
    g = np.asarray(gains, dtype=np.float64)
    raw_neutral = 1.0 / np.maximum(g, 1e-9)
    xyz = np.linalg.solve(np.asarray(xyz_to_cam, dtype=np.float64), raw_neutral)
    u, v = xyz_to_uv(xyz)
    return uv_to_cct_tint(u, v)


@dataclass(frozen=True)
class DNGColorInfo:
    """Parsed public DNG/TIFF color metadata for a RAW photograph."""
    make: str
    model: str
    cct: float
    duv: float
    dual_illuminant: bool
    interp_weight: float | None
    cal_kelvin_range: tuple[float, float] | None
    black_level_tag: tuple[float, ...] | None
    fnumber: float | None
    focal_length: float | None
    lens_model: str
    wb_gains: np.ndarray
    cam_wb_to_rec2020: np.ndarray
    xyz_to_cam: np.ndarray

    def bradford_recommended(self) -> bool:
        """True when DNG Bradford beats single-matrix LibRaw cleanly."""
        if not math.isfinite(self.cct) or not math.isfinite(self.duv):
            return False
        if self.cct < 1500.0 or self.cct > 25000.0 or abs(self.duv) > 0.05:
            return False
        if not self.dual_illuminant or self.cal_kelvin_range is None:
            return True
        _, hi_k = self.cal_kelvin_range
        return self.cct <= hi_k + 600.0


def _read_rat9(tag) -> np.ndarray:
    v = tag.value
    if len(v) == 18:
        return np.array([v[2 * i] / v[2 * i + 1] for i in range(9)], dtype=np.float64).reshape(3, 3)
    return np.asarray(v, dtype=np.float64).reshape(3, 3)


def _read_rat3(tag) -> np.ndarray:
    v = tag.value
    if len(v) == 6:
        return np.array([v[2 * i] / v[2 * i + 1] for i in range(3)], dtype=np.float64)
    return np.asarray(v[:3], dtype=np.float64)


def _read_subifd_black_level(tiff_file: tf.TiffFile) -> tuple[float, ...] | None:
    """Read DNG BlackLevel tag (50714) from IFD0 or SubIFD[0]."""
    pages = [tiff_file.pages[0]]
    sub_offsets = tiff_file.pages[0].tags.get(330)
    if sub_offsets is not None:
        offs = sub_offsets.value
        if isinstance(offs, int):
            offs = (offs,)
        for off in offs[:2]:
            try:
                tiff_file.filehandle.seek(int(off))
                pages.append(tf.TiffPage(tiff_file, index=0))
            except Exception:
                pass
    for pg in pages:
        if 50714 in pg.tags:
            val = pg.tags[50714].value
            if isinstance(val, (int, float)):
                return (float(val),) * 4
            if isinstance(val, (tuple, list)):
                if len(val) >= 2 and isinstance(val[0], (int, float)) and pg.tags[50714].dtype_name.endswith('RATIONAL'):
                    nums = [val[2 * i] / max(val[2 * i + 1], 1) for i in range(len(val) // 2)]
                    return tuple(float(x) for x in nums)
                return tuple(float(x) for x in val)
    return None


def subifd_zero_black_fix(path: str | Path, raw_obj) -> int | None:
    """Return SubIFD BlackLevel tag (50714) ONLY when LibRaw misreads black_level as 0."""
    p = Path(path)
    if p.suffix.lower() not in ('.dng', '.3fr', '.fff', '.tif', '.tiff'):
        return None
    bl_attr = getattr(raw_obj, 'black_level_per_channel', None)
    if bl_attr is None:
        return None
    lr_bl = np.asarray(bl_attr, dtype=np.float64)
    if lr_bl.size == 0 or np.max(lr_bl) > 0.0:
        return None
    try:
        with tf.TiffFile(str(p)) as t:
            bl = _read_subifd_black_level(t)
    except Exception:
        return None
    if not bl:
        return None
    tag_bl = float(np.median(bl))
    return int(round(tag_bl)) if tag_bl > 64.0 else None


def _is_placeholder_cm(cm: np.ndarray) -> bool:
    if cm.shape != (3, 3) or not np.isfinite(cm).all():
        return True
    off = np.abs(cm - np.diag(np.diag(cm)))
    if float(np.max(off)) < 0.015:
        return True
    return abs(float(np.linalg.det(cm))) < 1e-6


def _combine_dng_matrix(cm: np.ndarray, cc: np.ndarray | None, ab: np.ndarray | None) -> np.ndarray:
    out = np.asarray(cm, dtype=np.float64)
    if cc is not None and cc.shape == (3, 3) and np.isfinite(cc).all() and abs(float(np.linalg.det(cc))) > 1e-6:
        out = cc @ out
    if ab is not None and ab.size >= 3 and np.isfinite(ab[:3]).all() and np.all(ab[:3] > 1e-4):
        out = np.diag(ab[:3]) @ out
    return out


def inspect_dng_color(path: str | Path) -> DNGColorInfo | None:
    """Extract public DNG 1.6 ColorMatrix1/2 & solve scene (CCT, Duv) + Bradford Cam->Rec.2020."""
    path = Path(path)
    cm1 = cm2 = cc1 = cc2 = ab = asn = None
    ci1 = 21
    ci2 = None
    make = model = lens = ''
    fnum = flen = None
    black_tag = None

    if path.suffix.lower() in ('.dng', '.3fr', '.fff', '.tif', '.tiff'):
        try:
            with tf.TiffFile(str(path)) as t:
                pg = t.pages[0]
                make = str(pg.tags[271].value).strip() if 271 in pg.tags else ''
                model = str(pg.tags[272].value).strip() if 272 in pg.tags else ''
                if 50721 in pg.tags:
                    cm1 = _read_rat9(pg.tags[50721])
                if 50722 in pg.tags:
                    cm2 = _read_rat9(pg.tags[50722])
                if 50723 in pg.tags:
                    cc1 = _read_rat9(pg.tags[50723])
                if 50724 in pg.tags:
                    cc2 = _read_rat9(pg.tags[50724])
                if 50727 in pg.tags:
                    ab = _read_rat3(pg.tags[50727])
                if 50778 in pg.tags:
                    ci1 = int(pg.tags[50778].value)
                if 50779 in pg.tags:
                    ci2 = int(pg.tags[50779].value)
                if 50728 in pg.tags:
                    asn = _read_rat3(pg.tags[50728])
                if 34665 in pg.tags and isinstance(pg.tags[34665].value, dict):
                    ex = pg.tags[34665].value
                    fn = ex.get('FNumber')
                    if isinstance(fn, tuple) and len(fn) == 2 and fn[1]:
                        fnum = float(fn[0]) / float(fn[1])
                    elif isinstance(fn, (int, float)):
                        fnum = float(fn)
                    fl = ex.get('FocalLength')
                    if isinstance(fl, tuple) and len(fl) == 2 and fl[1]:
                        flen = float(fl[0]) / float(fl[1])
                    elif isinstance(fl, (int, float)):
                        flen = float(fl)
                    lens = str(ex.get('LensModel', '')).strip()
                black_tag = _read_subifd_black_level(t)
        except Exception:
            pass

    if cm1 is None or _is_placeholder_cm(cm1):
        return None

    if asn is not None and np.all(asn > 1e-6):
        cwb = 1.0 / np.maximum(asn, 1e-9)
        cwb = cwb / max(cwb[1], 1e-9)
    else:
        with rawpy.imread(str(path)) as r:
            cwb = np.asarray(r.camera_whitebalance[:3], dtype=np.float64)
            cwb = cwb / max(cwb[1], 1e-9)
            asn = 1.0 / np.maximum(cwb, 1e-9)

    dual = cm2 is not None and ci2 is not None and not _is_placeholder_cm(cm2)
    cm1_eff = _combine_dng_matrix(cm1, cc1, ab)
    interp_w = None
    cal_range = None
    if dual:
        cm2_eff = _combine_dng_matrix(cm2, cc2, ab)
        k1 = DNG_ILLUMINANT_K.get(ci1, 2856.0)
        k2 = DNG_ILLUMINANT_K.get(ci2, 6504.0)
        cal_range = (min(k1, k2), max(k1, k2))
        m1, m2 = 1e6 / k1, 1e6 / k2
        if m1 > m2:
            m1, m2 = m2, m1
            cm1_eff, cm2_eff = cm2_eff, cm1_eff
        cct = 5000.0
        duv = 0.0
        for _ in range(12):
            m = 1e6 / max(cct, 1000.0)
            interp_w = float(np.clip((m - m1) / max(m2 - m1, 1e-6), 0.0, 1.0))
            cm = (1.0 - interp_w) * cm1_eff + interp_w * cm2_eff
            xyz_w = np.linalg.solve(cm, asn)
            u, v = xyz_to_uv(xyz_w)
            cct, duv = uv_to_cct_tint(u, v)
    else:
        cm = cm1_eff
        xyz_w = np.linalg.solve(cm, asn)
        u, v = xyz_to_uv(xyz_w)
        cct, duv = uv_to_cct_tint(u, v)

    if not math.isfinite(xyz_w[1]) or xyz_w[1] <= 1e-9:
        return None
    xyz_w_norm = xyz_w / max(xyz_w[1], 1e-12)
    m_wb_to_xyz_scene = np.linalg.solve(cm, np.diag(asn)) / max(xyz_w[1], 1e-12)
    m_wb_to_xyz65 = bradford_adapt(xyz_w_norm, XYZ_D65) @ m_wb_to_xyz_scene
    m_wb_to_rec2020 = XYZ_TO_REC2020 @ m_wb_to_xyz65
    if not np.isfinite(m_wb_to_rec2020).all() or float(np.max(np.abs(m_wb_to_rec2020.sum(axis=1) - 1.0))) > 0.05:
        return None

    return DNGColorInfo(
        make=make,
        model=model,
        cct=float(cct),
        duv=float(duv),
        dual_illuminant=dual,
        interp_weight=interp_w,
        cal_kelvin_range=cal_range,
        black_level_tag=black_tag,
        fnumber=fnum,
        focal_length=flen,
        lens_model=lens,
        wb_gains=cwb,
        cam_wb_to_rec2020=m_wb_to_rec2020,
        xyz_to_cam=cm,
    )
