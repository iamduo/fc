"""Evaluation-only spectra. Nothing in the renderer imports this module.

See Independent-E100-R2.md for sources and citations. Keep all tables local.
Group repeated measurements before scoring so one object has one vote.
"""
import csv
import hashlib
import io
from zipfile import ZipFile

import numpy as np

from research import camera_fidelity
from research.e100 import spectral as spec

REFERENCES = {
    "japan.csv": "dfd491cb7357c462bf55d66a60f15c9d27ae18e56a8b5c1203d735b2d2cc34f2",
    "daylights.csv": "ba36412b8862428bd60019e4a9e1baf2c6447ab4ca22c0d9e3dda94cc276f671",
    "cieskin.csv": "9330d0c3ac8e857f0bf164d30cad5cda6d1d334ac01fc553759efe6c6c6807f1",
    "plants.csv": "bdadfd60623f60983f85fc23bc01e8c7901266ba2b7a6df5782ec7711da963d3",
    "animals.csv": "aabb1d4eea382f23758766105aa6f9bf89f46e6c59d25cb7fa27ad79c820ae40",
    "stones.csv": "e7a369164cf02d92d547a028af121ed2e1959f6c4ded17751716d6117e9a7691",
    "skin.txt": "ce9aac735d9d83b4b874b98d45f1ebda682cdc0e652f804efe00ab2fce0c25d9",
    "iccp.zip": "bb5ec74e1f7793ff9c7c841da16386e6991271803aa1d3ac2199f08843d4b697",
}


def reference(name):
    data = (spec.charts.PATH.parent / name).read_bytes()
    if hashlib.sha256(data).hexdigest() != REFERENCES[name]:
        raise ValueError(f"Unexpected evaluation data in {name}")
    return data


def resample(wavelengths, rows):
    # Hold endpoints outside each object's measured range. Measurements cover
    # the full predicted camera range. Only the film blue tail extends below 400.
    return spec.spectrum(np.array([np.interp(spec.NM, wavelengths, row) for row in rows]))


def natural(name, count):
    # Gutiérrez et al. 2025, Figshare v4. Some objects have fewer than three rows.
    rows = csv.reader(io.StringIO(reference(name + ".csv").decode("latin-1")), delimiter=";")
    next(rows)
    wavelengths = np.asarray(next(rows)[17:], int)
    items = {}
    for row in rows:
        items.setdefault(row[0], []).append(np.asarray(row[17:], float))
    if len(items) != count or not np.array_equal(wavelengths, np.arange(400, 1001, 4)):
        raise ValueError("Unexpected object or wavelength count")
    return resample(wavelengths, (np.mean(v, axis=0) for v in items.values()))


def skin():
    # NIST v3 supplies the average of three readings from each subject.
    values = np.loadtxt(io.BytesIO(reference("skin.txt")), skiprows=8, encoding="latin-1",
                        delimiter=",", usecols=np.arange(0, 401, 4))
    return resample(values[:, 0], values[:, 1:].T)


def held_out():
    return {"plants": natural("plants", 302), "animals": natural("animals", 167),
            "stones": natural("stones", 63), "skin": skin()}


def development():
    return resample(camera_fidelity.WAVE, camera_fidelity.patches()[1])


def japan():
    """Morimoto et al., isolated final test using the authors' duplicate exclusions."""
    reader = csv.reader(io.StringIO(reference("japan.csv").decode("utf-8-sig")))
    next(reader)
    items = np.asarray([r[4:] for r in reader if r[2] == "TRUE"], float)
    sites = csv.reader(io.StringIO(reference("daylights.csv").decode("utf-8-sig")))
    next(sites)
    next(sites)
    rows = list(sites)
    lights = np.asarray([r[11:] for r in rows], float)
    if items.shape != (307, 81) or lights.shape != (118, 401):
        raise ValueError("Unexpected Japan data")
    return (resample(np.arange(380, 781, 5), items),
            [(spec.light(l), int(r[9])) for l, r in zip(lights, rows, strict=True)])


def cie_skin():
    rows = np.loadtxt(io.BytesIO(reference("cieskin.csv")), delimiter=",", skiprows=1)
    return resample(np.arange(400, 701, 10), rows)


def sensor_pairs():
    """Match published and predicted measurements by camera name.

    Keep multiple labs for a camera together. These are sensitivity stress
    tests, not validation of the X2D or Q1 hardware or of the ICCP estimator.
    """
    aliases = {
        "Leica_M8": "Leica-M8", "Olympus_EPL2": "Olympus-E-PL2",
        "Panasonic_DMC-LX3": "Panasonic-DMC-LX3", "Panasonic_DMCL-X5": "Panasonic-DMC-LX5",
        "Pentax_K5": "PENTAX-K-5", "Pentax_Q": "PENTAX-Q",
        "Sony_NEX5N": "Sony-NEX-5N", "Sony_NEX7": "Sony-NEX-7",
    }
    with ZipFile(io.BytesIO(reference("iccp.zip"))) as archive:
        def read(path):
            rows = np.loadtxt(io.BytesIO(archive.read(path)), delimiter=",", skiprows=1)
            if not np.array_equal(rows[:, 0], np.arange(400, 701, 10)):
                raise ValueError("Unexpected sensitivity sampling")
            weights = np.stack([np.interp(spec.NM, rows[:, 0], c, left=0, right=0)
                                for c in rows[:, 1:].T], axis=1)
            weights *= spec.INTEGRATE[:, None]
            weights[(spec.NM == 400) | (spec.NM == 700)] *= .5
            return weights

        predicted = {p.split("/")[-1].removeprefix("predicted-")[:-4]: p for p in archive.namelist()
                     if "/predictions/" in p and p.endswith(".csv")}
        for path in sorted(archive.namelist()):
            if "/ground-truths/" not in path or not path.endswith(".csv"):
                continue
            make, model, _ = path.split("/")[-1].split("_", 2)
            if make == "Canon":
                key = "Canon-EOS-" + model.replace("-Mk-", "-Mark-")
            elif make == "Nikon":
                key = "Nikon-" + model.upper()
            else:
                key = aliases.get(f"{make}_{model}")
            if key in predicted:
                yield key, read(predicted[key]), read(path)
