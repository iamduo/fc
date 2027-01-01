"""Clean-room optical radial lens shading (vignetting) & DNG OpcodeList3 parser.

Mirrors fc::rawcolor::RadialVignette in filmcomputer/RawColor.hpp for Mac/iPad/Android.
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import struct
import numpy as np
import tifffile as tf


@dataclass(frozen=True)
class RadialVignetteModel:
    """Even-polynomial radial gain V(r) = 1 + k2*r^2 + k4*r^4 + k6*r^6 on r in [0, 1]."""
    k2: float
    k4: float
    k6: float = 0.0
    cx: float = 0.5
    cy: float = 0.5
    reference_fnumber: float | None = None

    def gain_at_radius(self, r: np.ndarray, *, strength: float = 1.0) -> np.ndarray:
        r2 = np.clip(r, 0.0, 1.2) ** 2
        raw_boost = self.k2 * r2 + self.k4 * (r2 * r2) + self.k6 * (r2 * r2 * r2)
        return np.maximum(1.0 + float(strength) * raw_boost, 0.5)

    def apply(self, rgb: np.ndarray, *, strength: float = 1.0, fnumber: float | None = None) -> np.ndarray:
        if strength <= 0.0:
            return rgb
        eff_strength = float(strength)
        if fnumber is not None and self.reference_fnumber is not None and fnumber > self.reference_fnumber:
            stops_down = 2.0 * np.log2(fnumber / self.reference_fnumber)
            eff_strength *= float(0.28 + 0.72 * np.exp(-0.55 * stops_down))
        h, w = rgb.shape[:2]
        yy, xx = np.mgrid[:h, :w]
        dx = (xx / max(w - 1, 1) - self.cx)
        dy = (yy / max(h - 1, 1) - self.cy)
        max_r = np.hypot(max(self.cx, 1.0 - self.cx), max(self.cy, 1.0 - self.cy))
        r = np.hypot(dx, dy) / max(max_r, 1e-6)
        gain = self.gain_at_radius(r, strength=eff_strength).astype(np.float32)
        return rgb * gain[..., None]


def parse_dng_fix_vignette_radial(path: str | Path) -> RadialVignetteModel | None:
    """Parse DNG 1.6 OpcodeList3 (tag 51022) FixVignetteRadial (opcode ID = 3) if present."""
    try:
        with tf.TiffFile(str(path)) as t:
            pg = t.pages[0]
            if 51022 not in pg.tags:
                return None
            raw_bytes = bytes(pg.tags[51022].value)
    except Exception:
        return None
    if len(raw_bytes) < 4:
        return None
    count = struct.unpack('>I', raw_bytes[:4])[0]
    pos = 4
    for _ in range(count):
        if pos + 16 > len(raw_bytes):
            break
        opcode_id, _dng_ver, _flags, param_len = struct.unpack('>IIII', raw_bytes[pos:pos + 16])
        pos += 16
        if pos + param_len > len(raw_bytes):
            break
        if opcode_id == 3 and param_len >= 56:
            k0, k1, k2, _k3, _k4, cx, cy = struct.unpack('>7d', raw_bytes[pos:pos + 56])
            return RadialVignetteModel(k2=float(k0), k4=float(k1), k6=float(k2), cx=float(cx), cy=float(cy))
        pos += param_len
    return None
