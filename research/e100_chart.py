"""Read E100 spectral sensitivity from Kodak Alaris E-4000, August 2018, p. 4.

Source graph F009_0526AC (E-6, 1/10 second, equivalent neutral density 1.0)
https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf#page=4

Run from the repository root with pdfplumber 0.11.9. Keep the PDF and
extracted CSV in .work/cameras for local research. The curves represent a
typical coating at one density. This probe assumes zero sensitivity beyond
each drawn path. Neither the missing tails nor a particular roll are known.
"""

import argparse
import csv
import hashlib
import io
from pathlib import Path


PDF_SHA256 = "d6e6fa1497c4fc16010997b1a8510d9df3b4692e34c48599c8a4338d5768fab6"
LOCAL = Path(".work/cameras")
# Grid boundary intersections in PDF points, measured from top left.
X250, X750 = 74.340, 274.886
Y_PLUS_2, Y_MINUS_2 = 106.967, 258.499


def cubic(a, b, c, d, t):
    u = 1 - t
    return u**3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t**3 * d


def sensitivity(path, nm):
    """Project a wavelength onto a monotone path and undo the log10 axis."""
    x = X250 + (X750 - X250) * (nm - 250) / 500
    x0, y0 = path[0][1]
    if x < x0 or x > path[-1][-1][0]:
        return 0.0
    for segment in path[1:]:
        x1, y1 = segment[-1]
        if x <= x1:
            if segment[0] == "l":
                y = y0 + (y1 - y0) * (x - x0) / (x1 - x0)
            else:
                # Solve x(t) on the Bézier before evaluating y(t).
                (_, (xa, ya), (xb, yb), _) = segment
                lo, hi = 0.0, 1.0
                for _ in range(48):
                    t = (lo + hi) / 2
                    if cubic(x0, xa, xb, x1, t) < x:
                        lo = t
                    else:
                        hi = t
                y = cubic(y0, ya, yb, y1, (lo + hi) / 2)
            return 10 ** (2 - 4 * (y - Y_PLUS_2) / (Y_MINUS_2 - Y_PLUS_2))
        x0, y0 = x1, y1
    raise ValueError("Missing E100 curve segment")


def read_paths(pdf):
    import pdfplumber

    data = pdf.read_bytes()
    if hashlib.sha256(data).hexdigest() != PDF_SHA256:
        raise ValueError("Expected the August 2018 Kodak E-4000 PDF matching PDF_SHA256")
    with pdfplumber.open(io.BytesIO(data)) as document:
        curves = document.pages[3].curves
        # Red-, green- and blue-sensitive layers form cyan, magenta and yellow.
        paths = [curves[i]["path"] for i in (27, 25, 26)]
    for path, expected in zip(paths, (102, 110, 106)):
        xs = [point[0] for segment in path for point in segment[1:]]
        if (len(path) != expected or path[0][0] != "m"
                or any(s[0] not in ("l", "c") for s in path[1:])
                or any(a >= b for a, b in zip(xs, xs[1:]))):
            raise ValueError("Unexpected E100 path geometry. Check pdfplumber version.")
    return paths


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pdf", nargs="?", type=Path, default=LOCAL / "E4000.pdf")
    parser.add_argument("--output", type=Path, default=LOCAL / "e100.csv")
    args = parser.parse_args()
    paths = read_paths(args.pdf)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="", encoding="ascii") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(("wavelength_nm", "red", "green", "blue"))
        for nm in range(380, 781, 5):
            writer.writerow([nm, *(f"{sensitivity(path, nm):.10g}" for path in paths)])
    print(hashlib.sha256(args.output.read_bytes()).hexdigest(), args.output)


if __name__ == "__main__":
    main()
