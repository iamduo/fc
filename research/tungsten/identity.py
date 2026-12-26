"""Give the separate experiment a reproducible profile and implementation identity."""
from hashlib import sha256
import json
from pathlib import Path

import numpy as np

from filmcomputer import photo, spectra
from . import chemistry, detail, exposure, grain, halation, negative, source

ROOT = Path(__file__).resolve().parents[2]


def identity(revision=1):
    modules = (source, spectra, photo, chemistry, exposure, detail, halation, grain, negative)
    if revision in (2, 3, 4, 5, 6, 7, 8):
        from . import aperture
        modules += (aperture,)
        if revision >= 3:
            from . import interaction
            modules += (interaction,)
        if revision == 4:
            from . import enlargement
            modules += (enlargement,)
        if revision >= 5:
            from . import transport
            modules += (transport,)
        if revision >= 6:
            from . import clusters
            modules += (clusters,)
        if revision == 7:
            from . import enlargement, optical
            modules += (enlargement, optical)
        if revision == 8:
            from . import coupled, enlargement
            modules += (enlargement, coupled)
    elif revision != 1:
        raise ValueError("Unknown 800T revision")
    name = f"cinestill800t-independent-r{revision}"
    digest = sha256(name.encode("ascii"))
    profiles = {}
    for key in sorted(source.CORE):
        data = source.checked(key)
        digest.update(data)
        profiles[key] = sha256(data).hexdigest()
    for module in modules:
        digest.update(Path(module.__file__).read_bytes())
    for array in (chemistry.observer(), chemistry.lamp("D50"), chemistry.lamp("D55")):
        digest.update(np.round(array, 13).astype("<f8").tobytes())
    return dict(revision=name, renderer_sha256=digest.hexdigest(), profiles=profiles)


def texture(revision):
    if revision == 1:
        return grain.granulate
    if revision == 2:
        from . import aperture
        return aperture.granulate
    if revision in (3, 4, 5):
        from . import interaction
        return interaction.granulate
    if revision in (6, 7, 8):
        from . import clusters
        return clusters.granulate
    raise ValueError("Unknown 800T revision")


def printer_reference(revision, log_h):
    if revision in (1, 2):
        return log_h
    if revision in (3, 4, 5, 6, 7, 8):
        from . import interaction
        return interaction.effective(np.asarray(log_h))
    raise ValueError("Unknown 800T revision")


def rendering(revision, scene_wb=None, timing=.4):
    options = dict(reference=printer_reference(revision, exposure.timing(scene_wb, timing)))
    if revision != 4:
        options["texture"] = texture(revision)
    return options


def capture(revision):
    if revision == 8:
        from . import coupled
        return coupled
    if revision in (5, 6, 7):
        from . import transport
        return transport
    if revision in (1, 2, 3, 4):
        return negative
    raise ValueError("Unknown 800T revision")


def projection(revision):
    if revision == 7:
        from . import optical
        return optical
    if revision != 4:
        return capture(revision)
    from . import enlargement
    return enlargement


def project(dye, reference, pitch, revision):
    if revision in (4, 7, 8):
        from . import enlargement
        return enlargement.print_negative(dye, reference, pitch)
    capture(revision)  # Reject unknown revision numbers.
    return negative.print_negative(dye, reference)


def registered(revision):
    current = identity(revision)
    records = json.loads((ROOT / "filmcomputer/stock_versions.json").read_text())["cinestill800t"]
    selected = [r for r in records if r["revision"] == current["revision"]]
    if (len(selected) != 1 or selected[0].get("status") != "research_only"
            or selected[0]["reference_sha256"] != current["renderer_sha256"]
            or selected[0]["profiles"] != current["profiles"]):
        raise ValueError("Missing or changed research renderer. Check the stock register.")
    return selected[0]


if __name__ == "__main__":
    print(json.dumps(identity(), indent=2))
