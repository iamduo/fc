"""Optional field measurements. The seven renderer downloads are sufficient to make slides.

Read the numerical radiance files only. No imagery, personal RAWs, or calibration
profiles from the released software enter this audit. See Independent-E100-R2.md.
"""
import csv
import gzip
import hashlib
import io
import subprocess
from zipfile import ZipFile

import numpy as np

from research.e100 import prepare, spectral as spec

CORNELL = ("https://raw.githubusercontent.com/spectralskylight/sky-measurements-2014/"
           "f915674fc632593b03edd3068d09902924449bd9/data/")
SESSIONS = (
    ("2013-05-27___09.30.00", "7d14e0e1667a33e956031f1b77eca97938272e7b42c4c15dcdc99aaad53bdd3a"),
    ("2013-05-27___09.45.00", "e950564cd015a48beedc08438ea7322aad3ce37c55f5f2c62373fd0c8962f510"),
    ("2013-05-27___10.00.00", "67f6795db4aeb47929ae4f681efbf9ca041733581a153c1f73bfe9a1e03040c8"),
    ("2013-05-27___10.15.00", "f05f4800981157af91aa9a7f285353a09516e726803bb0297c955bb35a759d27"),
    ("2013-05-27___10.30.00", "d91ab7c575984fba2c571dacfd891f857c8e57b6a62f2828165b09fac6ece894"),
    ("2013-05-27___10.45.00", "ba1c87ca833ce7308f1b32c5174c29efa0b61e3fe08daae4d226604424aafba8"),
    ("2013-05-27___11.00.00", "4045cb93fd1d6595ba8de720f54669b73e456b936b89c51ca2be1a261a628088"),
    ("2013-05-27___11.15.00", "b35bab9e28d08695a313915d3a853d221f60ed90b54e19cbd794c03251673337"),
    ("2013-05-27___11.30.00", "9fe37d2a262753f24d6cd133db779a7e0f8d6b694a5ec030c447dff37aad1fdb"),
    ("2013-05-27___11.45.00", "14a43c74a8a4c33f91030d9726d8ab298055daa9bbe4fd37c02e49bb0513455f"),
    ("2013-05-27___12.00.00", "05ccb29ca34a054cf8018c71cd05a3440e74d2f9620c929987a75642a0bcf378"),
    ("2013-05-27___12.15.00", "3a9e26a5d366c978dca1f94924679b0e3c0101de553d147ce60c7b8647a97543"),
    ("2013-05-27___12.30.00", "627489da4f4941956186f4d3e10f3defbe41408a310f0fe7b312bf5473caa665"),
    ("2013-05-27___12.45.00", "8172248a39f87a6f12c137ac1c0d154575aa58706a303b31ab2d0ca0c0ac4539"),
    ("2013-05-27___13.30.00", "2869ab8abfc2e85aedda095e10f0db24b901b747e1cd13d9e6dea716c72b4cde"),
    ("2013-09-24___07.50.00", "9f85d51fe8f4587f4cddd9377abeb5183fc271225333d45e172a50fd8462149e"),
    ("2013-09-24___13.10.00", "93ceb9a8445f9961745f4d772f8c1de73e06c4d8070c6fd0fe9b16f1853842a1"),
    ("2013-09-24___13.20.00", "123458e034ca3e0be3bb67d19c9ef148c216a3c1a23df490e6348e4e3af4e540"),
    ("2013-09-24___13.30.00", "f74de1925f489caa42d1002b59876fc0888430093033a7568512fa6a2f5eea3a"),
    ("2013-09-24___13.40.00", "90c01b2a0067466a568f5037cf472555dc5c6ea3b5cbe05d7e54ddf0a5f27c57"),
)
DATA = {
    "water.zip": ("f5ad5106d5fd74f0d874085a23e4189302e7409aed9f82d629ae6cdb47d21f14",
                  "https://download.pangaea.de/dataset/948492/files/GLORIA-2022.zip"),
    "sfu.gz": ("4ae6c8268c0ea72365c4e980d029a49fd8fdc0d8402d74e3ea8a7f1272b4dce7",
               "https://www.cs.sfu.ca/~colour/data/colour_constancy_synthetic_test_data/reflect_db.reflect.gz"),
    "soil.xlsx": ("389854f0f02736b2bb1dda5a03e9379cbfd96df9a80538f3ad1216b3100325a5",
                  "https://zenodo.org/records/8346858/files/MSC_spectral_reflectance.xlsx?download=1"),
}
for i, (stem, checksum) in enumerate(SESSIONS):
    DATA[f"cornell-{i:02d}.7z"] = (checksum, f"{CORNELL}{stem[:10]}/RADIANCE/{stem}.7z")


def load(name, fetch=False):
    digest, url = DATA[name]
    path = prepare.ROOT / name
    if fetch and not path.exists():
        print("Reading", url, flush=True)
        raw = subprocess.check_output(["curl", "-fsSL", "--proto", "=https", "--max-time", "180",
                                       "--retry", "2", "--max-filesize", "65000000", url])
        prepare.keep(name, digest, raw)
    result = path.read_bytes()
    if hashlib.sha256(result).hexdigest() != digest:
        raise ValueError(f"Unexpected public measurement in {name}")
    return result


def cornell(fetch=False):
    """81 directions per session. Two archives also contain raw instrument counts."""
    scans = []
    for i in range(len(SESSIONS)):
        name = f"cornell-{i:02d}.7z"
        load(name, fetch)
        # macOS tar uses libarchive. Do not unpack any archive to disk.
        records = subprocess.check_output(["/usr/bin/tar", "-xOf", prepare.ROOT/name, "*.asd.rad.txt"])
        rows = []
        for entry in records.split(b"Wavelength")[1:]:
            table = np.loadtxt(entry.splitlines()[31:432])
            if not np.array_equal(table[:, 0], spec.NM):
                raise ValueError("Unexpected radiance wavelengths")
            rows.append(table[:, 1])
        scans.append(rows)
    spectra = spec.spectrum(scans)
    if spectra.shape != (20, 81, 401) or np.any(spectra.sum(axis=2) == 0):
        raise ValueError("Incomplete sky measurement")
    return spectra


def surfaces(fetch=False):
    """Keep all fully sampled SFU records except the 24 Macbeth patches."""
    import openpyxl

    values = np.loadtxt(io.BytesIO(gzip.decompress(load("sfu.gz", fetch)))).reshape(1995, 101)
    keep = values.min(axis=1) > 0
    keep[38:62] = False
    sfu = np.stack([np.interp(spec.NM, np.arange(380, 781, 4), v) for v in values[keep]])
    book = openpyxl.load_workbook(io.BytesIO(load("soil.xlsx", fetch)), read_only=True, data_only=True)
    try:
        soil = np.asarray(list(book.active.iter_rows(min_col=4, values_only=True)), dtype=float)
    finally:
        book.close()
    if len(sfu) != 1326 or soil.shape != (444, 401) or not np.array_equal(soil[0], spec.NM):
        raise ValueError("Unexpected surface database")
    return {"sfu": spec.spectrum(sfu), "soil_chart": spec.spectrum(soil[1:])}


def water(fetch=False):
    """GLORIA 2022. Match each field measurement to its own incident spectrum."""
    with ZipFile(io.BytesIO(load("water.zip", fetch))) as archive:
        def read(name):
            with archive.open(f"GLORIA_2022/GLORIA_{name}.csv") as stream:
                yield from csv.reader(io.TextIOWrapper(stream, encoding="utf-8"))

        flags = read("qc_flags")
        if next(flags)[-1] != "Flagged":
            raise ValueError("Unknown GLORIA flag")
        ids = {row[0] for row in flags if row[-1] == "0"}

        def selected(name):
            rows = read(name)
            if next(rows)[31:432] != [f"{name}_{k}" for k in spec.NM]:
                raise ValueError("Wrong GLORIA grid")
            result = {}
            for row in rows:
                if row[0] in ids:
                    z = np.array(row[31:432], float)
                    if np.isfinite(z).all() and z.min() >= 0 and z.sum() > 0:
                        result[row[0]] = z
            return result

        light = selected("Es")
        for name, count in [("Lt", 773), ("Lsky", 695)]:
            rad = selected(name)
            both = sorted(light.keys() & rad.keys())
            if len(both) != count:
                raise ValueError("Changed GLORIA selection")
            yield name, np.stack([light[k] for k in both]), np.stack([rad[k] for k in both])
