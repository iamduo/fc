"""Round trip archived slides through a separate checkout of the Slide 1 reader."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np
import tifffile

from filmcomputer import photo


def verify(spec, base):
    report = json.loads(base.with_suffix(".exchange.json").read_text())
    original = json.loads(base.with_suffix(".json").read_text())
    revision = {f"ektachrome100-independent-r{i}": str(i) for i in (3, 4, 5, 6, 7, 8, 9)}[original["revision"]]
    controls = [base, base.parent/"scan"/base.name.replace("-camera", "-project")]
    for suffix in (".fcslide", "-reader.fcslide"):
        path = base.parent / (base.name + suffix)
        if report[path.name] != photo.sha256(path):
            raise ValueError("Changed slide file")
        raw = subprocess.check_output(["node", "tests/e100_slide_check.cjs", spec, path, revision])
        samples = json.loads(raw)
        data = np.asarray(samples["results"])
        print(path.name, samples["width"], samples["height"], len(data), "positions")
        if suffix != ".fcslide":
            if [samples["width"], samples["height"]] != report["reader_size"]:
                raise ValueError("Unexpected reader size")
            continue
        x, y = data[:, :2].astype(int).T
        for i, control in enumerate(controls):
            tiff = tifffile.memmap(control.with_suffix(".tif"), mode="r")
            if tiff.shape != (samples["height"], samples["width"], 3):
                raise ValueError("Unexpected TIFF size")
            expected = tiff[y, x].astype(int)
            measured = np.rint(photo.encode_srgb(data[:, 2+3*i:5+3*i])*65535).astype(int)
            largest = abs(measured-expected).max()
            if largest > 1:
                raise ValueError(f"Slide 1 disagreement of {largest} codes")
            print(("lightbox", "lab_scan")[i], "max 16-bit difference", largest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("spec", type=Path, help="Directory containing Slide 1 slide.js and model.js")
    parser.add_argument("base", type=Path, help="Path stem of the proof, e.g. output/E100-R3/q1-camera")
    args = parser.parse_args()
    verify(args.spec, args.base)
