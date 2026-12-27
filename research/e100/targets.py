"""Read public Ektachrome K3 batch data from Wolf Faust's IT8.7/1 targets.

https://www.colorreference.de/targets/index.html
The files identify a film family. They cannot establish the exact emulsion,
incident exposure, or E100 rendering accuracy of a scene. Do not redistribute.
"""
from dataclasses import dataclass
from functools import lru_cache
import hashlib
import io
from pathlib import Path
from zipfile import ZipFile

import numpy as np

ROOT = Path(".work/cameras")
WAVE = np.arange(380, 781, 10)
HASHES = {
    "E180301": "2773921920a893ab880334adc1719d962087c60122bb5f83ce55056fd2bd80cd",
    "E201020": "40f13bbda9cfe9970f6db5b29c763e507b007f22a8b279854543a6f3938b3cbc",
    "E240220": "4535b861859f78c19e6af410ff9e6fa622dbc4acad6afc0987f923955f5b977a",
    "E190304": "9c72789c9dd21f104be6bf138ec9fd25be7bd3f542477402c58c17642350403a",
    "E190811": "174dfcc0e1dd11bee3a7a02955e35fe597036fad0d3898c8b49b9c4bda6d7393",
    "E200408": "ac0cb8849e7b132d25ebf3a0f5ebb34bb9e43933dfd723b1fcef7788f97a926d",
    "E210526": "c853150f390d720a245d1dc0ea635b40df1ff0a55a78352c77d83d4a14e4552d",
    "E211127": "e73f569876cff78f9528a3d801a258d4f0a95d6793e9d33a418ba4d5eff20922",
    "E220910": "6d3e9fc0a2210ef51a118eb335b3f7976090451afc0783b4214f563e7c38898e",
}


@dataclass(frozen=True)
class Target:
    name: str
    ids: np.ndarray
    densities: np.ndarray
    visual: np.ndarray
    lab: np.ndarray
    transmission: np.ndarray


def verified(name):
    if name not in HASHES:
        raise ValueError("Unknown K3 batch")
    data = (ROOT / f"{name}.zip").read_bytes()
    if hashlib.sha256(data).hexdigest() != HASHES[name]:
        raise ValueError(f"Unexpected K3 archive for {name}")
    return data


@lru_cache(maxsize=12)
def batch(name):
    def rows(path, size):
        text = archive.read(path).decode("latin1").replace("\r", "")
        if ('MATERIAL "For Kodak Ektachrome Product Family"' not in text
                or 'DIFFUSE_GEOMETRY "opal"' not in text or 'NUMBER_OF_SETS 288' not in text):
            raise ValueError("Unknown target material, geometry or patch count")
        table = text.split("\nBEGIN_DATA\n")[1].split("END_DATA")[0]
        return np.asarray(table.split()).reshape(288, size)

    with ZipFile(io.BytesIO(verified(name))) as archive:
        readings = rows(f"{name}/{name}.txt", 18)
        spectra = rows(f"{name}/EXTRAS/{name}.cgt", 91)
    if not np.array_equal(readings[:, 0], spectra[:, 0]) or len(set(readings[:, 0])) != 288:
        raise ValueError("Target correspondence mismatch")
    if not np.all(spectra[:, 9::2].astype(float) == WAVE):
        raise ValueError("Unexpected K3 spectral bands")
    transmission = spectra[:, 10::2].astype(float) * .01
    if not np.all((transmission > 0.) & (transmission <= 1.)):
        raise ValueError("Invalid K3 transmission")
    return Target(name, readings[:, 0], readings[:, 9:12].astype(float),
                  readings[:, 12].astype(float), readings[:, 4:7].astype(float), transmission)
