"""Digitize Kodak E100 Status A and diffuse spectral dye densities.

Kodak Alaris E-4000, August 2018, pp. 3–4, F009_0524AC and F009_0527AC.
https://www.kodakprofessional.com/sites/default/files/wysiwyg/pro/resources/e4000_ektachrome_100.pdf

Run with pdfplumber 0.11.9 from the repository root. The Status A graph
is a daylight 1/100 s step exposure, E-6. Keep its actual exposure range
and the combined knots of its three piecewise-linear traces. The spectral
graph shows dyes normalized for a visual neutral of density 1.0 under a
5000 K source. Its unlabeled upper trace is reported separately as neutral.
The sheet supplies no independent clear-base spectrum.
"""
import argparse
import csv
import hashlib
import io
from pathlib import Path

if __package__:
    from .e100_chart import LOCAL, PDF_SHA256, cubic
else:
    from e100_chart import LOCAL, PDF_SHA256, cubic


# Graph frame intersections in PDF points from the upper left of each page.
X_MINUS3, X_PLUS1, Y4, Y0 = 368.719, 553.911, 358.595, 542.966
X400, X700, Y14, DYE_ZERO = 70.640, 271.101, 349.656, 501.079
HASHES = {
    "e100_status_a.csv": "c839dc0e8bdc9bbc7d9748009f85f37e6285c12fd378075b504732f88de03d71",
    "e100_dyes.csv": "2e3980083a837fda44bd871d7ea9ee9ffd14047233c0d141150fe616a3c2f2ad",
}


def read_paths(pdf):
    data = pdf.read_bytes()
    if hashlib.sha256(data).hexdigest() != PDF_SHA256:
        raise ValueError("Expected Kodak E-4000, August 2018")
    import pdfplumber

    with pdfplumber.open(io.BytesIO(data)) as document:
        response = [c["path"] for c in document.pages[2].curves[4:7]]  # R, G, B
        page = document.pages[3]
        dyes = [page.curves[i]["path"] for i in (34, 33, 32, 35)]  # C, M, Y, combined
        # Yellow's final straight segment is a separate PDF drawing object.
        tail = page.lines[34]["path"]
        if tail[0][1] != dyes[2][-1][-1]:
            raise ValueError("Disconnected yellow tail")
        dyes[2] = dyes[2] + tail[1:]
    for path, size in zip(response + dyes, (58, 64, 62, 65, 61, 45, 52), strict=True):
        xs = [pt[0] for op in path for pt in op[1:]]
        if (len(path) != size or path[0][0] != "m"
                or any(s[0] not in ("l", "c") for s in path[1:])
                or any(a >= b for a, b in zip(xs, xs[1:]))):
            raise ValueError("Unexpected graph geometry. Check pdfplumber version.")
    return response, dyes


def ordinate(path, x):
    """Invert the x coordinate on a monotone path. Hold endpoints outside it."""
    x0, y0 = path[0][1]
    if x <= x0:
        return y0
    for segment in path[1:]:
        x1, y1 = segment[-1]
        if x <= x1:
            if segment[0] == "l":
                return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
            _, (xa, ya), (xb, yb), _ = segment
            lo, hi = 0.0, 1.0
            for _ in range(48):
                t = (lo + hi) / 2
                if cubic(x0, xa, xb, x1, t) < x:
                    lo = t
                else:
                    hi = t
            return cubic(y0, ya, yb, y1, (lo + hi) / 2)
        x0, y0 = x1, y1
    return y0


def status_a(paths):
    knots = sorted({segment[-1][0] for path in paths for segment in path})
    for x in knots:
        log_h = -3 + 4 * (x - X_MINUS3) / (X_PLUS1 - X_MINUS3)
        yield [log_h, *(4 * (Y0 - ordinate(path, x)) / (Y0 - Y4) for path in paths)]


def spectral_dyes(paths):
    for nm in range(380, 781, 5):
        # Kodak stops at 400 and 700 nm. Constant tails are a model assumption.
        x = X400 + (X700 - X400) * (min(700, max(400, nm)) - 400) / 300
        yield [nm, *(1.4 * (DYE_ZERO - ordinate(path, x)) / (DYE_ZERO - Y14) for path in paths)]


def tables(pdf):
    response, dyes = read_paths(pdf)
    output = {}
    for name, header, rows in (
        ("e100_status_a.csv", ("log10_lux_seconds", "red", "green", "blue"), status_a(response)),
        ("e100_dyes.csv", ("wavelength_nm", "cyan", "magenta", "yellow", "neutral"), spectral_dyes(dyes)),
    ):
        buf = io.StringIO()
        writer = csv.writer(buf, lineterminator="\n")
        writer.writerow(header)
        writer.writerows([f"{value:.10g}" for value in row] for row in rows)
        data = buf.getvalue().encode("ascii")
        if hashlib.sha256(data).hexdigest() != HASHES[name]:
            raise ValueError(f"Unexpected extraction hash for {name}")
        output[name] = data
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pdf", nargs="?", type=Path, default=LOCAL / "E4000.pdf")
    parser.add_argument("--output-dir", type=Path, default=LOCAL)
    args = parser.parse_args()
    data = tables(args.pdf)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for name, content in data.items():
        path = args.output_dir / name
        path.write_bytes(content)
        print(hashlib.sha256(content).hexdigest(), path)


if __name__ == "__main__":
    main()
