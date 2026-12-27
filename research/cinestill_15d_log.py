"""Append a private visual log run for the CineStill 800T 15D highlight recovery experiment.

Uses the exact pinned photograph and crop plan from calibration-private, preserves every prior
run untouched, verifies the full log, and compares against both the first CineStill 800T
baseline and the last accepted v5 run.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
from pathlib import Path
import tempfile

from filmcomputer import catalog as stock_catalog, photo, variants
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.detail import native_crop
from research import visual_log as log
from research.e100_log import compare


def record(root: Path, note: str, variant: str = "cinestill800t-15d-v1") -> str:
    if not note.strip():
        raise ValueError("Describe the candidate and what to examine")
    stock_key, model = variants.entry(variant)
    if stock_key != "cinestill800t" or not variants.is_highlight_recovery(variant):
        raise ValueError("Expected a CineStill 800T highlight recovery variant")
    variants.resolve(variant)

    plan, runs = log.catalog(root, verify=True)
    accepted = [
        r for r in runs
        if not r.get("experiment") and "cinestill800t" in r.get("stocks", {})
    ]
    if not accepted:
        raise ValueError("Need at least one accepted CineStill 800T visual log run")

    # Verify the pinned input stays unchanged before loading the 15D-recovered copy.
    log.pinned(root, plan)
    source = plan["source"]
    options = dict(
        raw_exposure=source.get("raw_exposure", "linear"),
        auto_exposure=source.get("auto_exposure", True),
        raw_profile_version=source.get("raw_profile_version", 1),
    )
    daylight_gate = stock_catalog.needs_daylight_gate("cinestill800t", False, True)
    preview, native = photo.load(
        root / "anchor" / source["name"],
        edge=plan["edge"],
        with_native=True,
        expected=source["sha256"],
        anchor=source["anchor_ev"],
        daylight_gate=daylight_gate,
        highlight_variant=variant,
        **options,
    )
    room = Darkroom(preview)
    run_id = f"{int(runs[-1]['id']) + 1:06d}"
    anchor = root / "anchor"
    active = bool(preview.info.get("highlight_active"))
    run = dict(
        id=run_id,
        created=datetime.now(timezone.utc).isoformat(),
        label=f"CineStill 800T · {model['name']}",
        experiment=True,
        note=note.strip() + f" Highlight recovery active on pinned RAW: {active}.",
        head=log.git("rev-parse", "HEAD"),
        modified=bool(log.git("status", "--porcelain", "--", "filmcomputer", "research")),
        plan_sha256=photo.sha256(anchor / "plan.json"),
        stocks={},
        comparisons={},
    )
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        folder = Path(tmp)
        views, recipes = {}, {}

        def write(name: str, rgb) -> None:
            views[name] = f"cinestill800t-{name}.png"
            photo.write_image(folder / views[name], rgb)

        for mode, finish in plan["finishes"].items():
            cfg = Settings(
                material="negative",
                negative_stock="cinestill800t",
                stock_variant=variant,
                assist=False,
                finish=Finish(**finish),
            )
            recipe = room.resolve(cfg)
            recipes[mode] = recipe.as_dict()
            replayed = Recipe.parse(recipes[mode])
            if mode == "plain":
                write("frame", replayed.render(preview))
            for i, crop in enumerate(plan["crops"]):
                write(f"{i}-{mode}", native_crop(native, replayed, *crop["box"]))

        profiles = {k: photo.sha256(p) for k, p in stock_catalog.profile_paths("cinestill800t").items()}
        profiles["calibration"] = model["profiles"]["calibration"]
        item = dict(
            name=f"CineStill 800T · {model['name']}",
            revision=model["revision"],
            views=views,
            recipes=recipes,
            profiles=profiles,
            register=model,
        )
        run["stocks"]["cinestill800t"] = item
        refs = [accepted[0], accepted[-1]] if len(accepted) > 1 else accepted
        run["comparisons"]["cinestill800t"] = [
            compare(root, ref, folder, item, key_name="cinestill800t") for ref in refs
        ]
        run["files"] = {p.name: photo.sha256(p) for p in sorted(folder.glob("*.png"))}
        log.save(folder / "manifest.json", run)
        for p in folder.iterdir():
            p.chmod(0o400)
        destination = root / "runs" / run_id
        if destination.exists():
            raise FileExistsError("A new run appeared during capture. Retry with the updated history.")
        folder.rename(destination)

    log.rebuild(root, verify=True)
    return run_id


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--note", required=True)
    parser.add_argument("--variant", default="cinestill800t-15d-v1")
    args = parser.parse_args()
    print("Verified private run", record(log.PRIVATE, args.note, args.variant))


if __name__ == "__main__":
    main()
