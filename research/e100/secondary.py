"""Read Kodak 5294/7294 p.3 as a *separate* check on grain vs density.

This is a related motion picture stock. No values are used by the E100 renderer.
The diagnostic uses relative trends only, not the scale of the channel readings.
"""
import csv
import hashlib
import io
from pathlib import Path

import numpy as np

ROOT = Path(".work/cameras")
SOURCE = "3662edeefc00be8a0233df493e424452e7aea2d8cd672354808b64d46fa76dd6"


def trends(im):
    # The printed tick marks are not equally spaced log intervals.
    ticks = [286, 323, 339.5, 356.5, 373, 406, 441, 458, 475, 493, 520]
    scale = np.log([.10, .05, .04, .03, .02, .01, .005, .004, .003, .002, .001])
    for i, cross in enumerate((436, 474, 413)):
        for x in range(310, 683):
            col = im[:, x]
            ink = np.flatnonzero((col.argmax(1) == i) & (np.ptp(col, axis=1) > 75))
            groups = np.split(ink, np.where(np.diff(ink) > 3)[0] + 1)
            if len(groups) != 2 or min(map(len, groups)) < 2:
                continue
            upper, lower = [pixels.mean() for pixels in groups]
            if lower - upper < 8 or abs(x - cross) < 8:
                continue
            response, grain = (upper, lower) if x < cross else (lower, upper)
            density = (521 - response) / 122.5
            sigma = np.exp(np.interp(grain, ticks, scale))
            yield i, x, f"{density:.6f}", f"{sigma:.7f}"


def extract():
    import pdfplumber

    data = (ROOT / "5294.pdf").read_bytes()
    if hashlib.sha256(data).hexdigest() != SOURCE:
        raise ValueError("Unexpected motion picture reference")
    with pdfplumber.open(io.BytesIO(data)) as doc:
        image = doc.pages[2].images[0]
        if image["srcsize"] != (820, 620):
            raise ValueError("Unexpected chart size")
        im = np.frombuffer(image["stream"].get_data(), np.uint8).reshape(620, 820, 3)
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(("channel", "x", "density", "sigma"))
    writer.writerows(trends(im))
    return buf.getvalue().encode("ascii")


if __name__ == "__main__":
    data = extract()
    path = ROOT / "5294_grain.csv"
    path.write_bytes(data)
    print(hashlib.sha256(data).hexdigest(), path)
