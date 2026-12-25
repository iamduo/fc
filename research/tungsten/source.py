"""Hash-pinned local inputs. Never execute a source file or fetch during a render."""
from __future__ import annotations

import ast
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2] / ".work" / "800t"
JAN = ("https://raw.githubusercontent.com/JanLohse/spectral_film_lut/"
       "9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/")
SRC = JAN + "src/spectral_film_lut/"
CORE = {
    "JAN-LICENSE.txt": ("3cdc90b3e7727be6e5930102fadeaf35cf3d3bd7c492b90d6d16fb9ad8c3a1bd",
                        JAN + "LICENSE"),
    "5219.txt": ("7d690cac611a47c5b80dd6e47f7fb752822ca00764406961b6191838b7309185",
                 SRC + "data/negative_film/kodak_5219.py"),
    "paper.txt": ("b797136426c0213d1882041611cf4c992dd3f851658a80117d5c3db4ba753c65",
                  SRC + "data/print_film/kodak_portra_endura.py"),
    "readers.txt": ("15b685a1a4b144dea0765148b20cd2160ece92fbdf363b4d206194f374b8c538",
                    SRC + "core/densiometry.py"),
    "cs41.jpg": ("93434fed52f95b81e8074112361248c9c47bfff57bd9546b7d3feff41c42cb47",
                 "https://emulsive.org/wp-content/uploads/2020/12/"
                 "06-21-step-Sensitometric-Characteristic-Curves-.jpg"),
}


def checked(name, sources=CORE):
    expected, url = sources[name]
    path = ROOT / name
    if not path.is_file():
        raise FileNotFoundError(f"Missing {name} from {url}. See research.tungsten.prepare.")
    content = path.read_bytes()
    if sha256(content).hexdigest() != expected:
        raise ValueError(f"Changed source {name}. Check the edition before using it.")
    return content


@lru_cache(maxsize=3)
def records(name):
    """Accept numeric literals from the pinned revision, never import the library."""
    checked("JAN-LICENSE.txt")
    body = ast.parse(checked(name)).body
    assigned = [n for n in body if isinstance(n, ast.Assign)]
    if name == "readers.txt":
        return {n.targets[0].id: ast.literal_eval(n.value) for n in assigned
                if isinstance(n.value, ast.List) and isinstance(n.targets[0], ast.Name)
                and n.targets[0].id in ("STATUS_M", "STATUS_A")}
    call, = [n.value for n in assigned if isinstance(n.value, ast.Call)]
    return {k.arg: ast.literal_eval(k.value) for k in call.keywords}


@lru_cache(maxsize=1)
def chart():
    with Image.open(BytesIO(checked("cs41.jpg"))) as im:
        if im.size != (1200, 1200):
            raise ValueError("Unexpected chart geometry")
        return np.array(im.convert("RGB"), dtype=float)[:545]


def wedge(log_h, process="Cs41", *, offset=0, cutoff=30):
    """Trace the top two graphs only. Pixel coordinates use the log-H axis.

    Weight each stroke by color excess to subpixel precision. Limit the
    search to the first stroke in each strip to exclude the legend below.
    """
    left, right = {"Cs41": (86.6, 563.9), "Cs2": (666.3, 1141.6)}[process]
    image = chart()
    h = np.asarray(log_h, dtype=float)
    if h.ndim != 1 or not np.all((-4 <= h) & (h <= 1)):
        raise ValueError("The published log exposure axis spans −4 to +1.")
    centers = left + (h + 4) * (right - left) / 5 + offset
    response = np.empty((len(h), 3))
    for row, x in enumerate(centers):
        # The first and last points use the interior of the colored lines.
        x = np.clip(x, left + 2, right - 2)
        cols = np.arange(round(x) - 2, round(x) + 3)
        strip = image[:, cols]
        for c in range(3):
            excess = strip[..., c] - np.maximum(strip[..., (c+1) % 3], strip[..., (c+2) % 3])
            y, j = np.nonzero(excess > cutoff)
            keep = y < y.min() + 17
            y, j = y[keep], j[keep]
            weight = (excess[y, j] - cutoff) * np.exp(-.5 * ((cols[j] - x) / 1.1)**2)
            response[row, c] = (541.6 - np.average(y, weights=weight)) * 3.5 / 484.4
    return response
