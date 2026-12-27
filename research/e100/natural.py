"""Prepare private training inputs from S. Westland's Keele and Derby spectra.

https://stephenwestland.co.uk/spectra/index.htm
Derby, measured with V. Cheung. Keele, measured with H. Owens and J. Shaw.
Westland, Shaw and Owens (2000), Colour statistics of natural and man-made
surfaces, Sensor Review 20(1), 50–55. Never redistribute the archive with code.
"""
import csv
import hashlib
import io
from pathlib import Path

SOURCE = Path(".work/cameras/westland.xls")
SHA = "b007b6512c9b1ba6061df5b101146b924919e4486c39bb5910b7f6891be0228b"
COUNTS = (494, 404)


def extract():
    import xlrd

    data = SOURCE.read_bytes()
    if hashlib.sha256(data).hexdigest() != SHA:
        raise ValueError("Unexpected Westland workbook")
    w = xlrd.open_workbook(file_contents=data)
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    wavelengths = list(range(400, 701, 10))
    writer.writerow(wavelengths)
    for name, count in zip(("Derby Spectra", "Keele Spectra"), COUNTS, strict=True):
        sheet = w.sheet_by_name(name)
        if sheet.nrows != count + 1 or sheet.row_values(0)[1:] != [f"{v}nm" for v in wavelengths]:
            raise ValueError("Unexpected Westland spectra")
        for i in range(1, count + 1):
            writer.writerow([f"{v / 100:.9g}" for v in sheet.row_values(i)[1:]])
    return buf.getvalue().encode("ascii")


if __name__ == "__main__":
    data = extract()
    path = SOURCE.with_suffix(".csv")
    path.write_bytes(data)
    print(hashlib.sha256(data).hexdigest(), path)
