"""Opt-in Enlarger-Space Optical Dodge & Burn (local darkroom paper exposure mask).

Applies graduated (sky/edge) and radial (subject/vignette) darkroom exposure offsets
in log10 enlarger light space BEFORE RA-4 / ECP / B&W paper H&D curves and 81-band
Beer-Lambert paper dye absorption. Strictly optional and off by default.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass
from functools import lru_cache
import hashlib
import json
import math
from pathlib import Path

import numpy as np


@dataclass(frozen=True)
class EnlargerBurn:
    # Graduated darkroom burn / dodge (e.g. sky burn: angle=0 burns top toward grad_y)
    grad_ev: float = 0.0        # -2.0 .. +2.0 EV (+ burns darker, - dodges lighter)
    grad_y: float = 0.35        # 0.0 .. 1.0 transition midpoint along axis
    grad_feather: float = 0.25  # 0.05 .. 0.80 raised-cosine feather width
    grad_angle: float = 0.0     # -180 .. +180 degrees (0 = top-down)
    # Radial darkroom dodge / burn (e.g. center dodge or corner edge burn)
    rad_ev: float = 0.0         # -2.0 .. +2.0 EV
    rad_x: float = 0.5          # 0.0 .. 1.0 center X
    rad_y: float = 0.5          # 0.0 .. 1.0 center Y
    rad_radius: float = 0.30    # 0.05 .. 1.0 radius
    rad_feather: float = 0.25   # 0.05 .. 0.80 feather width
    rad_invert: bool = False    # False = inside circle, True = outside circle (edge burn)

    def __post_init__(self):
        for name, lo, hi in (
            ('grad_ev', -2.0, 2.0),
            ('grad_y', 0.0, 1.0),
            ('grad_feather', 0.05, 0.80),
            ('grad_angle', -180.0, 180.0),
            ('rad_ev', -2.0, 2.0),
            ('rad_x', 0.0, 1.0),
            ('rad_y', 0.0, 1.0),
            ('rad_radius', 0.05, 1.0),
            ('rad_feather', 0.05, 0.80),
        ):
            v = getattr(self, name)
            if type(v) not in (int, float) or not math.isfinite(v) or not (lo <= v <= hi):
                raise ValueError(f'Enlarger burn {name} out of range [{lo}, {hi}]')
            object.__setattr__(self, name, float(v))
        if type(self.rad_invert) is not bool:
            raise ValueError('Enlarger burn rad_invert must be boolean')

    @property
    def is_active(self) -> bool:
        return abs(self.grad_ev) > 1e-6 or abs(self.rad_ev) > 1e-6

    def params10(self) -> tuple[float, ...]:
        return (
            float(self.grad_ev),
            float(self.grad_y),
            float(self.grad_feather),
            float(self.grad_angle),
            float(self.rad_ev),
            float(self.rad_x),
            float(self.rad_y),
            float(self.rad_radius),
            float(self.rad_feather),
            1.0 if self.rad_invert else 0.0,
        )

    def canonical_dict(self) -> dict:
        d = {}
        if abs(self.grad_ev) > 1e-6:
            d['grad_ev'] = round(self.grad_ev, 4)
            d['grad_y'] = round(self.grad_y, 4)
            d['grad_feather'] = round(self.grad_feather, 4)
            if abs(self.grad_angle) > 1e-4:
                d['grad_angle'] = round(self.grad_angle, 2)
        if abs(self.rad_ev) > 1e-6:
            d['rad_ev'] = round(self.rad_ev, 4)
            d['rad_x'] = round(self.rad_x, 4)
            d['rad_y'] = round(self.rad_y, 4)
            d['rad_radius'] = round(self.rad_radius, 4)
            d['rad_feather'] = round(self.rad_feather, 4)
            if self.rad_invert:
                d['rad_invert'] = True
        return d

    @classmethod
    def parse(cls, raw) -> EnlargerBurn | None:
        if raw is None:
            return None
        if isinstance(raw, cls):
            return raw if raw.is_active else None
        if not isinstance(raw, dict):
            raise ValueError('Invalid enlarger burn settings')
        allowed = {
            'grad_ev', 'grad_y', 'grad_feather', 'grad_angle',
            'rad_ev', 'rad_x', 'rad_y', 'rad_radius', 'rad_feather', 'rad_invert',
        }
        unknown = set(raw) - allowed
        if unknown:
            raise ValueError(f'Unknown enlarger burn field(s): {sorted(unknown)}')
        b = cls(**raw)
        return b if b.is_active else None


@lru_cache(maxsize=1)
def implementation() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def model(base: str, burn: EnlargerBurn | None) -> str:
    if burn is None or not burn.is_active:
        return base
    return hashlib.sha256((base + implementation() + 'enlarger-burn-v1').encode()).hexdigest()


def mask_ev(burn: EnlargerBurn | None, h: int, w: int,
            origin_x: int = 0, origin_y: int = 0,
            full_w: int = 0, full_h: int = 0) -> np.ndarray | None:
    """Evaluate per-pixel enlarger paper exposure delta in EV, shape (h, w) float32.

    Matches native/iPad/Core/OpticalLabCore.hpp::evalEnlargerBurn and
    Preview.metal::evalEnlargerBurn identically.
    """
    if burn is None or not burn.is_active:
        return None
    fw = float(full_w if full_w > 0 else w)
    fh = float(full_h if full_h > 0 else h)
    u = (np.arange(w, dtype=np.float64) + float(origin_x) + 0.5) / fw
    v = (np.arange(h, dtype=np.float64) + float(origin_y) + 0.5) / fh
    uu, vv = np.meshgrid(u, v)
    total = np.zeros((h, w), dtype=np.float64)

    if abs(burn.grad_ev) > 1e-6:
        ang = math.radians(burn.grad_angle)
        ca, sa = math.cos(ang), math.sin(ang)
        t = (vv - 0.5) * ca - (uu - 0.5) * sa + 0.5
        f = max(burn.grad_feather, 1e-4)
        y0 = burn.grad_y - 0.5 * f
        s = np.clip((t - y0) / f, 0.0, 1.0)
        mg = 0.5 * (1.0 + np.cos(math.pi * s))
        total += burn.grad_ev * mg

    if abs(burn.rad_ev) > 1e-6:
        r = np.hypot(uu - burn.rad_x, vv - burn.rad_y)
        f = max(burn.rad_feather, 1e-4)
        r0 = burn.rad_radius - 0.5 * f
        s = np.clip((r - r0) / f, 0.0, 1.0)
        mr = 0.5 * (1.0 + np.cos(math.pi * s))
        if burn.rad_invert:
            mr = 1.0 - mr
        total += burn.rad_ev * mr

    return total.astype(np.float32)
