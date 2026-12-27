"""Post-development Scan finish model, validation, profiles, and reference math.

This module is intentionally isolated from all fingerprinted stock/renderer files
so existing stock revisions and filmcomputer.photo.1 recipes stay bit-identical.
"""
from dataclasses import dataclass, replace
from functools import lru_cache
from hashlib import sha256
import math
from pathlib import Path

import numpy as np

SCHEMA_V2 = 'filmcomputer.photo.2'
SCAN_VERSION = 1

WR = 0.2126390059
WG = 0.7151686788
WB = 0.0721923154
LUMA = np.array([WR, WG, WB], dtype=np.float64)

HERE = Path(__file__).resolve().parent
_IMPL_SOURCES = ('scan.py', 'ScanKernel.hpp')

# Frozen ranges (min, max, reset) shared across Python, Mac, and iPad.
BOUNDS = {
    'exposure': (-3.0, 3.0, 0.0),
    'midtones': (-100.0, 100.0, 0.0),
    'contrast': (-100.0, 100.0, 0.0),
    'shadows': (-100.0, 100.0, 0.0),
    'highlights': (-100.0, 100.0, 0.0),
    'black_clip': (0.0, 20.0, 0.0),
    'white_clip': (80.0, 200.0, 100.0),
    'blacks': (0.0, 20.0, 0.0),
    'whites': (80.0, 100.0, 100.0),
    'shadow_rolloff': (0.0, 100.0, 0.0),
    'highlight_rolloff': (0.0, 100.0, 0.0),
    'warmth': (-0.60, 0.60, 0.0),
    'tint': (-0.45, 0.45, 0.0),
    'saturation': (0.0, 200.0, 100.0),
    'shadows_warmth': (-0.60, 0.60, 0.0),
    'shadows_tint': (-0.45, 0.45, 0.0),
    'midtones_warmth': (-0.60, 0.60, 0.0),
    'midtones_tint': (-0.45, 0.45, 0.0),
    'highlights_warmth': (-0.60, 0.60, 0.0),
    'highlights_tint': (-0.45, 0.45, 0.0),
    'shadow_end': (0.05, 0.60, 0.30),
    'highlight_start': (0.40, 0.95, 0.70),
    'feather': (0.02, 0.35, 0.15),
    'sharpen_amount': (0.0, 100.0, 0.0),
    'sharpen_radius': (0.4, 4.0, 1.2),
    'sharpen_threshold': (0.0, 0.25, 0.02),
    'grain_smooth': (0.0, 100.0, 0.0),
    'chroma_smooth': (0.0, 100.0, 0.0),
}

TONE_FIELDS = (
    'exposure', 'midtones', 'contrast', 'shadows', 'highlights',
    'black_clip', 'white_clip', 'blacks', 'whites',
    'shadow_rolloff', 'highlight_rolloff',
)
COLOR_FIELDS = (
    'warmth', 'tint', 'saturation',
    'shadows_warmth', 'shadows_tint',
    'midtones_warmth', 'midtones_tint',
    'highlights_warmth', 'highlights_tint',
    'shadow_end', 'highlight_start', 'feather',
)
DETAIL_FIELDS = (
    'sharpen_amount', 'sharpen_radius', 'sharpen_threshold',
    'grain_smooth', 'chroma_smooth',
)
ALL_FIELDS = TONE_FIELDS + COLOR_FIELDS + DETAIL_FIELDS

# Original Film Computer tone profile starting points (Milestone 2).
TONE_PROFILES = {
    'linear': {},
    'soft': {
        'contrast': -18.0,
        'shadows': 16.0,
        'highlights': -18.0,
        'shadow_rolloff': 24.0,
        'highlight_rolloff': 32.0,
    },
    'lab_standard': {
        'contrast': 12.0,
        'shadows': 6.0,
        'highlights': -10.0,
        'shadow_rolloff': 10.0,
        'highlight_rolloff': 22.0,
    },
    'lab_hard': {
        'contrast': 30.0,
        'shadows': -10.0,
        'highlights': 8.0,
        'black_clip': 1.5,
        'highlight_rolloff': 14.0,
    },
    'cinematic_flat': {
        'contrast': -24.0,
        'shadows': 22.0,
        'highlights': -24.0,
        'blacks': 3.5,
        'whites': 95.0,
        'shadow_rolloff': 38.0,
        'highlight_rolloff': 48.0,
    },
    'cinematic_rich': {
        'midtones': -6.0,
        'contrast': 22.0,
        'shadows': -8.0,
        'highlights': -14.0,
        'blacks': 1.5,
        'shadow_rolloff': 28.0,
        'highlight_rolloff': 42.0,
    },
}

# Explicit scanner color treatments (Milestone 3).
COLOR_TREATMENTS = {
    'original': {},
    'clean_neutrals': {
        'saturation': 96.0,
        'shadows_warmth': 0.04,
        'shadows_tint': 0.01,
        'highlights_warmth': -0.02,
    },
    'warm_portrait': {
        'warmth': 0.06,
        'tint': 0.02,
        'saturation': 104.0,
        'midtones_warmth': 0.04,
        'shadows_warmth': -0.03,
    },
    'vivid_color': {
        'saturation': 122.0,
        'midtones_warmth': 0.02,
        'highlights_warmth': 0.03,
    },
}

# Editable scanner detail presets (Milestone 5).
DETAIL_PRESETS = {
    'off': {'sharpen_amount': 0.0, 'sharpen_radius': 1.2, 'sharpen_threshold': 0.02,
            'grain_smooth': 0.0, 'chroma_smooth': 0.0},
    'gentle': {'sharpen_amount': 28.0, 'sharpen_radius': 1.0, 'sharpen_threshold': 0.025,
               'grain_smooth': 18.0, 'chroma_smooth': 24.0},
    'crisp': {'sharpen_amount': 58.0, 'sharpen_radius': 1.2, 'sharpen_threshold': 0.015,
              'grain_smooth': 10.0, 'chroma_smooth': 20.0},
}


def _check(ok, message):
    if not ok:
        raise ValueError(message)


@lru_cache(maxsize=1)
def implementation():
    h = sha256()
    for name in _IMPL_SOURCES:
        h.update((HERE / name).read_bytes())
    return h.hexdigest()


def supports_scan(material, slide_view='lab_scan'):
    """Scan adjustments apply to Reversal Lab Scan and all Negative outputs."""
    if material == 'negative':
        return True
    if material == 'reversal':
        return slide_view == 'lab_scan'
    return False


def unsupported_reason(material, slide_view='lab_scan'):
    if material == 'reversal' and slide_view == 'lightbox':
        return 'Lightbox shows the unadjusted transparency. Switch to Lab Scan to finish.'
    if material == 'neutral':
        return 'Scan finishing is disabled on Neutral.'
    if material == 'original':
        return 'Scan finishing is disabled on Original 01.'
    if material == 'instant':
        return 'Scan finishing is disabled on Instant prints.'
    return ''


def output_id(material, slide_view, effective_paper):
    if material == 'reversal':
        return slide_view
    if material == 'negative':
        return effective_paper
    return material


@dataclass(frozen=True)
class ScanFinish:
    # Tone
    exposure: float = 0.0
    midtones: float = 0.0
    contrast: float = 0.0
    shadows: float = 0.0
    highlights: float = 0.0
    black_clip: float = 0.0
    white_clip: float = 100.0
    blacks: float = 0.0
    whites: float = 100.0
    shadow_rolloff: float = 0.0
    highlight_rolloff: float = 0.0
    # Color
    warmth: float = 0.0
    tint: float = 0.0
    saturation: float = 100.0
    shadows_warmth: float = 0.0
    shadows_tint: float = 0.0
    midtones_warmth: float = 0.0
    midtones_tint: float = 0.0
    highlights_warmth: float = 0.0
    highlights_tint: float = 0.0
    shadow_end: float = 0.30
    highlight_start: float = 0.70
    feather: float = 0.15
    # Detail
    sharpen_amount: float = 0.0
    sharpen_radius: float = 1.2
    sharpen_threshold: float = 0.02
    grain_smooth: float = 0.0
    chroma_smooth: float = 0.0

    def __post_init__(self):
        for name, (lo, hi, _) in BOUNDS.items():
            val = getattr(self, name)
            _check(type(val) in (float, int) and math.isfinite(val),
                   f'Scan {name} must be a finite number')
            fval = float(val)
            object.__setattr__(self, name, fval)
            _check(lo - 1e-9 <= fval <= hi + 1e-9,
                   f'Scan {name} ({fval}) outside valid range [{lo}, {hi}]')
        _check(self.white_clip >= self.black_clip + 5.0,
               'Scan white clip must stay above black clip')
        _check(self.whites >= self.blacks + 5.0,
               'Scan output whites must stay above blacks')
        _check(self.highlight_start >= self.shadow_end + 0.05 - 1e-9,
               'Scan highlight color range must stay above shadow range')

    @property
    def has_tone_curve(self):
        return any(getattr(self, k) != BOUNDS[k][2] for k in TONE_FIELDS if k != 'exposure')

    @property
    def has_tonal_color(self):
        return any(getattr(self, k) != 0.0 for k in (
            'shadows_warmth', 'shadows_tint',
            'midtones_warmth', 'midtones_tint',
            'highlights_warmth', 'highlights_tint',
        ))

    @property
    def has_detail(self):
        return (self.sharpen_amount > 0.0 or self.grain_smooth > 0.0 or self.chroma_smooth > 0.0)

    @property
    def is_identity(self):
        return (
            self.exposure == 0.0
            and not self.has_tone_curve
            and self.warmth == 0.0
            and self.tint == 0.0
            and self.saturation == 100.0
            and not self.has_tonal_color
            and not self.has_detail
        )

    @property
    def detail_margin(self):
        pad = 0
        if self.chroma_smooth > 0.0:
            pad += 6
        if self.grain_smooth > 0.0:
            pad += 4
        if self.sharpen_amount > 0.0:
            pad += max(1, min(16, int(math.ceil(3.0 * self.sharpen_radius))))
        return pad

    def cache_key(self):
        return tuple(round(getattr(self, k), 6) for k in ALL_FIELDS)

    def taps25(self):
        """25-float vector matching Metal Pass.taps[0..24] for Tone + Color."""
        vals = [getattr(self, k) for k in (TONE_FIELDS + COLOR_FIELDS)]
        vals.extend([0.0, 0.0])
        return tuple(float(v) for v in vals)

    def params28(self):
        """28-float tuple matching fcscan::ScanParams field order."""
        return tuple(float(getattr(self, k)) for k in ALL_FIELDS)

    def as_flat_dict(self):
        return {k: getattr(self, k) for k in ALL_FIELDS}

    def as_recipe_block(self, output):
        return {
            'version': SCAN_VERSION,
            'output': output,
            'implementation_sha256': implementation(),
            'tone': {k: getattr(self, k) for k in TONE_FIELDS},
            'color': {k: getattr(self, k) for k in COLOR_FIELDS},
            'detail': {k: getattr(self, k) for k in DETAIL_FIELDS},
        }

    @classmethod
    def parse_flat(cls, data):
        if data is None:
            return None
        _check(isinstance(data, dict), 'Invalid scan settings')
        unknown = set(data) - set(ALL_FIELDS)
        _check(not unknown, f'Unknown scan controls: {sorted(unknown)}')
        return cls(**data)

    @classmethod
    def parse_recipe_block(cls, block, expected_output):
        _check(isinstance(block, dict), 'Missing scan block in v2 recipe')
        _check(block.get('version') == SCAN_VERSION, 'Unsupported scan finish version')
        _check(block.get('output') == expected_output,
               f'Scan finish output ({block.get("output")}) does not match active output ({expected_output})')
        _check(block.get('implementation_sha256') == implementation(),
               'This recipe requires a different scan finish implementation')
        tone = block.get('tone')
        color = block.get('color')
        detail = block.get('detail')
        _check(isinstance(tone, dict) and isinstance(color, dict) and isinstance(detail, dict),
               'Incomplete scan finish recipe sections')
        _check(set(tone) == set(TONE_FIELDS), 'Invalid scan tone fields in recipe')
        _check(set(color) == set(COLOR_FIELDS), 'Invalid scan color fields in recipe')
        _check(set(detail) == set(DETAIL_FIELDS), 'Invalid scan detail fields in recipe')
        merged = {}
        merged.update(tone)
        merged.update(color)
        merged.update(detail)
        return cls(**merged)

    def blend_toward(self, target, strength, fields=None):
        """Blend chosen fields cleanly from self (0%) to target (100%) in control units."""
        t = max(0.0, min(1.0, float(strength)))
        keys = ALL_FIELDS if fields is None else fields
        updates = {}
        for k in keys:
            a = getattr(self, k)
            b = getattr(target, k)
            lo, hi, _ = BOUNDS[k]
            updates[k] = max(lo, min(hi, a + (b - a) * t))
        return replace(self, **updates)


IDENTITY = ScanFinish()


def apply_tone_profile(entry: ScanFinish, profile_id: str, strength: float = 1.0) -> ScanFinish:
    _check(profile_id in TONE_PROFILES, f'Unknown tone profile: {profile_id}')
    t = max(0.0, min(1.0, float(strength)))
    if t == 0.0:
        return entry
    overrides = TONE_PROFILES[profile_id]
    # Profile values apply relative to neutral tone defaults, blended against entry edit.
    target_vals = {k: overrides.get(k, BOUNDS[k][2]) for k in TONE_FIELDS if k != 'exposure'}
    target = replace(entry, **target_vals)
    return entry.blend_toward(target, t, fields=tuple(target_vals.keys()))


def apply_color_treatment(entry: ScanFinish, treatment_id: str, strength: float = 1.0) -> ScanFinish:
    _check(treatment_id in COLOR_TREATMENTS, f'Unknown color treatment: {treatment_id}')
    t = max(0.0, min(1.0, float(strength)))
    if t == 0.0:
        return entry
    overrides = COLOR_TREATMENTS[treatment_id]
    target_vals = {k: overrides.get(k, BOUNDS[k][2]) for k in COLOR_FIELDS}
    target = replace(entry, **target_vals)
    return entry.blend_toward(target, t, fields=tuple(target_vals.keys()))


def resolve_fade_glow(entry: ScanFinish, *, fade: float = 0.0, glow: float = 0.0) -> ScanFinish:
    """Resolve linked Fade / Glow controls into explicit tone parameters."""
    fade = max(-100.0, min(100.0, float(fade)))
    glow = max(-100.0, min(100.0, float(glow)))
    updates = {}
    if fade != 0.0:
        if fade > 0.0:
            updates['blacks'] = min(20.0, entry.blacks + 0.10 * fade)
            updates['shadow_rolloff'] = min(100.0, entry.shadow_rolloff + 0.60 * fade)
        else:
            updates['blacks'] = max(0.0, entry.blacks + 0.10 * fade)
            updates['shadow_rolloff'] = max(0.0, entry.shadow_rolloff + 0.60 * fade)
            updates['black_clip'] = min(20.0, entry.black_clip + 0.04 * (-fade))
    if glow != 0.0:
        if glow > 0.0:
            updates['whites'] = max(80.0, entry.whites - 0.08 * glow)
            updates['highlight_rolloff'] = min(100.0, entry.highlight_rolloff + 0.65 * glow)
            updates['highlights'] = min(100.0, entry.highlights + 0.20 * glow)
        else:
            updates['whites'] = min(100.0, entry.whites - 0.08 * glow)
            updates['highlight_rolloff'] = max(0.0, entry.highlight_rolloff + 0.65 * glow)
            updates['highlights'] = max(-100.0, entry.highlights + 0.20 * glow)
    return replace(entry, **updates)


# --- Reference NumPy implementation (float64 math, exact match to ScanKernel.hpp) ---

def _smoothstep(e0, e1, x):
    span = e1 - e0
    if span > 1e-6:
        t = np.clip((x - e0) / span, 0.0, 1.0)
    else:
        t = np.where(x >= e1, 1.0, 0.0)
    return t * t * (3.0 - 2.0 * t)


def _gamut(rgb):
    l = np.clip(rgb @ LUMA, 0.0, 1.0)
    hi = np.max(rgb, axis=-1)
    lo = np.min(rgb, axis=-1)
    edge = np.maximum((hi - l) / np.maximum(1.0 - l, 1e-12),
                      (l - lo) / np.maximum(l, 1e-12))
    over = np.maximum(0.0, edge - 0.85)
    s = np.where(edge <= 0.85, 1.0, (0.85 + 0.15 * over / (0.15 + over)) / np.maximum(edge, 1e-12))
    return np.clip(l[..., None] + (rgb - l[..., None]) * s[..., None], 0.0, 1.0)


def _apply_balance(rgb, warmth, tint):
    kr = np.exp2(0.5 * warmth + 0.35 * tint)
    kg = np.exp2(-0.65 * tint)
    kb = np.exp2(-0.5 * warmth + 0.35 * tint)
    lw = np.maximum(WR * kr + WG * kg + WB * kb, 1e-12)
    gains = np.stack([kr / lw, kg / lw, kb / lw], axis=-1)
    y0 = rgb @ LUMA
    out = rgb * gains
    y1 = out @ LUMA
    valid = (y0 > 1e-6) & (y1 > 1e-6)
    sc = np.where(valid, np.clip(y0 / np.where(valid, y1, 1.0), 0.5, 2.0), 1.0)
    return out * sc[..., None]


def eval_tone_curve_array(y0, scan: ScanFinish):
    u = np.maximum(np.asarray(y0, dtype=np.float64), 0.0)
    if scan.black_clip > 0.0 or scan.white_clip != 100.0:
        b_in = scan.black_clip * 0.01
        w_in = scan.white_clip * 0.01
        span = max(w_in - b_in, 0.05)
        u = np.clip((u - b_in) / span, 0.0, 1.0)
    if scan.midtones != 0.0:
        gamma = 2.0 ** (-scan.midtones * 0.01)
        pos = np.maximum(u, 0.0)
        u = np.where(u <= 0.0, 0.0, np.where(u <= 1.0, np.power(pos, gamma), 1.0 + gamma * (u - 1.0)))
    if scan.contrast != 0.0:
        pivot = 0.18
        alpha = 2.0 ** (scan.contrast * 0.01)
        low_branch = pivot * np.power(np.clip(u / pivot, 0.0, 1.0), alpha)
        hi_branch = 1.0 - (1.0 - pivot) * np.power(np.clip((1.0 - u) / (1.0 - pivot), 0.0, 1.0), alpha)
        over_branch = 1.0 + (u - 1.0) * min(1.0, 1.0 / alpha)
        u = np.where(u <= 0.0, 0.0, np.where(u <= pivot, low_branch, np.where(u <= 1.0, hi_branch, over_branch)))
    if scan.shadows != 0.0 or scan.highlights != 0.0:
        sn = scan.shadows * 0.01
        hn = scan.highlights * 0.01
        t = np.sqrt(np.clip(u, 0.0, 1.0))
        if sn != 0.0:
            ks = 1.60 * sn if sn >= 0.0 else 0.82 * sn
            t = np.clip(t + ks * t * ((1.0 - t) ** 4), 0.0, 1.0)
        if hn != 0.0:
            kh = 0.82 * hn if hn >= 0.0 else 1.60 * hn
            t = np.clip(t + kh * (1.0 - t) * (t ** 4), 0.0, 1.0)
        over = 1.0 + (u - 1.0) * (1.0 + 0.5 * hn) if hn < 0.0 else u
        u = np.where(u <= 1.0, t * t, over)
    if scan.shadow_rolloff > 0.0:
        as_ = scan.shadow_rolloff * 0.01
        qs = 0.35 * as_
        t = np.clip(u / max(qs, 1e-12), 0.0, 1.0)
        m0 = 1.0 - 0.65 * as_
        toe = qs * t * (m0 + (1.0 - m0) * t * (2.0 - t))
        u = np.where((u > 0.0) & (u < qs), toe, u)
    if scan.highlight_rolloff > 0.0:
        ah = scan.highlight_rolloff * 0.01
        qh = 1.0 - 0.45 * ah
        x = np.maximum(u - qh, 0.0) / max(1.0 - qh, 1e-6)
        shd = qh + (1.0 - qh) * (x / (1.0 + ah * x))
        u = np.where(u > qh, shd, u)
    if scan.blacks > 0.0 or scan.whites < 100.0:
        b_out = scan.blacks * 0.01
        w_out = scan.whites * 0.01
        return b_out + (w_out - b_out) * np.minimum(u, 1.0)
    return u


def tonal_weights_array(y_tone, scan: ScanFinish):
    t = np.sqrt(np.clip(y_tone, 0.0, 1.0))
    f = scan.feather
    w_sh = 1.0 - _smoothstep(scan.shadow_end - f, scan.shadow_end + f, t)
    w_hi = _smoothstep(scan.highlight_start - f, scan.highlight_start + f, t)
    s = w_sh + w_hi
    w_sh = np.where(s > 1.0, w_sh / np.maximum(s, 1e-12), w_sh)
    w_hi = np.where(s > 1.0, w_hi / np.maximum(s, 1e-12), w_hi)
    w_mid = np.maximum(0.0, 1.0 - w_sh - w_hi)
    return w_sh, w_mid, w_hi


def apply_scan_reference(pregamut_rgb, scan: ScanFinish, *, apply_gamut=True):
    """Reference float64 implementation of post-development Scan Tone + Color."""
    rgb = np.asarray(pregamut_rgb, dtype=np.float64).copy()
    if scan.exposure != 0.0:
        rgb *= 2.0 ** scan.exposure
    if scan.warmth != 0.0 or scan.tint != 0.0:
        rgb = _apply_balance(rgb, scan.warmth, scan.tint)
    if scan.has_tone_curve:
        y = rgb @ LUMA
        y0 = np.maximum(y, 0.0)
        y_out = eval_tone_curve_array(y0, scan)
        b_out = scan.blacks * 0.01
        y_net = np.maximum(y_out - b_out, 0.0)
        pos = y0 > 1e-6
        ratio = np.where(pos, y_net / np.where(pos, y0, 1.0), 0.0)
        sc = np.where(ratio <= 1.5, ratio, 1.5 + (ratio - 1.5) / (1.0 + 0.35 * (ratio - 1.5)))
        rgb = np.where(pos[..., None],
                       y_out[..., None] + (rgb - y[..., None]) * sc[..., None],
                       y_out[..., None])
    if scan.has_tonal_color:
        y_tone = rgb @ LUMA
        w_sh, w_mid, w_hi = tonal_weights_array(y_tone, scan)
        we = w_sh * scan.shadows_warmth + w_mid * scan.midtones_warmth + w_hi * scan.highlights_warmth
        te = w_sh * scan.shadows_tint + w_mid * scan.midtones_tint + w_hi * scan.highlights_tint
        rgb = _apply_balance(rgb, we, te)
    if scan.saturation != 100.0:
        y = rgb @ LUMA
        s = scan.saturation * 0.01
        rgb = y[..., None] + (rgb - y[..., None]) * s
    if apply_gamut:
        rgb = _gamut(rgb)
    return rgb.astype(np.float32, copy=False)
