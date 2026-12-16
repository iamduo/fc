"""Build a private set of reference prints for the iPad interaction study."""
import argparse
import json
import os
from pathlib import Path
import re
import tempfile

from filmcomputer.darkroom import Darkroom, Settings
from filmcomputer.photo import load, write_image
from filmcomputer.types import SLIDES

STOCKS = {
    "negative": ("Portra 400", "Negative"),
    "ektachrome100": ("Ektachrome 100", "Reversal"),
    "provia100f": ("Provia 100F", "Reversal"),
    "velvia100": ("Velvia 100", "Reversal"),
    "kodachrome64": ("Kodachrome 64", "Reversal"),
    "original": ("Original 01", "Positive"),
    "neutral": ("Neutral", "Baseline"),
}


def prepare(path, folder, index, credit=None):
    photo = load(path, edge=1700)
    room = Darkroom(photo)
    stocks = []
    for key, (name, family) in STOCKS.items():
        settings = dict(material="reversal", slide_stock=key) if key in SLIDES else dict(material=key)
        prefix = f"{index}-{key}"
        for assisted in (False, True):
            recipe = room.resolve(Settings(**settings, assist=assisted))
            filename = prefix + ("-lab.jpg" if assisted else ".jpg")
            write_image(folder / filename, recipe.render(photo, accelerated=True))
        decision = json.loads(recipe.evidence)["decision"]
        stocks.append(dict(id=key, name=name, family=family,
                           lab=recipe.suggested.as_dict(), reason=decision["reason"]))
    name = path.stem if not credit else "Lamplit portrait"
    print(name, stocks[0]["lab"], flush=True)
    return dict(id=index, name=name, credit=credit, stocks=stocks)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("photos", type=Path, nargs="*")
    args = parser.parse_args()
    credit = None
    if not args.photos:
        args.photos = [Path(os.environ["FC_LAB"]) / "FilmComputerPublicRAWs/p02.raf"]
        credit = "DanielLikesDT · PIXLS.US · CC BY-SA 4.0"
    root = Path(__file__).resolve().parents[2] / ".work/ipad"
    root.mkdir(parents=True, exist_ok=True)
    # Only include the current selection in a build, even after switching rolls.
    with tempfile.TemporaryDirectory(dir=root) as temp:
        folder = Path(temp) / "Proofs"
        folder.mkdir()
        shots = [prepare(path, folder, i, credit) for i, path in enumerate(args.photos)]
        (folder / "roll.json").write_text(json.dumps(shots, ensure_ascii=False, indent=2))
        dest = root / "Proofs"
        if dest.exists():
            # Replace only the files this builder owns. Do not retire a directory
            # containing unrelated user material, even inside the ignored build tree.
            if dest.is_symlink() or any(
                not f.is_file() or not (f.name == "roll.json" or
                    re.fullmatch(r"\d+-[a-z0-9]+(?:-lab)?\.jpg", f.name))
                for f in dest.iterdir()
            ):
                raise ValueError("Unexpected files in the generated Proofs directory")
            previous = dest.rename(Path(temp) / "previous")
            try:
                folder.rename(dest)
            except OSError:
                previous.rename(dest)
                raise
        else:
            folder.rename(dest)


if __name__ == "__main__":
    main()
