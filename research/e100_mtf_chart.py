"""Extract Kodak E-4000 (August 2018) page 3, graph F009_0523AC. Local research.

Run python -m research.e100_mtf_chart with NumPy and pdfplumber 0.11.9.
No curve data is shipped. Use the same pinned PDF as research.e100_chart.
"""
import csv
import hashlib
import io

import numpy as np

from research.e100_chart import LOCAL, PDF_SHA256, cubic


def extract(pdf):
    import pdfplumber

    data = pdf.read_bytes()
    if hashlib.sha256(data).hexdigest() != PDF_SHA256:
        raise ValueError("Expected Kodak E-4000 August 2018")
    with pdfplumber.open(io.BytesIO(data)) as doc:
        paths = [doc.pages[2].curves[k]["path"] for k in (2, 1, 0)]
    if [len(path) for path in paths] != [37, 38, 40]:
        raise ValueError("Unexpected MTF chart geometry")
    frequencies = np.geomspace(2.55, 81.5, 128)
    values = []
    for path in paths:
        pts = [path[0][1]]
        for segment in path[1:]:
            if segment[0] == "l":
                pts.append(segment[1])
            elif segment[0] == "c":
                p = np.array([pts[-1], *segment[1:]])
                pts.extend(cubic(*p, np.arange(1, 101)[:, None] / 100))
            else:
                raise ValueError("Unexpected MTF curve segment")
        x, y = np.asarray(pts).T
        # Log-log grid. X crosses 1 and 100 cycles/mm at 357.643, 503.369 pt.
        # Y crosses 100% and 1% at 146.922, 279.670 pt from the page top.
        f = 10 ** (2 * (x - 357.643) / (503.369 - 357.643))
        mtf = 10 ** (2 * (146.922 - y) / (279.670 - 146.922))
        if not (np.all(np.diff(f) > 0) and f[0] <= frequencies[0] and f[-1] >= frequencies[-1]):
            raise ValueError("Unexpected frequency range")
        values.append(np.interp(frequencies, f, mtf))
    return np.column_stack((frequencies, *values))


if __name__ == "__main__":
    table = extract(LOCAL / "E4000.pdf")
    destination = LOCAL / "e100_mtf.csv"
    with destination.open("w", newline="", encoding="ascii") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(("cycles_per_mm", "red", "green", "blue"))
        writer.writerows([[f"{v:.9g}" for v in row] for row in table])
    print(hashlib.sha256(destination.read_bytes()).hexdigest(), destination)
