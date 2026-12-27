"""Load only registered application variants with their exact calibration data."""
import ctypes as C
from functools import lru_cache
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import tempfile

import numpy as np

from . import filters
from .versions import history

HERE = Path(__file__).resolve().parent
PACKS = HERE.parent / ".work" / "stock-variants"
SOURCES = ("Independent.hpp", "IndependentGrain.hpp", "independent.cpp")


@lru_cache(maxsize=1)
def implementation():
    h = sha256()
    for source in SOURCES:
        h.update((HERE / source).read_bytes())
    return h.digest()


def model_hash(pack_hash):
    return sha256(implementation() + bytes.fromhex(pack_hash)).hexdigest()


def records(*, include_replay=False):
    """Expose one choice per model, keeping prior calibrations addressable."""
    entries = [e for e in history()["reversal"] if e.get("status") == "app_experiment"]
    retired = {e["supersedes"] for e in entries if "supersedes" in e}
    current = [e for e in entries if e["revision"] not in retired]
    if include_replay:
        current.extend(e for e in entries if e["revision"] in retired)
    return current


@lru_cache(maxsize=12)
def resolve(identifier):
    for e in records(include_replay=True):
        if identifier == e["revision"]:
            path = PACKS / (identifier + ".fcv")
            if not path.is_file():
                raise ValueError(f"Missing {e['name']} calibration. Rebuild the stock versions.")
            digest = sha256(path.read_bytes()).hexdigest()
            if digest != e["profiles"]["calibration"] or model_hash(digest) != e["reference_sha256"]:
                raise ValueError(f"Different calibration or renderer for {e['name']}")
            return path, e["reference_sha256"]
    raise ValueError("Unknown E100 stock version")


def available(*, include_replay=False):
    if not PACKS.is_dir():
        return []
    return [dict(id=e["revision"], name=e["name"], model=resolve(e["revision"])[1],
                 supersedes=e.get("supersedes"))
            for e in records(include_replay=include_replay)]


@lru_cache(maxsize=1)
def library():
    folder = HERE.parent / ".work" / "kernels"
    folder.mkdir(exist_ok=True, parents=True)
    path = folder / ("independent-" + implementation().hex()[:20] + ".dylib")
    if not path.exists():
        with tempfile.TemporaryDirectory(dir=folder) as temp:
            dest = Path(temp) / path.name
            subprocess.run(["clang++", "-std=c++17", "-O3", "-dynamiclib", "-framework", "Accelerate",
                            str(HERE / "independent.cpp"), "-o", str(dest)], check=True)
            os.replace(dest, path)
    lib = C.CDLL(str(path))
    p, i = C.c_void_p, C.c_int
    lib.fc_slide_open.argtypes = [C.c_char_p]
    lib.fc_slide_open.restype = p
    lib.fc_slide_close.argtypes = [p]
    lib.fc_slide_close.restype = None
    lib.fc_slide_pad.argtypes = [p, i, p]
    lib.fc_slide_render.argtypes = [p, p, i, i, p, C.c_uint32, i, i, p, i, i, i]
    return lib


class Slide:
    def __init__(self, path):
        self.lib = library()
        self.ptr = self.lib.fc_slide_open(os.fsencode(path))
        if not self.ptr:
            raise ValueError("Cannot open independent E100 calibration")

    def __del__(self):
        if getattr(self, "ptr", None):
            self.lib.fc_slide_close(self.ptr)


@lru_cache(maxsize=2)
def slide(identifier):
    return Slide(resolve(identifier)[0])


def render(rgb, recipe, crop=None, checkpoint=lambda: None):
    """Bound temporary memory. Use full-frame film pitch and grain coordinates."""
    cfg = recipe.settings
    model = slide(cfg.stock_variant)
    f = cfg.finish
    controls = (C.c_double * 9)(*recipe.final.vector(), f.grain, 0., f.diffusion, f.gate_mm, 1.)
    lens = filters.CODES.index(cfg.active_filter)+1 if cfg.active_filter else 0
    H, W = rgb.shape[:2]
    edge = max(H, W)
    x, y, w, h = crop or (0, 0, W, H)
    pad = model.lib.fc_slide_pad(model.ptr, edge, controls)
    left, right = max(0, x-pad), min(W, x+w+pad)
    result = np.empty((h, w, 3), np.float32)
    stripe = max(128, 2400000 // (right-left))
    for start in range(y, y+h, stripe):
        checkpoint()
        end = min(start+stripe, y+h)
        top, bottom = max(0, start-pad), min(H, end+pad)
        src = np.ascontiguousarray(rgb[top:bottom, left:right], np.float32)
        dst = np.empty_like(src)
        if not model.lib.fc_slide_render(model.ptr, src.ctypes.data, right-left, bottom-top, controls,
                                         f.seed, lens, cfg.lightbox, dst.ctypes.data, edge, left, top):
            raise ValueError("Could not develop this E100 version")
        result[start-y:end-y] = dst[start-top:end-top, x-left:x+w-left]
    return result


if __name__ == "__main__":
    print(json.dumps(available(include_replay=True)))
