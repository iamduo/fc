"""Read Kodak E-4000's vector graphs with a wavelength-resolved exposure integral.

The exposure weights integrate a piecewise-linear input spectrum exactly up to
quadrature error. A hard endpoint at the end of each sensitometry trace prevents
a broad interpolation ramp through an unreported part of the spectrum.
"""
import csv
import hashlib
import io

import numpy as np

from research import e100_chart as ss, e100_density_chart as dd

PATH = ss.LOCAL / "e100_nm.csv"


def exposure_weights(path, order=8):
    """Integral of each linear hat function against the drawn sensitivity curve."""
    start, end = (250 + 500 * (x - ss.X250) / (ss.X750 - ss.X250)
                  for x in [path[0][1][0], path[-1][-1][0]])
    nodes, weights = np.polynomial.legendre.leggauss(order)
    output = np.zeros(401)
    breaks = [250 + 500 * (step[-1][0] - ss.X250) / (ss.X750 - ss.X250) for step in path]
    edges = np.unique([*np.arange(np.ceil(start), np.ceil(end)), *breaks])
    for a, b in zip(edges[:-1], edges[1:], strict=True):
        i = int((a + b) * .5)
        samples = (a + b) * .5 + nodes * (b - a) * .5
        contribution = weights * [ss.sensitivity(path, v) for v in samples] * (b - a) * .5
        output[i-380] += contribution @ (i + 1 - samples)
        output[i-379] += contribution @ (samples - i)
    return output


def sample_dyes(paths, nm):
    x = dd.X400 + (dd.X700 - dd.X400) * (min(700, max(400, nm)) - 400) / 300
    return [1.4 * (dd.DYE_ZERO - dd.ordinate(path, x)) / (dd.DYE_ZERO - dd.Y14) for path in paths]


def extract(pdf):
    sens = ss.read_paths(pdf)
    _, dyes = dd.read_paths(pdf)
    integral = np.stack([exposure_weights(path) for path in sens], axis=1)
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(("nm", "red_weight", "green_weight", "blue_weight", "cyan", "magenta", "yellow", "neutral"))
    for nm, row in enumerate(integral, 380):
        writer.writerow([nm, *(f"{v:.11g}" for v in (*row, *sample_dyes(dyes, nm)))])
    return buf.getvalue().encode("ascii")


if __name__ == "__main__":
    data = extract(ss.LOCAL / "E4000.pdf")
    PATH.write_bytes(data)
    print(hashlib.sha256(data).hexdigest(), PATH)
