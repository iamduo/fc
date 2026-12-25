"""Optional control ONLY. Run with the existing Film Computer study environment."""
import argparse
import json
from pathlib import Path

import numpy as np

from filmcomputer import photo, stocks
from filmcomputer.darkroom import Darkroom, Settings, Finish
from filmcomputer.spectra import WAVELENGTH
from . import chemistry as chem
from . import grain, measure


def error():
    """Read the released negative on *its* chart axis using the same Status M reader."""
    layer = stocks.process("cinestill800t").film
    x = (chem.POSITIONS[1:] + chem.POSITIONS[:-1]) / 2
    loads = layer.develop(np.repeat((x - stocks._CS41_ORIGIN)[:, None], 3, axis=1))
    spectral = layer.base + loads @ layer.dye
    resampled = np.stack([np.interp(chem.NM, WAVELENGTH, p) for p in spectral])
    delta = -np.log10((10.**-resampled) @ chem.reader("M")) - chem.wedge(x)
    return measure.errors(delta)


def granularity(pitch, ev, seed=137, side=800):
    """Read the v5 clouds at the same metered EV on its own density scale."""
    mat = stocks.process("cinestill800t").film
    dye = np.stack([np.interp(chem.NM, WAVELENGTH, row) for row in mat.dye])
    base = np.interp(chem.NM, WAVELENGTH, mat.base)
    weighted = 10.**-base[:, None] * chem.reader("M")
    load = mat.develop(np.full((1, 3), np.log10(2.)*ev))[0]
    maximum = mat.develop(np.full((1, 3), mat.hi))[0]
    patch = np.broadcast_to(load, (side, side, 3)).astype(np.float32)
    stocks.add_noise(patch, (0, 0), (side, side), "cinestill800t", seed, 1., pitch, maximum)
    read, _ = measure.read_patch(np.clip(patch, 0., maximum), pitch, dye=dye, weighted=weighted)
    target = grain.rms(chem.density(load, dye, weighted))
    actual = read.std(axis=(0, 1))
    return dict(pitch=pitch, ev=ev, target=target.tolist(), actual=actual.tolist(),
                relative=(actual / target - 1).tolist())


def check():
    return dict(chart=error(),
                grain=[granularity(pitch, ev, 137+i)
                       for pitch in (36000/11664, 36000/6016)
                       for i, ev in enumerate((-6, -4, -2, 0, 2, 4))])


def control(path, base, edge):
    base.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if any(base.with_suffix(ext).exists() for ext in (".tif", ".jpg", ".json")):
        raise FileExistsError("Use a fresh output name to preserve earlier proofs.")
    frame = photo.load(path, edge=edge, daylight_gate=True)
    if not frame.info.get("daylight_gate"):
        raise ValueError("Supply a RAW for the fixed daylight comparison")
    recipe = Darkroom(frame).resolve(Settings(negative_stock="cinestill800t", assist=False, finish=Finish()))
    proof = recipe.render(frame, accelerated=True)
    photo.write_image(base.with_suffix(".tif"), proof)
    photo.write_image(base.with_suffix(".jpg"), photo.resize(proof, 2400))
    details = dict(recipe=recipe.as_dict(), shape=proof.shape, source_sha256=frame.digest,
                   tif_sha256=photo.sha256(base.with_suffix(".tif")), anchor_ev=frame.anchor,
                   scene_wb=recipe.scene_wb, chart=error())
    base.with_suffix(".json").write_text(json.dumps(details, indent=2, allow_nan=False) + "\n")
    print(base.name, proof.shape, frame.anchor, recipe.scene_wb, flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("original", type=Path)
    p.add_argument("base", type=Path, help="Output stem")
    p.add_argument("--edge", type=int, default=0)
    a = p.parse_args()
    control(a.original, a.base, a.edge)
