"""Append a private E100 experiment using the existing pinned input and crop plan.

Set FC_VISUAL_LOG to the original calibration-private directory in a linked
worktree. Only the affected stock is rendered. The two views share a run so
the viewer can compare each against its own historical white reference.
"""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import tempfile

import OpenImageIO as oiio

from filmcomputer import photo
from research import visual_log as log
from research.slide_character import differences


def capture(folder, plan, preview, native, model, view, key, e100=None):
    if e100 is None:
        from research import e100_independent as e100

    views, recipes = {}, {}

    def write(name, image):
        views[name] = f"{key}-{name}.png"
        photo.write_image(folder / views[name], image)

    height, width = native.rgb.shape[:2]
    fc_slide = model["revision"] == "ektachrome100-independent-r10b"
    edge = max(height, width)
    for mode, finish in plan["finishes"].items():
        # Only R10B uses the standard slide halation and frame-indexed grain.
        options = {k: finish[k] for k in ("grain", "diffusion", "gate_mm", "seed")}
        if fc_slide:
            options["halation"] = finish["halation"]
        recipes[mode] = dict(
            schema="filmcomputer.e100-experiment.1", source_sha256=preview.digest,
            anchor_ev=preview.anchor, input_version=photo.INPUT_VERSION,
            renderer_sha256=model["renderer_sha256"], stock_revision=model["revision"],
            settings=dict(slide_view=view, ev=0., camera=None, assist=False,
                          finish={"halation": 0., **options}))
        if mode == "plain":
            write("frame", e100.render(preview.rgb, view=view, **options))
        pad = e100.margin(edge, finish["gate_mm"]) if any(
            options.get(k) for k in ("diffusion", "grain", "halation")) else 0
        frame = dict(full_shape=(height, width)) if fc_slide else dict(full_width=edge)
        for n, crop in enumerate(plan["crops"]):
            x, y, w, h = crop["box"]
            left, top = max(0, x - pad), max(0, y - pad)
            right, bottom = min(width, x + w + pad), min(height, y + h + pad)
            tile = e100.render(native.rgb[top:bottom, left:right], view=view,
                               origin=(top, left), **frame, **options)
            write(f"{n}-{mode}", tile[y-top:y-top+h, x-left:x-left+w])
    label = "Lightbox" if view == "lightbox" else "Lab Scan"
    return dict(name=f"Independent E100 · {label}", revision=model["revision"],
                views=views, recipes=recipes, profiles=model["profiles"], register=model)


def capture_variant(folder, plan, preview, native, model, view, key):
    """Exercise the editor's renderer, native detail and serializable recipe."""
    from filmcomputer.darkroom import Darkroom, Settings, Finish, Recipe
    from filmcomputer.detail import native_crop
    room = Darkroom(preview)
    recipes, views = {}, {}

    def write(name, rgb):
        views[name] = f"{key}-{name}.png"
        photo.write_image(folder / views[name], rgb)

    for mode, finish in plan["finishes"].items():
        cfg = Settings(material="reversal", stock_variant=model["revision"], slide_view=view,
                       assist=False, finish=Finish(**finish))
        recipes[mode] = room.resolve(cfg).as_dict()
        recipe = Recipe.parse(recipes[mode])
        if mode == "plain":
            write("frame", recipe.render(preview))
        for i, crop in enumerate(plan["crops"]):
            write(f"{i}-{mode}", native_crop(native, recipe, *crop["box"]))
    result = dict(name=model["name"], revision=model["revision"], views=views, recipes=recipes,
                  profiles=model["profiles"], register=model)
    if model.get("supersedes"):
        # Keep filter probes separate from the common baseline comparison,
        # whose historical runs have only the bare lens.
        from dataclasses import replace
        from filmcomputer import filters
        plain = Recipe.parse(recipes["plain"]).settings
        prior = replace(plain, stock_variant=model["supersedes"])
        bare = room.resolve(plain).render(preview, edge=640)
        if not (bare == room.resolve(prior).render(preview, edge=640)).all():
            raise ValueError("Filter revision changed the bare-lens image")
        result["filters"] = {}
        for code in filters.CODES:
            options = dict(filter_81c=code == "81C", lens_filter=None if code == "81C" else code)
            old = room.resolve(replace(prior, **options)).render(preview, edge=640)
            new = room.resolve(replace(plain, **options)).render(preview, edge=640)
            path = f"{key}-filter-{code}.png"
            photo.write_image(folder / path, new)
            result["filters"][code] = dict(file=path, edge=640, vs_bare=differences(bare, new),
                                           vs_previous=differences(old, new))
    return result


def read_proof(path, stride):
    image = oiio.ImageInput.open(str(path))
    if not image:
        raise OSError(f"Cannot read {path.name}")
    try:
        rgb = image.read_image(format=oiio.FLOAT)
    finally:
        image.close()
    return photo.decode_srgb(rgb[::stride, ::stride])


def compare(root, prior, folder, candidate, key_name="reversal"):
    original = prior["stocks"][key_name]
    results = {}
    for key, filename in candidate["views"].items():
        old = original["views"][key]
        if old not in prior["files"]:
            raise ValueError("Missing historical proof hash")
        # Sample the saved 16-bit proofs at matching coordinates. The digest
        # verification in catalog covers the entire files, including skipped rows.
        stride = 4 if key == "frame" else 2
        a = read_proof(root / "runs" / prior["id"] / old, stride)
        b = read_proof(folder / filename, stride)
        if a.shape != b.shape:
            raise ValueError("Proof dimensions differ")
        results[key] = dict(stride=stride, prior_sha256=prior["files"][old], **differences(a, b))
    print(f"Run {prior['id']} → candidate · frame ΔE00 median {results['frame']['median']:.3f}, "
          f"p95 {results['frame']['p95']:.3f}", flush=True)
    return dict(run=prior["id"], revision=original["revision"], views=results)


def record(root, note, precision=False, measured=False, daylight=False, emulsion=False,
           separate=False, formation=False, chemistry=False, physical=False, r10=None,
           revision_number=None, variant=None):
    if variant:
        from filmcomputer import variants
        variants.resolve(variant)
        model, = [v for v in variants.records(include_replay=True) if v["revision"] == variant]
    elif revision_number is not None:
        from research.e100 import r11, r12, r13, r14, r15, r16, r17
        e100 = {11: r11, 12: r12, 13: r13, 14: r14, 15: r15, 16: r16, 17: r17}[revision_number]
    elif r10 is not None:
        from research.e100.r10 import MODELS
        e100 = MODELS[r10]
    elif physical:
        from research.e100 import r9 as e100
    elif chemistry:
        from research.e100 import r8 as e100
    elif formation:
        from research.e100 import r7 as e100
    elif separate:
        from research.e100 import r6 as e100
    elif emulsion:
        from research.e100 import r5 as e100
    elif daylight:
        from research.e100 import r4 as e100
    elif measured:
        from research.e100 import r3 as e100
    elif precision:
        from research.e100 import render as e100
    else:
        from research import e100_independent as e100

    if not note.strip():
        raise ValueError("Describe the candidate and what to examine")
    plan, runs = log.catalog(root, verify=True)
    accepted = {"lightbox": [], "lab_scan": []}
    for run in runs:
        if run.get("experiment") or "reversal" not in run["stocks"]:
            continue
        plain = run["stocks"]["reversal"]["recipes"]["plain"]
        accepted[plain["settings"].get("slide_view", "lab_scan")].append(run)
    if not all(accepted.values()):
        raise ValueError("Need the pinned historical Lab Scan and Lightbox runs")

    anchor = root / "anchor"
    preview, native = log.pinned(root, plan)

    if variant:
        parent = model["parent"].removeprefix("ektachrome100-independent-r")
    else:
        model = e100.identity()
        revision = 10 if r10 else int(model["revision"].removeprefix("ektachrome100-independent-r"))
    finish = "FC slide optics and grain." if r10 == "b" else "MTF with no separate halation."
    run_id = f"{int(runs[-1]['id']) + 1:06d}"
    entry = dict(id=run_id, created=datetime.now(timezone.utc).isoformat(),
                 label=f"Independent E100 · {model['revision']}", experiment=True,
                 note=note.strip() + " Both views use the pinned RGB input. " + finish,
                 head=log.git("rev-parse", "HEAD"),
                 modified=bool(log.git("status", "--porcelain", "--", "filmcomputer", "research")),
                 plan_sha256=photo.sha256(anchor / "plan.json"), stocks={}, comparisons={})
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        folder = Path(tmp)
        for view, key in (("lightbox", "reversal"), ("lab_scan", "reversal_lab_scan")):
            if variant:
                item = capture_variant(folder, plan, preview, native, model, view, key)
            else:
                item = capture(folder, plan, preview, native, model, view, key, e100)
            entry["stocks"][key] = item
            # The initial Lab Scan run predates Lightbox. Compare like with like.
            controls = accepted[view]
            refs = [controls[0], controls[-1]] if len(controls) > 1 else controls
            entry["comparisons"][view] = [compare(root, r, folder, item) for r in refs]
            if variant and model.get("supersedes"):
                prior = next(r for r in reversed(runs)
                             if r["stocks"].get(key, {}).get("revision") == model["supersedes"])
                entry["comparisons"][view].append(compare(root, prior, folder, item, key))
            earlier = [parent] if variant else list(range(1, revision))
            if not variant and revision >= 11:
                earlier[9:10] = ["10a", "10b"]
            if r10 == "b":
                earlier.append("10a")
            for version in earlier:
                expected = f"ektachrome100-independent-r{version}"
                previous = [r for r in runs if r.get("experiment") and
                            r["stocks"].get(key, {}).get("revision") == expected]
                if previous:
                    entry["comparisons"][view].append(compare(root, previous[-1], folder, item, key))
        entry["files"] = {p.name: photo.sha256(p) for p in folder.glob("*.png")}
        log.save(folder / "manifest.json", entry)
        for p in folder.iterdir():
            p.chmod(0o400)
        destination = root / "runs" / run_id
        if destination.exists():
            raise FileExistsError("A new run appeared during capture. Retry with the updated history.")
        folder.rename(destination)
    log.rebuild(root, verify=True)
    return run_id


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--note", required=True)
    revisions = parser.add_mutually_exclusive_group()
    revisions.add_argument("--precision", action="store_true", help="Record independent R2")
    revisions.add_argument("--measured", action="store_true", help="Record independent R3")
    revisions.add_argument("--daylight", action="store_true", help="Record independent R4")
    revisions.add_argument("--emulsion", action="store_true", help="Record independent R5")
    revisions.add_argument("--separate", action="store_true", help="Record independent R6")
    revisions.add_argument("--formation", action="store_true", help="Record independent R7")
    revisions.add_argument("--chemistry", action="store_true", help="Record independent R8")
    revisions.add_argument("--physical", action="store_true", help="Record independent R9")
    revisions.add_argument("--r10", choices=("a", "b"), help="Record independent R10A or R10B")
    revisions.add_argument("--revision", type=int, choices=(11, 12, 13, 14, 15, 16, 17), help="Later independent revision")
    revisions.add_argument("--variant", help="Record a registered application experiment")
    args = parser.parse_args()
    print("Verified private run", record(log.PRIVATE, args.note, args.precision, args.measured,
                                         args.daylight, args.emulsion, args.separate, args.formation, args.chemistry,
                                         args.physical, args.r10, args.revision, args.variant))
