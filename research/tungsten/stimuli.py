"""Independent materials and light sources for checking RGB-to-film exposure."""
import csv
from functools import lru_cache
from io import BytesIO, StringIO

import colour
import numpy as np

from . import chemistry as chem
from .prepare import AUDIT, LAMPS, SENSORS
from .source import checked


def resample(wavelengths, rows):
    values = np.stack([np.interp(chem.NM, wavelengths, y) for y in rows])
    if not np.isfinite(values).all() or values.min() < -.01:
        raise ValueError("Invalid spectral factor")
    return np.maximum(values, 0.)


def collections():
    """Combine repeated measurements of the same object before giving it one vote."""
    bank = colour.SDS_COLOURCHECKERS["BabelColor Average"]
    yield "chart", np.stack([np.interp(chem.NM, s.wavelengths, s.values) for s in bank.values()])
    for name, count in (("plants", 302), ("animals", 167), ("stones", 63)):
        data = checked(name + ".csv", AUDIT).decode("latin1")
        lines = csv.reader(StringIO(data), delimiter=";")
        next(lines)
        wavelengths = np.asarray(next(lines)[17:], int)
        objects = {}
        for line in lines:
            objects.setdefault(line[0], []).append(np.array(line[17:], float))
        if len(objects) != count or not np.array_equal(wavelengths, np.arange(400, 1001, 4)):
            raise ValueError("Unexpected natural samples")
        yield name, resample(wavelengths, (np.mean(seq, axis=0) for seq in objects.values()))
    # NIST v3 has the average and three individual readings per person.
    skin = np.loadtxt(BytesIO(checked("skin.txt", AUDIT)), skiprows=8, encoding="latin1",
                      delimiter=",", usecols=np.arange(0, 401, 4))
    yield "skin", resample(skin[:, 0], skin[:, 1:].T)
    table = csv.reader(StringIO(checked("japan.csv", AUDIT).decode("utf-8-sig")))
    next(table)
    selected = np.asarray([row[4:] for row in table if row[2] == "TRUE"], float)
    if selected.shape != (307, 81):
        raise ValueError("Unexpected material count")
    yield "japan", resample(np.arange(380, 781, 5), selected)


@lru_cache(maxsize=8)
def lica(name):
    data = checked(name + ".txt", LAMPS).decode("latin1")
    rows = np.loadtxt([s for s in data.splitlines() if s and s[0].isdigit()])
    if rows.shape != (601, 2) or not np.array_equal(rows[:, 0], np.arange(300, 901)):
        raise ValueError("Unexpected lamp measurements")
    return chem.illuminant(np.interp(chem.NM, rows[:, 0], rows[:, 1]))


def lamps():
    for name in ("T3200", "D55", "D65", "FL11", "LED-B1", "LED-B5"):
        yield name, chem.lamp(name)
    for key in LAMPS:
        yield key[:-4], lica(key[:-4])
    led = np.loadtxt(BytesIO(checked("led.csv", AUDIT)), delimiter=",")
    if led.shape != (29, 176):
        raise ValueError("Unexpected LED array")
    for i, row in enumerate(led):
        # The measurement range ends at 700 nm. Do not invent a flat red tail.
        yield f"Brendel{i+1}", chem.illuminant(np.interp(chem.NM, np.arange(350, 701, 2),
                                                         row, left=0., right=0.))


@lru_cache(maxsize=2)
def predicted(camera):
    data = np.loadtxt(BytesIO(checked(camera + ".csv", SENSORS)), delimiter=",", skiprows=1)
    if data.shape != (31, 4) or not np.array_equal(data[:, 0], np.arange(400, 701, 10)):
        raise ValueError("Unknown camera estimate")
    return chem.QUAD[:, None] * np.stack([np.interp(chem.NM, data[:, 0], v, left=0., right=0.)
                                        for v in data[:, 1:].T], 1)
