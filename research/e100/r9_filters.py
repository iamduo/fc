"""Read Kodak Wratten 2 density graphs for the R9 step-flash audit.

Source index: https://www.kodak.com/en/motion/page/wratten-2-filters/
US5399466A, Example 1 describes a 3000 K sensitometer with Wratten 29
and 99. US4729943 uses 29, 99 and 98 in additive exposures. These modern
graphs describe typical coatings. They do not identify the actual filters,
lamp, geometry or out-of-band rejection in US6737229B2. Filter 58 is an
alternative green tricolor filter for a sensitivity test only.

Use --fetch once to obtain the pinned public PDFs. All other use is offline.
"""
import argparse
from functools import lru_cache
import hashlib
import io
from pathlib import Path
import subprocess

import numpy as np

from research.e100 import spectral as spec

ROOT = Path(".work/r9-resources")
HASHES = {
    "29": "3058e22ce2d98004c84bf502d1f6ea5521c64414f5ebebff231dec775e40bd5c",
    "99": "33cbf8c4828adeda19db4d36f952023be0cbb7c982c3afe901487e29cd619907",
    "98": "4bef19ef02b12fe18a2a2f090d63de1a5ae7e1aab564600e0585db07e8e5ca09",
    "58": "a2305795138fe68adac82b963b90a62b3272674bb4f5f208a6207e8b74e82beb",
}


def _verified(name, fetch=False):
    if name not in HASHES:
        raise ValueError("Expected a supported Wratten 2 filter")
    path = ROOT/f"W2-{name}.pdf"
    download = fetch and not path.exists()
    if download:
        family = "Special-Dye-Color" if name == "98" else "Basic-Color"
        url = f"https://www.kodak.com/content/products-brochures/Film/{family}-Filters-{path.name}"
        data = subprocess.check_output(["curl", "--proto", "=https", "-fsSL", "--max-time", "40",
                                        "--max-filesize", "2000000", "--retry", "2", url])
    else:
        data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != HASHES[name]:
        raise ValueError(f"Unexpected Wratten 2 chart for {name}")
    if download:
        ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        with path.open("xb") as stream:
            stream.write(data)
    return data


def _points(path):
    """Flatten the few cubic PDF segments before interpolating in density."""
    points = [path[0][1]]
    for op, *coords in path[1:]:
        if op == "l":
            points.append(coords[0])
        elif op == "c":
            t = np.arange(1., 33.) / 32.
            u = 1. - t
            weights = np.column_stack((u**3, 3*u*u*t, 3*u*t*t, t**3))
            points.extend(weights @ np.asarray([points[-1], *coords]))
        else:
            raise ValueError("Unexpected filter path command")
    x, y = np.asarray(points).T
    if np.any(np.diff(x) <= 0.):
        raise ValueError("Unexpected filter path order")
    return x, y


@lru_cache(maxsize=4)
def _density(name):
    import pdfplumber

    with pdfplumber.open(io.BytesIO(_verified(name))) as doc:
        page = doc.pages[0]
        # Each graph spans 300–900 nm horizontally and 0–3 D vertically.
        # Read its own frame, since the origins differ between these sheets.
        axis = page.lines[65]
        left, right = axis["x0"], axis["x1"]
        bottom, top = axis["top"], page.lines[64]["top"]
        if not (545 < right-left < 550 and 370 < bottom-top < 380):
            raise ValueError("Unexpected Wratten axes")
        sample = left + (right-left)*(spec.NM-300.)/600.
        density = np.full(spec.NM.shape, np.inf)
        # The first path is a frame marker. W29 paths 1–6 are below 380 nm.
        # Evaluate each trace separately, never interpolating across a gap.
        for curve in page.curves[7 if name == "29" else 1:]:
            x, y = _points(curve["path"])
            band = (sample >= x[0]-1.e-9) & (sample <= x[-1]+1.e-9)
            density[band] = 3.*(bottom-np.interp(sample[band], x, y))/(bottom-top)
        if not 0. <= density.min() < 1.:
            raise ValueError("Expected a visible filter passband")
        density.setflags(write=False)
        return density


def transmission(name, floor=0.):
    """Return fractional transmission on the 401-point spec.NM grid.

    Assign missing or clipped density above 3 D a constant transmission
    between zero and 0.001. The two endpoints bracket the unknown tails
    under the chart ceiling assumption. Neither endpoint is measured.
    """
    if not 0. <= floor <= .001:
        raise ValueError("Unplotted transmission must be in [0, 0.001]")
    density = _density(str(name))
    return np.where(density <= 3., 10.**(-density), floor)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="Download missing public charts")
    args = parser.parse_args()
    for key in HASHES:
        _verified(key, fetch=args.fetch)
        samples = transmission(key)
        print("W2-"+key, "samples inside chart", np.count_nonzero(samples))
