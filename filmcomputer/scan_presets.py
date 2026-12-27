"""Portable, strictly validated Finish Presets for Film Computer Scan.

A Finish Preset (`filmcomputer.preset.1`) carries ONLY user-selected Scan
adjustment fields, their resolved values, compatible outputs, an optional
explicit-opt-in preferred output, and schema/scan versions. It strictly excludes
photographs, source identifiers, file paths, exposure anchors, Lab Tech
evidence, subjects, locks, crops, and grain seeds.
"""
from __future__ import annotations

from dataclasses import asdict
import json
import math
from typing import Any

from .scan import SCAN_VERSION, ScanFinish

PRESET_SCHEMA = 'filmcomputer.preset.1'

FIELD_GROUPS: dict[str, tuple[str, ...]] = {
    'tone': ('exposure', 'midtones', 'contrast', 'shadows', 'highlights'),
    'advanced_tone': (
        'black_clip', 'white_clip', 'blacks', 'whites',
        'shadow_rolloff', 'highlight_rolloff',
    ),
    'color': ('warmth', 'tint', 'saturation'),
    'tonal_color': (
        'shadows_warmth', 'shadows_tint',
        'midtones_warmth', 'midtones_tint',
        'highlights_warmth', 'highlights_tint',
        'shadow_end', 'highlight_start', 'feather',
    ),
    'detail': (
        'sharpen_amount', 'sharpen_radius', 'sharpen_threshold',
        'grain_smooth', 'chroma_smooth',
    ),
}

ALL_FIELDS: tuple[str, ...] = tuple(
    f for group in FIELD_GROUPS.values() for f in group
)
ALL_FIELD_SET: frozenset[str] = frozenset(ALL_FIELDS)

VALID_OUTPUTS: frozenset[str] = frozenset((
    'lab_scan', 'endura', 'crystal_archive', 'kodak_2383', 'lab_scan_m',
))

FORBIDDEN_KEYS: frozenset[str] = frozenset((
    'source', 'sources', 'file', 'path', 'filepath', 'original', 'sha256',
    'anchor', 'exposure_anchor', 'decision', 'evidence', 'scene',
    'subject', 'subjects', 'locks', 'crop', 'seed', 'film_ev', 'print_ev',
    'manual', 'finish', 'virtual', 'stock', 'material', 'recipe',
))

FIELD_BOUNDS: dict[str, tuple[float, float]] = {
    'exposure': (-3.0, 3.0),
    'midtones': (-100.0, 100.0),
    'contrast': (-100.0, 100.0),
    'shadows': (-100.0, 100.0),
    'highlights': (-100.0, 100.0),
    'black_clip': (0.0, 20.0),
    'white_clip': (80.0, 200.0),
    'blacks': (0.0, 20.0),
    'whites': (80.0, 100.0),
    'shadow_rolloff': (0.0, 100.0),
    'highlight_rolloff': (0.0, 100.0),
    'warmth': (-0.60, 0.60),
    'tint': (-0.45, 0.45),
    'saturation': (0.0, 200.0),
    'shadows_warmth': (-0.60, 0.60),
    'shadows_tint': (-0.45, 0.45),
    'midtones_warmth': (-0.60, 0.60),
    'midtones_tint': (-0.45, 0.45),
    'highlights_warmth': (-0.60, 0.60),
    'highlights_tint': (-0.45, 0.45),
    'shadow_end': (0.10, 0.55),
    'highlight_start': (0.45, 0.90),
    'feather': (0.04, 0.35),
    'sharpen_amount': (0.0, 100.0),
    'sharpen_radius': (0.4, 3.0),
    'sharpen_threshold': (0.0, 0.15),
    'grain_smooth': (0.0, 100.0),
    'chroma_smooth': (0.0, 100.0),
}


def fields_for_groups(groups: list[str] | tuple[str, ...]) -> list[str]:
    out: list[str] = []
    for g in groups:
        if g not in FIELD_GROUPS:
            raise ValueError(f'Unknown preset field group: {g!r}')
        for f in FIELD_GROUPS[g]:
            if f not in out:
                out.append(f)
    return out


def make_preset(
    *,
    name: str,
    finish: ScanFinish,
    fields: list[str] | tuple[str, ...],
    group: str = 'General',
    compatible_outputs: list[str] | None = None,
    preferred_output: str | None = None,
    preset_id: str | None = None,
    created: str | None = None,
    modified: str | None = None,
) -> dict[str, Any]:
    clean_name = name.strip()
    if not clean_name:
        raise ValueError('Preset name must not be empty.')
    ordered_fields = [f for f in ALL_FIELDS if f in set(fields)]
    unknown = [f for f in fields if f not in ALL_FIELD_SET]
    if unknown:
        raise ValueError(f'Unknown preset fields: {unknown}')
    if not ordered_fields:
        raise ValueError('Preset must include at least one Scan field.')
    raw = asdict(finish)
    values = {f: float(raw[f]) for f in ordered_fields}
    outputs = list(compatible_outputs) if compatible_outputs is not None else sorted(VALID_OUTPUTS)
    payload: dict[str, Any] = {
        'schema': PRESET_SCHEMA,
        'id': preset_id or clean_name.lower().replace(' ', '-'),
        'name': clean_name,
        'group': (group or 'General').strip() or 'General',
        'fields': ordered_fields,
        'values': values,
        'compatible_outputs': outputs,
        'scan_version': SCAN_VERSION,
    }
    if preferred_output is not None:
        payload['preferred_output'] = preferred_output
    if created is not None:
        payload['created'] = created
    if modified is not None:
        payload['modified'] = modified
    return validate_preset(payload)


def validate_preset(data: Any) -> dict[str, Any]:
    """Validate a decoded Finish Preset dictionary strictly."""
    if not isinstance(data, dict):
        raise ValueError('Finish preset must be a JSON object.')
    forbidden = sorted(k for k in data.keys() if k in FORBIDDEN_KEYS)
    if forbidden:
        raise ValueError(f'Finish preset cannot contain source-bound keys: {", ".join(forbidden)}')
    schema = data.get('schema')
    if schema != PRESET_SCHEMA:
        raise ValueError(f'Unsupported finish preset schema: {schema!r}')
    scan_ver = data.get('scan_version')
    if not isinstance(scan_ver, int) or isinstance(scan_ver, bool) or scan_ver != SCAN_VERSION:
        raise ValueError(f'Unsupported preset scan_version: {scan_ver!r}')
    name = data.get('name')
    if not isinstance(name, str) or not name.strip():
        raise ValueError('Finish preset requires a non-empty name.')
    group = data.get('group', 'General')
    if not isinstance(group, str) or not group.strip():
        raise ValueError('Finish preset group must be a non-empty string.')
    fields = data.get('fields')
    if not isinstance(fields, list) or not fields:
        raise ValueError('Finish preset must include a non-empty fields list.')
    seen: set[str] = set()
    clean_fields: list[str] = []
    for f in fields:
        if not isinstance(f, str) or f not in ALL_FIELD_SET:
            raise ValueError(f'Unknown finish preset field: {f!r}')
        if f not in seen:
            seen.add(f)
            clean_fields.append(f)
    values = data.get('values')
    if not isinstance(values, dict):
        raise ValueError('Finish preset requires a values object.')
    extra_values = sorted(k for k in values.keys() if k not in seen)
    if extra_values:
        raise ValueError(f'Finish preset contains values outside fields: {", ".join(extra_values)}')
    clean_values: dict[str, float] = {}
    for f in clean_fields:
        if f not in values:
            raise ValueError(f'Finish preset missing value for included field {f!r}.')
        v = values[f]
        if isinstance(v, bool) or not isinstance(v, (int, float)) or not math.isfinite(float(v)):
            raise ValueError(f'Finish preset value for {f!r} must be a finite number.')
        fv = float(v)
        lo, hi = FIELD_BOUNDS[f]
        if fv < lo - 1e-6 or fv > hi + 1e-6:
            raise ValueError(f'Finish preset value {f}={fv} out of bounds [{lo}, {hi}].')
        clean_values[f] = max(lo, min(hi, fv))

    # Boundary consistency check against identity defaults for partial presets.
    base = asdict(ScanFinish())
    merged = dict(base)
    merged.update(clean_values)
    if merged['black_clip'] >= merged['white_clip'] - 1e-3:
        raise ValueError('Inverted black_clip / white_clip bounds in preset.')
    if merged['blacks'] >= merged['whites'] - 1e-3:
        raise ValueError('Inverted blacks / whites bounds in preset.')
    if merged['shadow_end'] >= merged['highlight_start'] - 1e-3:
        raise ValueError('Inverted shadow_end / highlight_start bounds in preset.')

    outputs = data.get('compatible_outputs')
    if not isinstance(outputs, list) or not outputs:
        raise ValueError('Finish preset must specify compatible_outputs.')
    clean_outputs: list[str] = []
    for o in outputs:
        if not isinstance(o, str) or o not in VALID_OUTPUTS:
            raise ValueError(f'Unknown compatible output in preset: {o!r}')
        if o not in clean_outputs:
            clean_outputs.append(o)
    preferred = data.get('preferred_output')
    if preferred is not None:
        if not isinstance(preferred, str) or preferred not in VALID_OUTPUTS:
            raise ValueError(f'Invalid preferred_output in preset: {preferred!r}')
        if preferred not in clean_outputs:
            raise ValueError('preferred_output must be listed in compatible_outputs.')

    out: dict[str, Any] = {
        'schema': PRESET_SCHEMA,
        'id': str(data.get('id') or name.strip().lower().replace(' ', '-')),
        'name': name.strip(),
        'group': group.strip(),
        'fields': clean_fields,
        'values': clean_values,
        'compatible_outputs': clean_outputs,
        'scan_version': SCAN_VERSION,
    }
    if preferred is not None:
        out['preferred_output'] = preferred
    if isinstance(data.get('created'), str):
        out['created'] = data['created']
    if isinstance(data.get('modified'), str):
        out['modified'] = data['modified']
    return out


def parse_preset_json(raw: str | bytes) -> dict[str, Any]:
    if isinstance(raw, bytes):
        raw = raw.decode('utf-8')
    return validate_preset(json.loads(raw))


def apply_preset(
    entry: ScanFinish,
    preset: dict[str, Any],
    *,
    strength: float = 1.0,
) -> ScanFinish:
    """Non-cumulatively blend only the preset's included fields against `entry`."""
    valid = validate_preset(preset)
    t = max(0.0, min(1.0, float(strength)))
    if not math.isfinite(t):
        raise ValueError('Strength must be finite.')
    base = asdict(entry)
    out = dict(base)
    for f in valid['fields']:
        b = float(base[f])
        target = float(valid['values'][f])
        blended = b + (target - b) * t
        lo, hi = FIELD_BOUNDS[f]
        out[f] = max(lo, min(hi, blended))
    if out['black_clip'] >= out['white_clip'] - 1.0:
        out['black_clip'] = max(0.0, min(out['black_clip'], out['white_clip'] - 1.0))
    if out['blacks'] >= out['whites'] - 1.0:
        out['blacks'] = max(0.0, min(out['blacks'], out['whites'] - 1.0))
    if out['shadow_end'] >= out['highlight_start'] - 0.05:
        mid = 0.5 * (out['shadow_end'] + out['highlight_start'])
        out['shadow_end'] = max(0.10, min(0.55, mid - 0.025))
        out['highlight_start'] = max(0.45, min(0.90, mid + 0.025))
    return ScanFinish(**out)


def unique_preset_name(name: str, existing_names: set[str]) -> tuple[str, bool]:
    """Return a conflict-free name (`Name (2)` etc.) if `name` already exists."""
    clean = name.strip()
    lower_existing = {n.strip().lower() for n in existing_names}
    if clean.lower() not in lower_existing:
        return clean, False
    n = 2
    while True:
        candidate = f'{clean} ({n})'
        if candidate.lower() not in lower_existing:
            return candidate, True
        n += 1
