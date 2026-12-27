"""Selective synchronization, relative adjustments, reference matching, and group undo rules.

Mirrors `native/ScanBatch.swift` identically for automated Python verification and
cross-platform consistency. Never modifies fingerprinted stock/renderer files.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass, field
import hashlib
import json
import math
from typing import Any

from .scan import ScanFinish
from .scan_presets import ALL_FIELDS, ALL_FIELD_SET, FIELD_BOUNDS, FIELD_GROUPS

PROTECTED_INTENTS = frozenset(('preserve', 'silhouette'))
SUPPORTED_MATERIALS = frozenset(('reversal', 'negative'))
NEGATIVE_OUTPUTS = frozenset(('endura', 'crystal_archive', 'kodak_2383', 'lab_scan_m'))


@dataclass(frozen=True)
class FrameState:
    frame_id: str
    material: str
    stock_id: str
    output_id: str
    scan: ScanFinish = field(default_factory=ScanFinish)
    intent: str = 'auto'
    locks: tuple[str, ...] = ()
    virtual: bool = False
    individual: bool = False
    film_ev: float = 0.0
    print_ev: float = 0.0
    crop: tuple[float, float, float, float] | None = None
    seed: int = 137

    def revision(self) -> str:
        payload = {
            'material': self.material,
            'stock_id': self.stock_id,
            'output_id': self.output_id,
            'scan': asdict(self.scan),
            'intent': self.intent,
            'locks': list(self.locks),
            'virtual': self.virtual,
            'individual': self.individual,
            'film_ev': self.film_ev,
            'print_ev': self.print_ev,
            'crop': list(self.crop) if self.crop else None,
            'seed': self.seed,
        }
        return hashlib.sha256(json.dumps(payload, sort_keys=True).encode()).hexdigest()[:16]


@dataclass
class ProtectionPolicy:
    protect_stock_overrides: bool = True
    protect_locks: bool = True
    protect_preserve_silhouette: bool = True
    protected_frames: set[str] = field(default_factory=set)
    protected_groups: dict[str, set[str]] = field(default_factory=dict)


@dataclass(frozen=True)
class FieldLimit:
    field: str
    requested: float
    effective: float


@dataclass
class FrameProposal:
    frame_id: str
    start_revision: str
    before_scan: ScanFinish
    after_scan: ScanFinish
    before_output: str
    after_output: str
    outcome: str  # 'changed' | 'unchanged' | 'limited' | 'skipped'
    skip_reason: str | None = None
    protected_fields: list[str] = field(default_factory=list)
    limited_fields: list[FieldLimit] = field(default_factory=list)
    excluded: bool = False


def _enforce_bounds(d: dict[str, float]) -> None:
    if d['black_clip'] >= d['white_clip'] - 1.0:
        d['black_clip'] = max(0.0, min(d['black_clip'], d['white_clip'] - 1.0))
    if d['blacks'] >= d['whites'] - 1.0:
        d['blacks'] = max(0.0, min(d['blacks'], d['whites'] - 1.0))
    if d['shadow_end'] >= d['highlight_start'] - 0.05:
        mid = 0.5 * (d['shadow_end'] + d['highlight_start'])
        d['shadow_end'] = max(0.10, min(0.55, mid - 0.025))
        d['highlight_start'] = max(0.45, min(0.90, mid + 0.025))


def _check_frame_protection(
    target: FrameState,
    policy: ProtectionPolicy,
    *,
    source_material: str | None = None,
) -> tuple[str | None, set[str]]:
    if target.material not in SUPPORTED_MATERIALS:
        return f'Material {target.material!r} does not support Scan.', set()
    if target.material == 'reversal' and target.output_id == 'lightbox':
        return 'Slide is on untouched Lightbox viewing reference.', set()
    if source_material is not None and source_material != target.material:
        return f'Incompatible material ({target.material} vs {source_material}).', set()
    if target.frame_id in policy.protected_frames:
        return 'Frame is protected.', set()
    if policy.protect_stock_overrides and (target.virtual or target.individual):
        return 'Protected custom/override stock.', set()
    if policy.protect_locks and len(target.locks) > 0:
        return 'Protected locked edit.', set()
    if policy.protect_preserve_silhouette and target.intent in PROTECTED_INTENTS:
        return f'Protected {target.intent} intent.', set()

    blocked_fields: set[str] = set()
    for g in policy.protected_groups.get(target.frame_id, set()):
        blocked_fields.update(FIELD_GROUPS.get(g, ()))
    return None, blocked_fields


def propose_batch(
    *,
    action: str,  # 'paste' | 'sync' | 'adjust' | 'match_reference'
    targets: list[FrameState],
    policy: ProtectionPolicy,
    source_scan: ScanFinish | None = None,
    source_material: str | None = None,
    source_output: str | None = None,
    fields: list[str] | tuple[str, ...] | None = None,
    deltas: dict[str, float] | None = None,
    include_output: bool = False,
) -> list[FrameProposal]:
    if action not in ('paste', 'sync', 'adjust', 'match_reference'):
        raise ValueError(f'Unknown batch action: {action!r}')
    selected_fields = list(ALL_FIELDS) if fields is None else [f for f in fields if f in ALL_FIELD_SET]
    proposals: list[FrameProposal] = []

    for t in targets:
        rev = t.revision()
        skip, blocked = _check_frame_protection(
            t, policy,
            source_material=source_material if action == 'match_reference' else None,
        )
        if skip is not None:
            proposals.append(FrameProposal(
                frame_id=t.frame_id, start_revision=rev,
                before_scan=t.scan, after_scan=t.scan,
                before_output=t.output_id, after_output=t.output_id,
                outcome='skipped', skip_reason=skip,
            ))
            continue

        before_dict = asdict(t.scan)
        after_dict = dict(before_dict)
        protected_hit: list[str] = []
        limited: list[FieldLimit] = []
        after_output = t.output_id

        if action in ('paste', 'sync', 'match_reference'):
            if source_scan is None:
                raise ValueError(f'{action} requires source_scan')
            src_dict = asdict(source_scan)
            apply_fields = list(ALL_FIELDS) if action == 'match_reference' else selected_fields
            for f in apply_fields:
                if f in blocked:
                    protected_hit.append(f)
                    continue
                after_dict[f] = float(src_dict[f])
            if action == 'match_reference' and include_output and source_output is not None:
                if t.material == 'negative' and source_output in NEGATIVE_OUTPUTS:
                    after_output = source_output
        elif action == 'adjust':
            for f, delta in (deltas or {}).items():
                if f not in ALL_FIELD_SET:
                    continue
                if f in blocked:
                    protected_hit.append(f)
                    continue
                if not math.isfinite(delta):
                    continue
                req = float(before_dict[f]) + float(delta)
                lo, hi = FIELD_BOUNDS[f]
                eff = max(lo, min(hi, req))
                if abs(eff - req) > 1e-6:
                    limited.append(FieldLimit(field=f, requested=req, effective=eff))
                after_dict[f] = eff

        _enforce_bounds(after_dict)
        after_scan = ScanFinish(**after_dict)
        changed = (after_scan != t.scan) or (after_output != t.output_id)
        if not changed:
            outcome = 'unchanged'
        elif limited:
            outcome = 'limited'
        else:
            outcome = 'changed'
        proposals.append(FrameProposal(
            frame_id=t.frame_id, start_revision=rev,
            before_scan=t.scan, after_scan=after_scan,
            before_output=t.output_id, after_output=after_output,
            outcome=outcome,
            protected_fields=protected_hit,
            limited_fields=limited,
        ))
    return proposals


@dataclass
class BatchUndoOp:
    label: str
    deltas: list[tuple[str, FrameState, FrameState]]  # (frame_id, before, after)


def apply_proposal(
    frames: dict[str, FrameState],
    proposals: list[FrameProposal],
    label: str,
) -> tuple[BatchUndoOp | None, list[str]]:
    """Recheck frozen revisions before applying; commit atomically as one undoable op."""
    stale: list[str] = []
    for p in proposals:
        if p.excluded or p.outcome in ('skipped', 'unchanged'):
            continue
        cur = frames.get(p.frame_id)
        if cur is None or cur.revision() != p.start_revision:
            stale.append(p.frame_id)
    if stale:
        return None, stale

    deltas: list[tuple[str, FrameState, FrameState]] = []
    for p in proposals:
        if p.excluded or p.outcome in ('skipped', 'unchanged'):
            continue
        before = frames[p.frame_id]
        after = FrameState(
            frame_id=before.frame_id,
            material=before.material,
            stock_id=before.stock_id,
            output_id=p.after_output,
            scan=p.after_scan,
            intent=before.intent,
            locks=before.locks,
            virtual=before.virtual,
            individual=before.individual,
            film_ev=before.film_ev,
            print_ev=before.print_ev,
            crop=before.crop,
            seed=before.seed,
        )
        frames[p.frame_id] = after
        deltas.append((p.frame_id, before, after))
    return (BatchUndoOp(label=label, deltas=deltas) if deltas else None), []


def undo_batch(frames: dict[str, FrameState], op: BatchUndoOp) -> list[str]:
    """Undo a batch op in one step while preserving any frame with newer unrelated edits."""
    preserved_newer: list[str] = []
    for fid, before, after in op.deltas:
        cur = frames.get(fid)
        if cur is None:
            continue
        if cur.revision() == after.revision():
            frames[fid] = before
        else:
            preserved_newer.append(fid)
    return preserved_newer


def redo_batch(frames: dict[str, FrameState], op: BatchUndoOp) -> list[str]:
    """Redo a batch op in one step while preserving any frame modified independently."""
    preserved_newer: list[str] = []
    for fid, before, after in op.deltas:
        cur = frames.get(fid)
        if cur is None:
            continue
        if cur.revision() == before.revision():
            frames[fid] = after
        else:
            preserved_newer.append(fid)
    return preserved_newer
