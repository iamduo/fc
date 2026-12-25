"""Append an experimental entry to the established private, pinned visual log."""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import tempfile

import OpenImageIO as oiio

from filmcomputer import photo
from research import visual_log
from research.slide_character import differences
from . import negative
from .identity import projection, registered, rendering

KEY = "cinestill800t"


def capture(folder, plan, preview, native, model, revision):
    engine, renderer = projection(revision), rendering(revision)
    views, recipes = {}, {}

    def write(name, image):
        views[name] = f"{KEY}-{name}.png"
        photo.write_image(folder / views[name], image)

    for mode, finish in plan["finishes"].items():
        options = negative.Settings(**finish)
        recipes[mode] = dict(
            schema="filmcomputer.tungsten-study.1", source_sha256=preview.digest,
            anchor_ev=preview.anchor, input_version=photo.INPUT_VERSION,
            renderer_sha256=model["reference_sha256"], stock_revision=model["revision"],
            settings=dict(assist=False, ev=0., scene_wb=None, timing=.4, finish=finish))
        if mode == "plain":
            write("frame", engine.render(preview.rgb, options, **renderer))
        for i, crop in enumerate(plan["crops"]):
            write(f"{i}-{mode}", engine.crop(native.rgb, crop["box"], options, **renderer))
        print("Captured", mode, flush=True)
    return dict(name="Independent 800T", revision=model["revision"],
                views=views, recipes=recipes, profiles=model["profiles"], register=model)


def pixels(path, stride):
    image = oiio.ImageInput.open(str(path))
    if not image:
        raise OSError(f"Cannot read {path.name}")
    try:
        return photo.decode_srgb(image.read_image(format=oiio.FLOAT)[::stride, ::stride])
    finally:
        image.close()


def compare(root, previous, folder, candidate):
    old = previous["stocks"][KEY]
    views = {}
    for k, name in candidate["views"].items():
        filename = old["views"][k]
        stride = 4 if k == "frame" else 2
        a = pixels(root / "runs" / previous["id"] / filename, stride)
        b = pixels(folder / name, stride)
        if a.shape != b.shape:
            raise ValueError("The two proof areas differ")
        views[k] = dict(stride=stride, prior_sha256=previous["files"][filename], **differences(a, b))
    print(f"Run {previous['id']} → candidate, frame ΔE00 median {views['frame']['median']:.3f}, "
          f"p95 {views['frame']['p95']:.3f}", flush=True)
    return dict(run=previous["id"], revision=old["revision"], views=views)


def record(root, revision, note):
    model = registered(revision)
    if not note.strip():
        raise ValueError("Describe the candidate")
    plan, runs = visual_log.catalog(root, verify=True)
    earlier = [r for r in runs if KEY in r["stocks"]]
    accepted = [r for r in earlier if not r.get("experiment")]
    if not accepted:
        raise ValueError("Missing the pinned historical 800T proofs")
    controls = [accepted[0], accepted[-1]]
    controls += [r for r in earlier if r["stocks"][KEY]["revision"].startswith("cinestill800t-independent-")]
    anchor = root / "anchor"
    source = plan["source"]
    preview, native = photo.load(anchor / source["name"], expected=source["sha256"],
                                 anchor=source["anchor_ev"], edge=plan["edge"], with_native=True)
    if (preview.summary() != source or visual_log.pixels(preview) != plan["overview"]
            or visual_log.pixels(native) != plan["native"]):
        raise ValueError("Pinned decode changed")
    next_id = f"{int(runs[-1]['id']) + 1:06d}"
    run = dict(id=next_id, created=datetime.now(timezone.utc).isoformat(),
               label=f"Independent 800T · R{revision}", experiment=True,
               note=note.strip() + " Pinned camera-balanced RGB, 4050 K print reference.",
               head=visual_log.git("rev-parse", "HEAD"),
               modified=bool(visual_log.git("status", "--porcelain", "--", "filmcomputer", "research")),
               plan_sha256=photo.sha256(anchor / "plan.json"))
    with tempfile.TemporaryDirectory(dir=root) as temp:
        folder = Path(temp)
        candidate = capture(folder, plan, preview, native, model, revision)
        run["stocks"] = {KEY: candidate}
        run["comparisons"] = [compare(root, r, folder, candidate) for r in controls]
        run["files"] = {p.name: photo.sha256(p) for p in folder.glob("*.png")}
        visual_log.save(folder / "manifest.json", run)
        for p in folder.iterdir():
            p.chmod(0o400)
        destination = root / "runs" / next_id
        if destination.exists():
            raise FileExistsError("Another proof appeared. Re-read the log before appending.")
        folder.rename(destination)
    visual_log.rebuild(root, verify=True)
    return next_id


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--revision", required=True, type=int)
    p.add_argument("--note", required=True)
    a = p.parse_args()
    print("Verified private run", record(visual_log.PRIVATE, a.revision, a.note))
