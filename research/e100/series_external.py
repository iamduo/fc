"""Evaluation-only out-of-sample material for the R11–R17 series. R17 is a retest.

These sets supply neither the RAW inputs nor the E100 calibration. See
Independent-E100-R17.md for the origin and limits of each comparison.
"""
import argparse
from collections import Counter
import csv
import hashlib
from itertools import groupby
import json
from pathlib import Path
import tarfile
from zipfile import ZipFile

import numpy as np

from research.e100 import evidence, r16, r17, series_camera, series_check, series_light

FILES = {
    "q60.zip": "33c789ed99ccbe30f054453b38077ac13ad3abaaddbc0b7fc2b00801dcc9639c",
    "forest380_850_5.tar.gz": "94a2b4cbc05d10f84b0643e130d0741ead5694ad4d7a129984cfd2ea63203d3d",
    "direct.csv": "c92c7ab43b692c8e71e3ca2081633b667282fc132e9ddc0f86e8d467a5687180",
    "spectra_si.xlsx": "072926344b5a4771f53f38074ba8bb57e6a53381bd97a21520a16909cac44105",
}
# Same D50 L* support as R10A vs K3. Never change it to favor a model or batch.
INTERVAL = (0.32185877414133657, 86.90355583982284)


def source(folder, name):
    path = folder / name
    with path.open("rb") as data:
        if hashlib.file_digest(data, "sha256").hexdigest() != FILES[name]:
            raise ValueError(f"Unexpected {name} revision")
    return path


def legacy_batches(folder, family):
    labels = ["Dmin", *(f"GS{i}" for i in range(1, 23)), "Dmax"]
    batches = {}
    with ZipFile(source(folder, "q60.zip")) as archive:
        for item in sorted(archive.namelist()):
            name = Path(item).name.upper()
            if not (name.startswith(family) and name.endswith(".Q60")):
                continue
            info = archive.read(item).decode("latin1")
            columns, body = info.split("BEGIN_DATA_FORMAT", 1)[1].split("END_DATA_FORMAT", 1)
            if columns.split()[4:7] != ["LAB_L", "LAB_A", "LAB_B"]:
                raise ValueError("Unknown IT8 fields")
            rows = body.split("BEGIN_DATA", 1)[1].split("END_DATA", 1)[0].splitlines()
            selected = [s.split() for s in rows if s.split() and s.split()[0] in labels]
            if [r[0] for r in selected] != labels or name in batches:
                raise ValueError("Missing or duplicate Q60 strip")
            batches[name] = np.array([r[4:7] for r in selected], float)
    if len({lab.tobytes() for lab in batches.values()}) != {"E3": 15, "E1": 63}[family]:
        raise ValueError("Wrong Q60 batch count")
    return labels, batches


def legacy(folder, family):
    labels, batches = legacy_batches(folder, family)
    excluded = Counter()
    rows = {}
    for name, lab in batches.items():
        excluded.update(s for s, v in zip(labels, lab, strict=True) if not INTERVAL[0] <= v[0] <= INTERVAL[1])
        test = series_check.gray_test(lab, interval=INTERVAL)
        rows[name] = {k: dict(**test[k]["delta_e00"], bright=test[k]["by_lightness"]["70_and_above"]["median"])
                      for k in series_check.grays()}
    counts = {criterion: sum(row["r11_r16"][criterion] < row["r8_r10a"][criterion] for row in rows.values())
              for criterion in ("median", "p95", "bright")}
    return dict(gray=series_check.gray_test(np.vstack(list(batches.values())), interval=INTERVAL),
                excluded=dict(excluded), improved=counts, batches=rows)


def forests(folder):
    # The file name says 380. README and all three lengths specify 390 to 850.
    # Retain reflectance factors >1. No model here uses light below 390 nm.
    items = {}
    counts = {"pine": 370, "spruce": 349, "birch": 337}
    with tarfile.open(source(folder, "forest380_850_5.tar.gz")) as archive:
        for item in archive:
            if item.isfile():
                name = Path(item.name).stem
                rows = np.loadtxt(archive.extractfile(item)).reshape(counts[name], 93)
                items[name] = evidence.resample(np.arange(390, 851, 5), rows)
    if set(items) != counts.keys():
        raise ValueError("Incomplete Nordic forest reference")
    items["pooled"] = np.vstack(list(items.values()))
    return {k: series_camera.surfaces(items, k) for k in ("x2d", "q1")}


def direct(folder):
    spectra = []
    with source(folder, "direct.csv").open(newline="") as f:
        reader = csv.reader(f)
        next(reader)
        for _, rows in groupby(reader, key=lambda row: tuple(row[:2])):
            data = np.array([row[4:6] for row in rows], float)
            if not np.array_equal(data[:, 0], np.arange(420, 781)):
                raise ValueError("Missing direct solar radiation band")
            spectra.append(data[:, 1])
    if len(spectra) != 2083:
        raise ValueError("Unexpected direct solar radiation count")
    return lights(np.stack(spectra), start=420)


def lights(spectra, start=380):
    return dict(common=series_light.illumination(spectra, start=start),
                r16=series_light.illumination(spectra, start=start, weights=r16.film_weights()),
                r17=series_light.illumination(spectra, start=start, weights=r17.film_weights()))


def dutch(folder):
    import openpyxl

    book = openpyxl.load_workbook(source(folder, "spectra_si.xlsx"), read_only=True, data_only=True)
    expected = {"light380_780": (144, 401), "shade380_780": (144, 401),
                "sunny360_780": (990, 421), "cloudy360_780": (744, 421)}
    entries = {}
    try:
        for key, shape in expected.items():
            matrix = np.array(list(book[key].values), float)
            if matrix.shape != shape:
                raise ValueError("Wrong dimensions for daylight measurements")
            entries[key] = matrix[:, -401:]
    finally:
        book.close()
    entries["pooled"] = np.vstack(list(entries.values()))
    return {k: lights(spd) for k, spd in entries.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, required=True)
    root = parser.parse_args().folder
    report = dict(e3=legacy(root, "E3"), e1=legacy(root, "E1"), forests=forests(root),
                  direct=direct(root), dutch=dutch(root))
    print(json.dumps(report, indent=2, allow_nan=False))
