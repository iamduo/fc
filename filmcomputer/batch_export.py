"""Atomic batch export, safe naming, collision handling, paired proofs, and failure recovery.

Strict invariants:
- Freezes committed edits and source SHA-256 identity at queue time; editing frames after
  queuing never alters queued items.
- Sanitizes every filename component; never overwrites originals; checks both image and
  `.film.json` sidecar paths (plus intra-batch same-named originals) before publishing.
- Renders through temporary files in the destination folder, validates every requested pair,
  and publishes atomically via `os.replace`.
- Cancellation preserves already-published pairs, cleans incomplete temp files, and leaves
  remaining/failed items retryable from their frozen snapshots.
- Disabling recipes writes images ONLY (zero `.film.json` sidecars).
"""
from __future__ import annotations

from dataclasses import dataclass, field, replace
import errno
import json
import os
from pathlib import Path
import re
import uuid
from typing import Any, Callable

from . import catalog, darkroom, photo as photo_mod, scan as scan_mod, variants

INVALID_NAME_RE = re.compile(r'[^A-Za-z0-9._-]+')

FORMAT_EXTENSIONS = {
    'jpeg': '.jpg',
    'png16': '.png',
    'tiff16': '.tif',
}


def sanitize_component(value: str | None, fallback: str = '') -> str:
    """Sanitize a filename token so path traversal or invalid characters are impossible."""
    text = (value or '').strip()
    text = text.replace('/', '-').replace('\\', '-').replace(':', '-')
    text = INVALID_NAME_RE.sub('-', text)
    text = re.sub(r'-{2,}', '-', text).strip('.-_')
    if len(text) > 64:
        text = text[:64].rstrip('.-_')
    return text or fallback


def format_stem(
    *,
    source_name: str,
    roll_name: str | None,
    frame_number: int | None,
    stock_name: str,
    output_name: str,
    proof_name: str | None = None,
    template: str = '{roll}-{frame}-{stock}-{output}',
    suffix: str = '',
) -> str:
    tokens = {
        'source': sanitize_component(Path(source_name).stem, 'photo'),
        'roll': sanitize_component(roll_name, ''),
        'frame': f'{frame_number:02d}' if frame_number is not None else sanitize_component(Path(source_name).stem, '01'),
        'stock': sanitize_component(stock_name, 'film'),
        'output': sanitize_component(output_name, 'print'),
        'proof': sanitize_component(proof_name, ''),
    }
    raw = template
    for k, v in tokens.items():
        raw = raw.replace('{' + k + '}', v)
    if proof_name and '{proof}' not in template:
        p = tokens['proof']
        if p:
            raw = f'{raw}-{p}'
    if suffix:
        raw = f'{raw}-{sanitize_component(suffix)}'
    stem = sanitize_component(raw, 'export')
    return stem


def resolve_safe_destination(
    destination_dir: Path,
    stem: str,
    ext: str,
    *,
    include_recipe: bool,
    collision_policy: str = 'numbered_copy',  # 'numbered_copy' | 'skip'
    reserved_paths: set[Path] | None = None,
    protected_originals: set[Path] | None = None,
) -> tuple[Path | None, Path | None, str | None]:
    """Resolve non-colliding image & optional sidecar destinations without ever overwriting originals."""
    reserved = reserved_paths if reserved_paths is not None else set()
    originals = {p.resolve() for p in (protected_originals or set())}
    dest_dir = destination_dir.expanduser().resolve()

    def candidate_paths(index: int) -> tuple[Path, Path | None]:
        name = f'{stem}{ext}' if index == 1 else f'{stem}-{index}{ext}'
        img_p = (dest_dir / name).resolve()
        side_p = (dest_dir / (name + '.film.json')).resolve() if include_recipe else None
        return img_p, side_p

    def collides(img_p: Path, side_p: Path | None) -> bool:
        if img_p in originals or img_p in reserved or img_p.exists():
            return True
        if side_p is not None and (side_p in originals or side_p in reserved or side_p.exists()):
            return True
        return False

    img_1, side_1 = candidate_paths(1)
    if not collides(img_1, side_1):
        reserved.add(img_1)
        if side_1 is not None:
            reserved.add(side_1)
        return img_1, side_1, None

    if collision_policy == 'skip':
        return None, None, f'Destination already exists: {img_1.name}'

    n = 2
    while True:
        img_n, side_n = candidate_paths(n)
        if not collides(img_n, side_n):
            reserved.add(img_n)
            if side_n is not None:
                reserved.add(side_n)
            return img_n, side_n, None
        n += 1


@dataclass
class BatchExportSetup:
    """Reusable export preferences for 'Repeat last export setup' (excludes source & destination)."""
    fmt: str = 'png16'  # 'jpeg' | 'png16' | 'tiff16'
    accelerated: bool = True
    include_recipes: bool = True
    include_unadjusted_pair: bool = False
    template: str = '{source}-{stock}-{output}'
    collision_policy: str = 'numbered_copy'  # 'numbered_copy' | 'skip'
    output_edge: int = 0
    jpeg_quality: int = 96
    preserve_metadata: bool = True


@dataclass
class FrozenExportItem:
    item_id: str
    source_path: Path
    expected_sha256: str | None
    settings: darkroom.Settings
    frozen_recipe: dict[str, Any] | None
    stock_name: str
    output_name: str
    roll_name: str | None = None
    frame_number: int | None = None
    proof_name: str | None = None
    status: str = 'pending'  # 'pending' | 'running' | 'completed' | 'skipped' | 'cancelled' | 'failed'
    failure_kind: str | None = None
    message: str = ''
    written_files: list[Path] = field(default_factory=list)


def classify_error(exc: Exception) -> tuple[str, str]:
    if isinstance(exc, FileNotFoundError):
        return 'missing_original', str(exc)
    if isinstance(exc, PermissionError):
        return 'permission_denied', str(exc)
    if isinstance(exc, OSError):
        if exc.errno == errno.ENOSPC:
            return 'disk_full', 'Destination volume is out of disk space.'
        if exc.errno in (errno.EACCES, errno.EPERM, errno.EROFS):
            return 'permission_denied', f'Destination folder access denied: {exc}'
    msg = str(exc)
    if 'SOURCE_IDENTITY_CHANGED' in msg:
        return 'source_identity_changed', msg.replace('SOURCE_IDENTITY_CHANGED:', '').strip()
    if 'UNAVAILABLE_STOCK_PACK' in msg or 'variant' in msg.lower():
        return 'unavailable_stock_pack', msg.replace('UNAVAILABLE_STOCK_PACK:', '').strip()
    return 'render_failed', msg


def _cleanup_temps(paths: list[Path]) -> None:
    for p in paths:
        try:
            if p.exists():
                p.unlink()
        except OSError:
            pass


def atomic_export_single(
    *,
    source_path: Path,
    target_path: Path,
    settings: darkroom.Settings,
    frozen_recipe: dict[str, Any] | None = None,
    expected_sha256: str | None = None,
    accelerated: bool = True,
    include_recipe: bool = True,
    output_edge: int = 0,
    jpeg_quality: int = 96,
    preserve_metadata: bool = True,
    cancel_check: Callable[[], bool] | None = None,
) -> tuple[Path, Path | None]:
    """Validate source identity & stock pack, render to temp files, validate pair, and publish atomically."""
    if cancel_check and cancel_check():
        raise InterruptedError('Export cancelled.')
    if not source_path.is_file():
        raise FileNotFoundError(f'Missing original photograph: {source_path.name}')
    if expected_sha256:
        actual_sha = photo_mod.sha256(source_path)
        if actual_sha != expected_sha256:
            raise RuntimeError(
                f'SOURCE_IDENTITY_CHANGED: Original ‘{source_path.name}’ changed since queuing. '
                'Select the original file before retrying.'
            )
    if settings.stock_variant:
        if variants.variant_pack(settings.stock_variant) is None:
            raise RuntimeError(f'UNAVAILABLE_STOCK_PACK: Required stock variant ‘{settings.stock_variant}’ is unavailable.')

    dest_dir = target_path.parent
    if not dest_dir.exists():
        dest_dir.mkdir(parents=True, exist_ok=True)
    if not os.access(dest_dir, os.W_OK):
        raise PermissionError(f'No write permission for destination folder {dest_dir}.')

    # Never overwrite original!
    if target_path.resolve() == source_path.resolve():
        raise RuntimeError('Refusing to overwrite original photograph.')

    token = uuid.uuid4().hex[:10]
    tmp_img = dest_dir / f'.fc-tmp-{token}-{target_path.name}'
    tmp_side = dest_dir / f'.fc-tmp-{token}-{target_path.name}.film.json'
    final_side = target_path.with_name(target_path.name + '.film.json')
    temps = [tmp_img, tmp_side]

    try:
        is_raw = source_path.suffix.lower()[1:] in photo_mod.RAWS
        daylight_gate = catalog.needs_daylight_gate(settings.stock, settings.one_light, is_raw)
        use_hr = settings.use_highlight_recovery and is_raw
        if frozen_recipe is not None:
            parsed = darkroom.Recipe.parse(frozen_recipe)
            settings = replace(settings, raw_chroma_clean=parsed.settings.raw_chroma_clean,
                               raw_noise_version=parsed.settings.raw_noise_version,
                               bayer_chroma_clean=parsed.settings.bayer_chroma_clean,
                               raw_bradford=parsed.settings.raw_bradford,
                               lens_shading=parsed.settings.lens_shading)
            if parsed.scene_wb is not None:
                daylight_gate = True
            ph = photo_mod.load(
                source_path, edge=0, anchor=parsed.anchor, expected=expected_sha256,
                raw_exposure=settings.raw_exposure, auto_exposure=settings.auto_exposure,
                raw_profile_version=settings.raw_profile_version,
                wide_tiff=settings.wide_tiff, one_light=settings.one_light, daylight_gate=daylight_gate,
                highlight_variant=settings.highlight_variant,
                highlight_recovery=use_hr,
                raw_noise_version=settings.raw_noise_mode if is_raw else 0,
                raw_bradford=settings.raw_bradford,
                lens_shading_strength=settings.lens_shading,
            )
            rec = replace(parsed, settings=settings, model=settings.renderer_for(parsed.scene_wb))
        else:
            ph = photo_mod.load(
                source_path, edge=0,
                raw_exposure=settings.raw_exposure, auto_exposure=settings.auto_exposure,
                raw_profile_version=settings.raw_profile_version,
                wide_tiff=settings.wide_tiff, one_light=settings.one_light, daylight_gate=daylight_gate,
                highlight_variant=settings.highlight_variant,
                highlight_recovery=use_hr,
                raw_noise_version=settings.raw_noise_mode if is_raw else 0,
                raw_bradford=settings.raw_bradford,
                lens_shading_strength=settings.lens_shading,
            )
            rec = darkroom.Darkroom(ph).resolve(settings)

        if cancel_check and cancel_check():
            raise InterruptedError('Export cancelled.')

        darkroom.export(rec, ph, tmp_img, output_edge=output_edge, jpeg_quality=jpeg_quality,
                        preserve_metadata=preserve_metadata, accelerated=accelerated, sidecar=include_recipe)

        if cancel_check and cancel_check():
            raise InterruptedError('Export cancelled.')

        # Validate rendered pair BEFORE atomic publish
        if not tmp_img.is_file() or tmp_img.stat().st_size == 0:
            raise RuntimeError('Rendered output file is empty or missing.')
        if include_recipe:
            if not tmp_side.is_file() or tmp_side.stat().st_size == 0:
                raise RuntimeError('Requested recipe sidecar is empty or missing.')
            raw_side = json.loads(tmp_side.read_text())
            parsed_side = darkroom.Recipe.parse(raw_side)
            if parsed_side.source != ph.digest:
                raise RuntimeError('Sidecar SHA-256 verification failed.')
        else:
            # Ensure no sidecar was left behind when recipes are disabled
            if tmp_side.exists():
                tmp_side.unlink()

        # Publish atomically
        os.replace(tmp_img, target_path)
        if include_recipe:
            os.replace(tmp_side, final_side)
            return target_path, final_side
        return target_path, None
    except Exception:
        _cleanup_temps(temps)
        raise


def freeze_export_item(
    *,
    item_id: str,
    source_path: Path,
    settings: darkroom.Settings,
    frozen_recipe: dict[str, Any] | None = None,
    stock_name: str,
    output_name: str,
    roll_name: str | None = None,
    frame_number: int | None = None,
    proof_name: str | None = None,
) -> FrozenExportItem:
    """Freeze a queued export item immediately (capturing source SHA-256 if reachable)."""
    sha = photo_mod.sha256(source_path) if source_path.is_file() else None
    return FrozenExportItem(
        item_id=item_id,
        source_path=source_path,
        expected_sha256=sha,
        settings=settings,
        frozen_recipe=json.loads(json.dumps(frozen_recipe)) if frozen_recipe is not None else None,
        stock_name=stock_name,
        output_name=output_name,
        roll_name=roll_name,
        frame_number=frame_number,
        proof_name=proof_name,
    )


def run_batch_export(
    items: list[FrozenExportItem],
    destination_dir: Path,
    setup: BatchExportSetup,
    *,
    cancel_check: Callable[[], bool] | None = None,
    only_unfinished: bool = False,
) -> dict[str, Any]:
    """Execute or retry a frozen batch export queue atomically with per-frame recovery."""
    ext = FORMAT_EXTENSIONS.get(setup.fmt, '.png')
    reserved: set[Path] = set()
    protected_originals = {it.source_path for it in items if it.source_path.exists()}

    # Pre-reserve paths already completed in an earlier partial run so retries never collide with them
    for it in items:
        if it.status == 'completed':
            for p in it.written_files:
                reserved.add(p.resolve())

    for it in items:
        if only_unfinished and it.status in ('completed', 'skipped'):
            continue
        if cancel_check and cancel_check():
            it.status = 'cancelled'
            it.message = 'Cancelled before starting; ready to retry.'
            continue

        it.status = 'running'
        it.failure_kind = None
        it.message = ''
        written: list[Path] = []
        try:
            variants_to_render: list[tuple[darkroom.Settings, str]] = []
            if setup.include_unadjusted_pair and it.settings.active_scan is not None:
                unadj_settings = replace(it.settings, scan=None)
                variants_to_render.append((unadj_settings, 'unadjusted'))
                variants_to_render.append((it.settings, 'finished'))
            else:
                variants_to_render.append((it.settings, ''))

            skipped_any = False
            for cfg_i, suf in variants_to_render:
                stem = format_stem(
                    source_name=it.source_path.name,
                    roll_name=it.roll_name,
                    frame_number=it.frame_number,
                    stock_name=it.stock_name,
                    output_name=it.output_name,
                    proof_name=it.proof_name,
                    template=setup.template,
                    suffix=suf,
                )
                target_img, _, skip_reason = resolve_safe_destination(
                    destination_dir, stem, ext,
                    include_recipe=setup.include_recipes,
                    collision_policy=setup.collision_policy,
                    reserved_paths=reserved,
                    protected_originals=protected_originals,
                )
                if target_img is None:
                    skipped_any = True
                    it.status = 'skipped'
                    it.message = skip_reason or 'Skipped existing destination.'
                    break

                pub_img, pub_side = atomic_export_single(
                    source_path=it.source_path,
                    target_path=target_img,
                    settings=cfg_i,
                    frozen_recipe=it.frozen_recipe,
                    expected_sha256=it.expected_sha256,
                    accelerated=setup.accelerated and cfg_i.virtual is None,
                    include_recipe=setup.include_recipes,
                    output_edge=setup.output_edge,
                    jpeg_quality=setup.jpeg_quality,
                    preserve_metadata=setup.preserve_metadata,
                    cancel_check=cancel_check,
                )
                written.append(pub_img)
                if pub_side is not None:
                    written.append(pub_side)

            if not skipped_any:
                it.written_files = written
                it.status = 'completed'
                it.message = f'Exported {len([p for p in written if not p.name.endswith(".film.json")])} image(s).'
        except InterruptedError:
            it.status = 'cancelled'
            it.message = 'Interrupted; incomplete temp files cleaned. Ready to retry.'
        except Exception as exc:
            kind, msg = classify_error(exc)
            it.status = 'failed'
            it.failure_kind = kind
            it.message = msg

    return {
        'completed': sum(1 for it in items if it.status == 'completed'),
        'skipped': sum(1 for it in items if it.status == 'skipped'),
        'failed': sum(1 for it in items if it.status == 'failed'),
        'cancelled': sum(1 for it in items if it.status == 'cancelled'),
        'pending': sum(1 for it in items if it.status == 'pending'),
    }
