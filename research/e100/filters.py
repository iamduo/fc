"""Recover two independent tungsten filter curves for a check against E-4000 p.1.

Kodak Wratten 2 80A and 80B, not the original gelatin filters in the data sheet.
The input lamp and meter and the unspecified filter tails introduce uncertainty.
"""
import csv
import hashlib
import io
from pathlib import Path

import numpy as np

SOURCE = "cc9ffab48dc3c645759328f2c014d4bb68d9c820fdc98fe67a68de323088d6ae"
ROOT = Path(".work/cameras")


def extract():
    import pdfplumber

    data = (ROOT / "W80.pdf").read_bytes()
    if hashlib.sha256(data).hexdigest() != SOURCE:
        raise ValueError("Unexpected Wratten 80 reference")
    with pdfplumber.open(io.BytesIO(data)) as doc:
        page = doc.pages[0]
        a = [page.lines[-3]["path"][0][1], *(point[1] for point in page.curves[1]["path"]),
             page.lines[-2]["path"][-1][1]]
        # 80B is drawn as short quadrilaterals, take the center of each one.
        b = [np.mean([point[1] for point in item["path"]], axis=0) for item in page.curves[2:200]]
    if (len(a), len(b)) != (180, 198):
        raise ValueError("Unexpected calibration paths")

    def density(points):
        x, y = np.asarray(points).T
        if np.any(np.diff(x) < 0):
            raise ValueError("Unexpected path order")
        wavelengths = 400 + 300 * (x - 105.919) / (654.079 - 105.919)
        return np.interp(np.arange(380, 781), wavelengths, (475.44 - y) / 125.28)

    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(("nm", "80A", "80B"))
    for nm, (a, b) in enumerate(zip(density(a), density(b), strict=True), 380):
        writer.writerow((nm, f"{a:.7f}", f"{b:.7f}"))
    return buf.getvalue().encode("ascii")


if __name__ == "__main__":
    data = extract()
    path = ROOT / "w80.csv"
    path.write_bytes(data)
    print(hashlib.sha256(data).hexdigest(), path)
