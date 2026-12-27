"""Older Wolf Faust K3 references for a separate, post-freeze R7 check.

Run `python -m research.e100.r7_history --fetch` to obtain missing local
archives from https://www.colorreference.de/targets/ or omit --fetch to
verify offline. Do not redistribute the archives or patch tables.

The files name the Kodak Ektachrome family, with production tags from
September 2011 to March 2017. The exact emulsion and exposures are unknown.
E141011 repeats the E140430 measurements. Use unique_batches() to avoid
weighting them twice, or batches() to check all eleven published sets.
"""
import argparse
import hashlib
import io
from pathlib import Path
import subprocess
from zipfile import ZipFile

import numpy as np

from research.e100 import targets


ROOT = Path(".work/r7-holdout")
HASHES = {
    "E130315": "646e67b4b89905901f208babbee0765876c7eca326b6b5ca1c4bfcffaad47d2f",
    "E130401": "7075ebfc7a2f2f253fd9d0c40c6ab7ca5c8db394a736aa7d2fba826eb92b2142",
    "E131102": "56b427bb50712c1a9f8997ee760586d0ea0919a6d1a5744be701d13c9eb0cdd9",
    "E140430": "f1088709ce779250f92695388846fd5e4a570aac5e32e9d70304e5519f0dd057",
    "E141011": "692a06abb02be086d1e71b07881d59124125315546af366c769f77f4f9e4c1bc",
    "E141027": "620dbcc65ed917c1fb7f514bacae67d9b620c864b19e076b9fa992d5834651f9",
    "E150202": "246e3d1c1fab6717fff9b0a745a59ad25f8dfb90327958b70365746eb77fb86a",
    "E160310": "815031b68f4d8137071613bc2e16f8a9144e2fc2020d115f5bf90c845db36d53",
    "E160618": "17decb9db2df19109de8d1ab71b30b3eb1f40982f06ed3152c1e55dd2dfb7f8e",
    "E170320": "aeafdad15c04ff3daab0fb256f4aec708e4a71168208431776bbbb07048a5018",
    "E171008": "5966d5da374cb98a27250398b67c2a4b918d7b4a2acba991bae55e11b2e1eb5e",
}


def _verified(name, fetch=False):
    path = ROOT / f"{name}.zip"
    download = fetch and not path.exists()
    if download:
        data = subprocess.check_output([
            "curl", "-fsSL", "--proto", "=https", "--retry", "2", "--max-time", "120",
            "--max-filesize", "1000000", f"https://www.colorreference.de/targets/{name}.zip",
        ])
    else:
        data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != HASHES[name]:
        raise ValueError(f"Unexpected K3 archive for {name}")
    if download:
        ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        with path.open("xb") as stream:
            stream.write(data)
    return data


def _table(archive, path, columns):
    text = archive.read(path).decode("latin1").replace("\r", "")
    if ('MATERIAL "For Kodak Ektachrome Product Family"' not in text
            or 'DIFFUSE_GEOMETRY "opal"' not in text or "NUMBER_OF_SETS 288" not in text
            or "light D50, viewing angle 2" not in text):
        raise ValueError(f"Unexpected target description in {path}")
    fields = text.split("\nBEGIN_DATA_FORMAT\n")[1].split("END_DATA_FORMAT")[0].split()
    if fields != columns:
        raise ValueError(f"Unexpected fields in {path}")
    rows = text.split("\nBEGIN_DATA\n")[1].split("END_DATA")[0]
    return np.asarray(rows.split()).reshape(288, len(fields))


def _batch(name):
    common = "SAMPLE_ID XYZ_X XYZ_Y XYZ_Z LAB_L LAB_A LAB_B LAB_C LAB_H".split()
    labels = "D_RED D_GREEN D_BLUE D_VIS STDEV_X STDEV_Y STDEV_Z MEAN_DE STDEV_DE".split()
    bands = ["SPECTRAL_NM", "SPECTRAL_PCT"] * len(targets.WAVE)
    with ZipFile(io.BytesIO(_verified(name))) as archive:
        readings = _table(archive, f"{name}/{name}.txt", common + labels)
        spectra = _table(archive, f"{name}/EXTRAS/{name}.cgt", common + bands)
    ids = readings[:, 0]
    if not np.array_equal(ids, spectra[:, 0]) or len(np.unique(ids)) != len(ids):
        raise ValueError(f"Patch correspondence mismatch for {name}")
    if not np.all(spectra[:, 9::2].astype(float) == targets.WAVE):
        raise ValueError(f"Unexpected wavelengths for {name}")
    transmission = spectra[:, 10::2].astype(float) * .01
    if not np.all((transmission > 0.) & (transmission <= 1.)):
        raise ValueError(f"Invalid transmission for {name}")
    # Use mean Lab from the reference file, not Lab recomputed from mean spectra.
    return targets.Target(name, ids, readings[:, 9:12].astype(float),
                          readings[:, 12].astype(float), readings[:, 4:7].astype(float), transmission)


def batches() -> tuple[targets.Target, ...]:
    """Load all eleven pinned archives offline without changing other cohorts."""
    return tuple(_batch(name) for name in HASHES)


def unique_batches() -> tuple[targets.Target, ...]:
    """Count each distinct set of measured patches once."""
    groups = batches()
    index = {g.name: g for g in groups}
    for field in ("ids", "densities", "visual", "lab", "transmission"):
        if not np.array_equal(getattr(index["E140430"], field), getattr(index["E141011"], field)):
            raise ValueError("Expected identical E140430 and E141011 patch measurements")
    return tuple(g for g in groups if g.name != "E141011")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="Download missing archives")
    if parser.parse_args().fetch:
        for name in HASHES:
            _verified(name, fetch=True)
    print(f"Verified {len(HASHES)} K3 archives with {len(unique_batches())} distinct sets")
