"""Extract only the spectral columns of CIE 256:2025 DS1 for private evaluation.

Source © CIE 2025, https://doi.org/10.25039/TR.256.2025.DS1
Keep the original and numeric subset in ignored storage. Neither is training data.
"""
import csv
import hashlib
import io
from pathlib import Path

FILE = Path(".work/cameras/cieskin.xlsx")
SOURCE = "c250acec01798cf35f2c5ab32e2d33bfdfc8be85444ba5aaa82b1096aad30c07"


def extract():
    import openpyxl
    import numpy as np

    data = FILE.read_bytes()
    if hashlib.sha256(data).hexdigest() != SOURCE:
        raise ValueError("Unexpected CIE workbook")
    book = openpyxl.load_workbook(io.BytesIO(data), read_only=True, data_only=True)
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    rows = book["Database"].iter_rows(values_only=True, min_row=12, min_col=18, max_col=48)
    wavelength = next(rows)
    if tuple(range(400, 701, 10)) != wavelength:
        raise ValueError("Expected 400…700 nm")
    writer.writerow(wavelength)
    # Each numerical record gets one vote. One record contains a nonnumeric cell.
    count = 0
    for row in rows:
        if not all(isinstance(v, (int, float)) for v in row):
            continue
        if not all(np.isfinite(v) and 0 <= v <= 100 for v in row):
            raise ValueError("Out-of-range spectral measurement")
        writer.writerow([f"{v/100:.9g}" for v in row])
        count += 1
    book.close()
    if count != 11234:
        raise ValueError(f"Expected 11,234 spectral records, got {count}")
    return buf.getvalue().encode("ascii")


if __name__ == "__main__":
    values = extract()
    path = FILE.with_suffix(".csv")
    path.write_bytes(values)
    print(hashlib.sha256(values).hexdigest(), path)
