"""Roll analysis by lighting group using existing scene evidence and pre-scan cast.

Strict invariants:
- Reuses existing `filmcomputer.scene.analyze` evidence and `scan_tools.suggest_balance`;
  never edits any fingerprinted stock or renderer module.
- Roll stock choice is treated strictly as organization, NEVER as proof of shared lighting.
- Exposure and density remain local to each frame; group balance targets Scan `warmth` & `tint` only.
- Classifies every frame as `apply`, `hold`, or `abstain`, honoring existing intent, locks,
  protections, incompatible outputs, mixed lighting, clipping, and sudden scene changes.
- Always opt-in and never automatic; accepting stores resolved per-frame Scan values so later
  group membership edits cannot alter accepted frames.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass, field
import math
from typing import Any

import numpy as np

from . import catalog, scan as scan_mod, scan_render, scan_tools, scene as scene_mod
from .darkroom import Darkroom, Recipe, Settings
from .photo import RAWS, load, resize

PROTECTED_INTENTS = frozenset(('preserve', 'silhouette'))
SUPPORTED_MATERIALS = frozenset(('reversal', 'negative'))

# Conservative thresholds aligned identically with `native/ScanLightingGroups.swift`
CHROMA_CLUSTER_DIST = 0.16        # max distance in scene chroma (w, t) to share a lighting group
SUDDEN_CHROMA_JUMP = 0.22         # adjacent frame jump flagging a sudden scene change
SUDDEN_EV_JUMP = 2.0              # adjacent frame EV jump flagging a sudden scene change
MIN_NEUTRAL_SUPPORT = 0.04        # below this -> insufficient neutrals
MIN_CONTRIBUTOR_CONF = 0.20       # minimum scene confidence to vote in group median
CLIPPED_HIGH_LIMIT = 0.18         # highlight fraction above +2 EV flagging clipped samples
DEEP_DARK_LIMIT = 0.45            # dark fraction below -3 EV flagging sparse/silhouette exposure
HOLD_EPSILON = 0.015              # already near target -> Hold instead of noisy micro-tweak
CONSERVATIVE_DAMPING = 0.80       # pull gently toward neutral without over-correcting warm mood
MAX_REFINEMENT_STEP = 0.06        # bounded per-frame residual refinement cap


@dataclass
class FrameLightEvidence:
    frame_id: str
    title: str
    material: str
    stock_id: str
    stock_name: str
    output_id: str
    output_label: str
    # Existing Scene.color + EV evidence (Rec.2020 scene-linear)
    scene_warmth: float
    scene_tint: float
    confidence: float
    support: float
    spread: float
    regional_disagreement: float
    edge_disagreement: float
    mixed: bool
    dark_fraction: float
    highlight_fraction: float
    ev_p50: float
    # Pre-scan post-development neutral correction suggested on this frame alone
    suggested_warmth: float
    suggested_tint: float
    suggest_reliable: bool
    # Current frame settings & protection state
    current_warmth: float = 0.0
    current_tint: float = 0.0
    intent: str = 'auto'
    locks: tuple[str, ...] = ()
    is_protected: bool = False
    is_virtual: bool = False
    is_individual_override: bool = False

    def as_dict(self) -> dict[str, Any]:
        d = asdict(self)
        d['locks'] = list(self.locks)
        return d


@dataclass
class LightingGroup:
    group_id: str
    name: str
    output_id: str
    member_ids: list[str]
    contributor_ids: list[str]
    excluded_ids: list[str]
    group_warmth: float
    group_tint: float
    mean_confidence: float
    is_manual: bool = False


@dataclass
class LightingProposal:
    frame_id: str
    title: str
    group_id: str
    status: str  # 'apply' | 'hold' | 'abstain'
    reason: str
    exceptions: list[str]
    current_warmth: float
    current_tint: float
    group_warmth: float
    group_tint: float
    refined_warmth: float
    refined_tint: float
    target_warmth: float
    target_tint: float
    use_refinement: bool = False
    excluded: bool = False


@dataclass
class LightingAnalysis:
    source_mode: str  # 'this_frame' | 'reference_frame' | 'lighting_group'
    groups: list[LightingGroup]
    proposals: list[LightingProposal]
    sudden_boundaries: list[str]  # frame_ids where a sudden scene jump occurred vs prior frame


def measure_frame_evidence(
    frame_id: str,
    title: str,
    source_path: str,
    settings_dict: dict[str, Any],
    *,
    frozen: dict[str, Any] | None = None,
    is_protected: bool = False,
    is_individual_override: bool = False,
    edge: int = 384,
) -> FrameLightEvidence:
    """Measure reusable scene evidence + pre-scan cast for one frame without mutating any state."""
    from pathlib import Path
    path = Path(source_path)
    is_raw = path.suffix.lower()[1:] in RAWS
    recipe = Recipe.parse(frozen) if frozen is not None else None
    cfg = Settings.parse({'assist': not is_raw, 'raw_chroma_clean': is_raw, 'raw_bradford': is_raw, **settings_dict})
    decode = recipe.settings if recipe is not None else cfg
    daylight_gate = catalog.needs_daylight_gate(cfg.stock, cfg.one_light, is_raw)
    ph = load(
        path, edge=edge,
        raw_exposure=cfg.raw_exposure, auto_exposure=cfg.auto_exposure,
        raw_profile_version=cfg.raw_profile_version,
        wide_tiff=cfg.wide_tiff, one_light=cfg.one_light, daylight_gate=daylight_gate,
        highlight_variant=cfg.highlight_variant,
        highlight_recovery=cfg.use_highlight_recovery and is_raw,
        bayer_chroma_clean_enabled=decode.use_raw_chroma_clean and is_raw,
        raw_bradford=cfg.raw_bradford,
        lens_shading_strength=cfg.lens_shading,
    )
    sc = scene_mod.analyze(ph.rgb, subject=cfg.subject)
    room = Darkroom(ph)
    rec = recipe if recipe is not None else room.resolve(cfg)

    output_id = cfg.scan_output
    can_scan = scan_mod.supports_scan(cfg.material, cfg.slide_view)
    sug_w, sug_t, sug_rel = 0.0, 0.0, False
    if can_scan:
        from dataclasses import replace as _dc_replace
        from . import preview as preview_mod
        from .framing import frame as framed
        base_rec = _dc_replace(rec, settings=_dc_replace(cfg, scan=None))
        small_rgb = ph.rgb if max(ph.rgb.shape[:2]) <= 320 else resize(ph.rgb, 280)
        if cfg.independent_variant:
            pregamut = scan_render.pregamut_variant(small_rgb, base_rec, None, lambda: None)
        else:
            t_pre = preview_mod.prepare(base_rec)
            pregamut = scan_render.pregamut_accelerated(small_rgb, base_rec.settings, t_pre, lambda: None)
        if cfg.crop is not None or cfg.geometry is not None:
            pregamut = framed(pregamut, cfg.crop, cfg.geometry)
        sug = scan_tools.suggest_balance(pregamut)
        neutral_cand = next((c for c in sug.get('candidates', []) if c.get('id') == 'neutral'), {})
        sug_w = float(neutral_cand.get('warmth', 0.0))
        sug_t = float(neutral_cand.get('tint', 0.0))
        sug_rel = not bool(sug.get('withheld', True))

    cur_scan = cfg.active_scan or scan_mod.ScanFinish()
    return FrameLightEvidence(
        frame_id=frame_id,
        title=title,
        material=cfg.material,
        stock_id=cfg.stock,
        stock_name=cfg.virtual.name if cfg.virtual else cfg.stock,
        output_id=output_id,
        output_label=output_id,
        scene_warmth=float(sc.color.warmth),
        scene_tint=float(sc.color.tint),
        confidence=float(sc.color.confidence),
        support=float(sc.color.support),
        spread=float(sc.color.spread),
        regional_disagreement=float(sc.color.regional_disagreement),
        edge_disagreement=float(sc.color.edge_disagreement),
        mixed=bool(sc.color.mixed),
        dark_fraction=float(sc.dark_fraction),
        highlight_fraction=float(sc.highlight_fraction),
        ev_p50=float(sc.quantiles[3]),
        suggested_warmth=sug_w,
        suggested_tint=sug_t,
        suggest_reliable=sug_rel,
        current_warmth=float(cur_scan.warmth),
        current_tint=float(cur_scan.tint),
        intent=cfg.intent,
        locks=tuple(cfg.locks),
        is_protected=is_protected,
        is_virtual=cfg.virtual is not None,
        is_individual_override=is_individual_override,
    )


def _clamp_wt(w: float, t: float) -> tuple[float, float]:
    return (max(-0.60, min(0.60, float(w))), max(-0.45, min(0.45, float(t))))


def _weighted_median(values: list[float], weights: list[float]) -> float:
    if not values:
        return 0.0
    pairs = sorted(zip(values, weights), key=lambda x: x[0])
    total = sum(max(1e-6, w) for _, w in pairs)
    acc = 0.0
    half = 0.5 * total
    for v, w in pairs:
        acc += max(1e-6, w)
        if acc >= half:
            return float(v)
    return float(pairs[-1][0])


def _frame_exceptions(f: FrameLightEvidence, *, sudden_jump: bool, dominant_output: str | None) -> list[str]:
    ex: list[str] = []
    if f.material not in SUPPORTED_MATERIALS or (f.material == 'reversal' and f.output_id == 'lightbox'):
        ex.append('unsupported_output')
    if dominant_output is not None and f.output_id != dominant_output:
        ex.append('different_output')
    if f.mixed or f.regional_disagreement > 0.17 or f.spread > 0.19:
        ex.append('mixed_light')
    if f.support < MIN_NEUTRAL_SUPPORT or f.confidence < MIN_CONTRIBUTOR_CONF:
        ex.append('insufficient_neutrals')
    if f.highlight_fraction > CLIPPED_HIGH_LIMIT or f.dark_fraction > DEEP_DARK_LIMIT:
        ex.append('clipped_samples')
    if sudden_jump:
        ex.append('sudden_scene_change')
    if f.intent in PROTECTED_INTENTS:
        ex.append('protected_intent')
    if len(f.locks) > 0:
        ex.append('locked_edit')
    return ex


def _is_contributor(f: FrameLightEvidence) -> bool:
    if f.material not in SUPPORTED_MATERIALS:
        return False
    if f.material == 'reversal' and f.output_id == 'lightbox':
        return False
    if f.intent in PROTECTED_INTENTS or f.is_protected or len(f.locks) > 0:
        return False
    if f.mixed or f.regional_disagreement > 0.17 or f.spread > 0.19:
        return False
    if f.support < MIN_NEUTRAL_SUPPORT or f.confidence < MIN_CONTRIBUTOR_CONF:
        return False
    if f.highlight_fraction > CLIPPED_HIGH_LIMIT or f.dark_fraction > DEEP_DARK_LIMIT:
        return False
    if not f.suggest_reliable:
        return False
    return True


def _light_distance(a: FrameLightEvidence, b: FrameLightEvidence) -> float:
    return math.hypot(a.scene_warmth - b.scene_warmth, a.scene_tint - b.scene_tint)


def _describe_light(w: float, t: float) -> str:
    if w > 0.16:
        return 'Warm / Tungsten'
    if w < -0.14:
        return 'Cool / Shade'
    if abs(t) > 0.12:
        return 'Fluorescent / Tinted'
    return 'Daylight / Neutral'


def analyze_lighting_groups(
    frames: list[FrameLightEvidence],
    *,
    source_mode: str = 'lighting_group',
    reference_id: str | None = None,
    strength: float = 1.0,
    allow_refinement: bool = False,
    manual_groups: list[list[str]] | None = None,
    excluded_ids: set[str] | None = None,
) -> LightingAnalysis:
    """Cluster selected frames by scene lighting evidence (never roll stock) and emit Apply/Hold/Abstain."""
    if not frames:
        return LightingAnalysis(source_mode=source_mode, groups=[], proposals=[], sudden_boundaries=[])
    strength = max(0.0, min(1.0, float(strength)))
    excluded = set(excluded_ids or ())
    by_id = {f.frame_id: f for f in frames}

    # 1. Detect sudden scene changes along sequence order
    sudden_boundaries: list[str] = []
    for i in range(1, len(frames)):
        prev, cur = frames[i - 1], frames[i]
        chroma_jump = _light_distance(prev, cur)
        ev_jump = abs(cur.ev_p50 - prev.ev_p50)
        if chroma_jump > SUDDEN_CHROMA_JUMP or ev_jump > SUDDEN_EV_JUMP:
            sudden_boundaries.append(cur.frame_id)
    sudden_set = set(sudden_boundaries)

    # 2. Build lighting groups (manual partitions if supplied, else scene-evidence clustering)
    raw_clusters: list[list[str]] = []
    if manual_groups is not None:
        seen: set[str] = set()
        for grp in manual_groups:
            clean = [fid for fid in grp if fid in by_id and fid not in seen]
            if clean:
                raw_clusters.append(clean)
                seen.update(clean)
        leftover = [f.frame_id for f in frames if f.frame_id not in seen]
        if leftover:
            raw_clusters.append(leftover)
    else:
        # Greedy centroid clustering partitioned by (material, output_id) and scene illuminant proximity.
        # Roll stock choice is NEVER used as evidence of shared light.
        centroids: list[tuple[str, str, float, float, list[str]]] = []  # (material, output, w, t, ids)
        for f in frames:
            placed = False
            if f.material in SUPPORTED_MATERIALS and not (f.material == 'reversal' and f.output_id == 'lightbox'):
                best_idx = -1
                best_dist = CHROMA_CLUSTER_DIST
                for idx, (mat, out, cw, ct, ids) in enumerate(centroids):
                    if mat != f.material or out != f.output_id:
                        continue
                    d = math.hypot(f.scene_warmth - cw, f.scene_tint - ct)
                    if d <= best_dist:
                        best_dist = d
                        best_idx = idx
                if best_idx >= 0:
                    mat, out, cw, ct, ids = centroids[best_idx]
                    ids.append(f.frame_id)
                    n = len(ids)
                    centroids[best_idx] = (
                        mat, out,
                        (cw * (n - 1) + f.scene_warmth) / n,
                        (ct * (n - 1) + f.scene_tint) / n,
                        ids,
                    )
                    placed = True
            if not placed:
                centroids.append((f.material, f.output_id, f.scene_warmth, f.scene_tint, [f.frame_id]))
        raw_clusters = [c[4] for c in centroids]

    # 3. Compute conservative common balance per group + per-frame Apply/Hold/Abstain proposals
    groups: list[LightingGroup] = []
    proposals: list[LightingProposal] = []
    ref_frame = by_id.get(reference_id) if reference_id else None

    for gi, member_ids in enumerate(raw_clusters):
        members = [by_id[fid] for fid in member_ids]
        # Dominant output among members (to detect different_output inside manually merged groups)
        out_counts: dict[str, int] = {}
        for m in members:
            out_counts[m.output_id] = out_counts.get(m.output_id, 0) + 1
        dom_out = max(out_counts.items(), key=lambda kv: kv[1])[0]

        contributors = [m for m in members if m.frame_id not in excluded and m.output_id == dom_out and _is_contributor(m)]
        exc_members = [m.frame_id for m in members if m.frame_id in excluded or m not in contributors]

        if contributors:
            ws = [c.suggested_warmth for c in contributors]
            ts = [c.suggested_tint for c in contributors]
            wts = [max(0.1, c.confidence) for c in contributors]
            gw, gt = _clamp_wt(
                _weighted_median(ws, wts) * CONSERVATIVE_DAMPING,
                _weighted_median(ts, wts) * CONSERVATIVE_DAMPING,
            )
            mean_conf = float(sum(c.confidence for c in contributors) / len(contributors))
            mean_sw = float(sum(c.scene_warmth for c in contributors) / len(contributors))
            mean_st = float(sum(c.scene_tint for c in contributors) / len(contributors))
        else:
            gw, gt, mean_conf = 0.0, 0.0, 0.0
            mean_sw = float(sum(m.scene_warmth for m in members) / len(members))
            mean_st = float(sum(m.scene_tint for m in members) / len(members))

        gid = f'group-{gi + 1}'
        gname = f'Group {gi + 1} · {_describe_light(mean_sw, mean_st)}'
        groups.append(LightingGroup(
            group_id=gid,
            name=gname,
            output_id=dom_out,
            member_ids=list(member_ids),
            contributor_ids=[c.frame_id for c in contributors],
            excluded_ids=exc_members,
            group_warmth=gw,
            group_tint=gt,
            mean_confidence=mean_conf,
            is_manual=manual_groups is not None,
        ))

        for m in members:
            ex = _frame_exceptions(m, sudden_jump=(m.frame_id in sudden_set), dominant_output=dom_out)
            is_exc = m.frame_id in excluded

            # Determine raw proposed (w, t) by balance source mode
            if source_mode == 'this_frame':
                base_w, base_t = _clamp_wt(m.suggested_warmth * CONSERVATIVE_DAMPING,
                                           m.suggested_tint * CONSERVATIVE_DAMPING)
            elif source_mode == 'reference_frame' and ref_frame is not None:
                base_w, base_t = ref_frame.current_warmth, ref_frame.current_tint
            else:
                base_w, base_t = gw, gt

            # Optional bounded per-frame refinement only when frame has reliable non-mixed evidence
            ref_w, ref_t = base_w, base_t
            if allow_refinement and _is_contributor(m) and m.confidence >= 0.45:
                dw = max(-MAX_REFINEMENT_STEP, min(MAX_REFINEMENT_STEP, (m.suggested_warmth * CONSERVATIVE_DAMPING - base_w) * 0.35))
                dt = max(-MAX_REFINEMENT_STEP, min(MAX_REFINEMENT_STEP, (m.suggested_tint * CONSERVATIVE_DAMPING - base_t) * 0.35))
                ref_w, ref_t = _clamp_wt(base_w + dw, base_t + dt)

            chosen_w = ref_w if allow_refinement else base_w
            chosen_t = ref_t if allow_refinement else base_t
            # Blend from current frame values by strength (0..1)
            eff_w, eff_t = _clamp_wt(
                m.current_warmth + (chosen_w - m.current_warmth) * strength,
                m.current_tint + (chosen_t - m.current_tint) * strength,
            )

            # Classify Apply / Hold / Abstain conservatively
            status = 'apply'
            reason = f'Conservative balance from {len(contributors)} agreeing frame(s)'

            if 'unsupported_output' in ex:
                status = 'abstain'
                reason = 'Output does not support Scan (or untouched Lightbox)'
            elif is_exc:
                status = 'hold'
                reason = 'Manually excluded from group balance'
            elif m.is_protected or m.is_virtual or m.is_individual_override:
                status = 'hold'
                reason = 'Protected frame or custom stock override'
            elif 'locked_edit' in ex:
                status = 'hold'
                reason = 'Lab Tech lock active on frame'
            elif 'protected_intent' in ex:
                status = 'hold'
                reason = f'Protected {m.intent} intent preserved'
            elif 'different_output' in ex and source_mode == 'lighting_group':
                status = 'abstain'
                reason = f'Different output ({m.output_id} vs {dom_out})'
            elif source_mode == 'reference_frame' and ref_frame is None:
                status = 'abstain'
                reason = 'No reference frame selected'
            elif source_mode == 'reference_frame' and ref_frame is not None and ref_frame.material != m.material:
                status = 'abstain'
                reason = f'Incompatible material vs reference ({m.material} vs {ref_frame.material})'
            elif source_mode == 'lighting_group' and len(contributors) < 2:
                status = 'abstain'
                reason = 'Need at least 2 agreeing frames for lighting-group consensus'
            elif source_mode == 'lighting_group' and mean_conf < 0.25:
                status = 'abstain'
                reason = 'Low group neutral confidence'
            elif 'mixed_light' in ex:
                status = 'abstain'
                reason = 'Mixed or conflicting light detected'
            elif 'clipped_samples' in ex:
                status = 'abstain'
                reason = 'Clipped highlights or deep darks limit reliable balance'
            elif source_mode == 'this_frame' and (not m.suggest_reliable or 'insufficient_neutrals' in ex):
                status = 'abstain'
                reason = 'Insufficient neutral evidence on this frame'
            elif abs(eff_w - m.current_warmth) < HOLD_EPSILON and abs(eff_t - m.current_tint) < HOLD_EPSILON:
                status = 'hold'
                reason = 'Already within neutral tolerance of target'

            if status != 'apply':
                eff_w, eff_t = m.current_warmth, m.current_tint

            proposals.append(LightingProposal(
                frame_id=m.frame_id,
                title=m.title,
                group_id=gid,
                status=status,
                reason=reason,
                exceptions=ex,
                current_warmth=m.current_warmth,
                current_tint=m.current_tint,
                group_warmth=base_w,
                group_tint=base_t,
                refined_warmth=ref_w,
                refined_tint=ref_t,
                target_warmth=eff_w,
                target_tint=eff_t,
                use_refinement=allow_refinement,
                excluded=is_exc,
            ))

    return LightingAnalysis(
        source_mode=source_mode,
        groups=groups,
        proposals=proposals,
        sudden_boundaries=sudden_boundaries,
    )
