"""Private, source-checked proofs. Keep linear layer exposures and developed dyes separate."""
from __future__ import annotations

from dataclasses import asdict, replace
from hashlib import sha256
import json

import numpy as np

from filmcomputer import photo
from . import chemistry as chem, exposure, negative
from .identity import capture, identity, printer_reference, project, texture

SCHEMA = "filmcomputer.800t-research.1"
OUTPUTS = (".json", ".tif", ".jpg", ".cmy.npy", ".field.npy")


def destination(base):
    if base.suffix or not base.name:
        raise ValueError("Use a new output name without an extension")
    base.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    if any(base.with_suffix(ext).exists() for ext in OUTPUTS):
        raise FileExistsError(f"Preserve prior proofs. Choose another output stem than {base.name}.")


def archive(base, data, suffix, meta):
    path = base.with_suffix(suffix)
    with path.open("xb") as f:
        np.save(f, data, allow_pickle=False)
    meta["files"][suffix] = photo.sha256(path)


def signature(meta):
    payload = {k: v for k, v in meta.items() if k != "metadata_sha256"}
    return sha256(json.dumps(payload, sort_keys=True, allow_nan=False).encode()).hexdigest()


def print_reference(meta, timing):
    if not 0 <= timing <= 1:
        raise ValueError("Printer timing must lie in [0,1]")
    if meta["input"]["kind"] == "shared":
        reference = exposure.timing(meta["scene_wb"], timing)
    else:
        reference = chem.REFERENCE + timing * np.log10(meta["input"]["neutral_exposure"])
    reference = printer_reference(meta["version"], reference)
    if reference.shape != (3,) or not np.all(np.isfinite(reference)):
        raise ValueError("Invalid print reference")
    return reference


def finish(base, dye, meta, timing):
    reference = print_reference(meta, timing)
    proof = project(dye, reference, meta["pitch_um"], meta["version"])
    meta.update(timing=timing, print_reference=reference.tolist())
    meta["outside_srgb"] = float(np.mean(np.any((proof < 0.) | (proof > 1.), axis=2)))
    # The negative remains unbounded by the display. Only proof encoding
    # clips the D50 print to sRGB, after integrating both spectral stages.
    photo.write_image(base.with_suffix(".tif"), proof)
    photo.write_image(base.with_suffix(".jpg"), photo.resize(proof, 2400))
    for ext in (".tif", ".jpg"):
        meta["files"][ext] = photo.sha256(base.with_suffix(ext))
    meta["metadata_sha256"] = signature(meta)
    with base.with_suffix(".json").open("x") as f:
        json.dump(meta, f, allow_nan=False, indent=2)
        f.write("\n")
    return meta


def render(path, base, *, edge=0, settings=None, timing=.4, revision=6,
           keep=False, adapter=None, sensor_noise=False):
    destination(base)
    if not 0 <= timing <= 1.:
        raise ValueError("Printer timing must lie in [0,1]")
    if settings is None:
        settings = negative.Settings()
    model = identity(revision)
    # Preserve the unfiltered control for this independent sensor experiment.
    source = photo.load(path, edge=edge, daylight_gate=True, bayer_chroma_clean_enabled=False)
    if sensor_noise:
        from .sensor import preprocess
        source, preprocessing = preprocess(source)
    scene_wb = source.info.get("scene_wb")
    if adapter is None:
        rgb, table = source.rgb, None
        description = dict(kind="shared", gate=source.info["profile"])
    else:
        rgb, table, description = adapter(source, settings)
        if rgb.shape != source.rgb.shape:
            raise ValueError("Mismatched demosaic dimensions")
    shape = list(rgb.shape)
    pitch = settings.gate_mm * 1000. / max(shape[:2])
    meta = dict(schema=SCHEMA, source_sha256=source.digest, anchor_ev=source.anchor,
                input_version=photo.INPUT_VERSION, input=description, scene_wb=scene_wb,
                shape=shape, pitch_um=pitch, settings=asdict(settings), version=revision,
                files={}, action="develop", **model)
    if sensor_noise:
        meta["preprocessing"] = preprocessing
    if settings.filter_code:
        meta["filter_sha256"] = exposure.GLASS["glass.csv"][0]
    del source
    field = capture(revision).expose(rgb, pitch, settings, table)
    del rgb
    if keep:
        archive(base, field, ".field.npy", meta)
    dye = negative.develop(field, pitch, settings, texture=texture(revision))
    del field
    if keep:
        archive(base, dye, ".cmy.npy", meta)
    return finish(base, dye, meta, timing)


def replay(path, base, *, timing=None, offset=None, enlarger=None):
    """Reprint from developed dyes, or add EV to the original latent exposure."""
    destination(base)
    if path.suffix != ".json":
        raise ValueError("Supply the JSON belonging to an archived negative")
    meta = json.loads(path.read_text())
    if meta.get("schema") != SCHEMA or meta.get("action") != "develop":
        raise ValueError("Expected the original research-negative manifest")
    # Earlier R1–6 archives recorded the hashes of their data and code only.
    if "metadata_sha256" in meta and meta["metadata_sha256"] != signature(meta):
        raise ValueError("Altered manifest")
    if meta.get("input_version") != photo.INPUT_VERSION:
        raise ValueError("Input processing changed")
    version = meta["version"]
    if any(meta.get(k) != v for k, v in identity(version).items()):
        raise ValueError("The rendering code or profiles have changed")
    if not np.allclose(print_reference(meta, meta["timing"]), meta["print_reference"],
                       rtol=0., atol=1.e-10):
        raise ValueError("Print reference changed")
    if enlarger is not None:
        if version not in (3, 4, 6, 7) or offset is not None or enlarger not in ("ideal", "8x"):
            raise ValueError("Lens changes require an archived R3/R4 or R6/R7 print source")
        ideal = 3 if version in (3, 4) else 6
        version = ideal if enlarger == "ideal" else ideal + 1
        meta.update(version=version, **identity(version))
    settings = negative.Settings(**meta["settings"])
    suffix = ".field.npy" if offset is not None else ".cmy.npy"
    data = path.with_suffix(suffix)
    if suffix not in meta["files"] or not data.is_file() or photo.sha256(data) != meta["files"][suffix]:
        raise ValueError("Missing or altered negative archive")
    values = np.load(data, mmap_mode="r", allow_pickle=False)
    if (list(values.shape) != meta["shape"] or values.ndim != 3 or values.shape[2] != 3
            or values.dtype != np.float32):
        raise ValueError("Invalid archive layout")
    pitch = settings.gate_mm * 1000 / max(values.shape[:2])
    if pitch != meta["pitch_um"]:
        raise ValueError("Inconsistent sampling pitch")
    if offset is not None:
        settings = replace(settings, ev=settings.ev + offset)
        values = negative.develop(values, pitch, settings, texture=texture(version))
    meta.update(action="bracket" if offset is not None else "print",
                settings=asdict(settings), original_manifest_sha256=photo.sha256(path), files={})
    return finish(base, values, meta, meta["timing"] if timing is None else timing)
