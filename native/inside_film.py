"""Build the read-only Inside Film examples from a synthetic high-contrast target."""
from dataclasses import replace
import hashlib
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image

from filmcomputer import halation, stocks
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Settings
from filmcomputer.photo import Photo, encode_srgb
from filmcomputer.types import SLIDES

EXAMPLES = {
    "plain": PLAIN,
    "halation": Finish(0, 1, 0),
    "diffusion": Finish(0, 0, 1),
    "grain": Finish(1, 0, 0),
}
WIDTH, HEIGHT = 560, 200
PROBES = [(244, 74), (448, 74)]


def target():
    # 4 µm sampling on an 8 mm gate. Keep the edges of the rendered strip
    # outside the illustration so the crop includes light from its surroundings.
    y, x = np.mgrid[-50:250, -720:1280]
    rgb = np.full((*x.shape, 3), .045, dtype=np.float32)
    sun = (x - 177)**2 + (y - 74)**2 <= 60**2
    rgb[sun] = [15, 10, 6]
    for row in range(6):
        top = 83 + row * 9
        rgb[sun & (y >= top) & (y <= top + row)] = .045
    # Distant ridges and a striped reflection give the loupe sharp edges,
    # different dye densities and broad, smooth regions to inspect.
    knots = [0, 58, 128, 208, 300, 350, 390, 476, 532, 560]
    ridge = np.interp(x, knots, [109, 84, 129, 144, 99, 114, 96, 130, 111, 115])
    rgb[y >= ridge] = [.045, .12, .19]
    ridge = np.interp(x, knots, [120, 145, 134, 153, 138, 125, 133, 106, 125, 109])
    rgb[y >= ridge] = [.012, .028, .052]
    water = y >= 154
    rgb[water] = [.06, .19, .28]
    rgb[y == 154] = [.6, 1.6, 2.4]
    for row in range(10):
        line = y == 157 + row * 5
        rgb[line] = [.03, .09, .15]
        rgb[line & (abs(x - 177 - 12 * np.sin(row * 2)) < 44 - row * 3)] = [4, 1.8, .8]
    return rgb


def build(destination):
    destination.mkdir(exist_ok=True, parents=True)
    rgb = target()
    scene = Photo(Path("Sunset"), hashlib.sha256(rgb).hexdigest(), rgb, {}, 0.)
    lab = Darkroom(scene)
    settings = [Settings(), Settings(negative_stock="cinestill800t"),
                *(Settings(material="reversal", slide_stock=s) for s in SLIDES),
                Settings(material="original")]
    for cfg in settings:
        key = cfg.stock
        code = cfg.slide_stock if cfg.material == "reversal" else key
        sensitivity = stocks.process(key).film.sensitivity
        relative = sensitivity / sensitivity.max(axis=0)
        # Per-band exposure feeding the halo at strength 1, before the
        # spatial kernels and any reference-white normalization.
        weight = (sum(halation.spectral_weights(key)) if halation.has_spectral(key)
                  else stocks.optic(key).return_fraction)
        data = dict(sensitivity=relative.T.tolist(), bounce=(relative * weight).T.tolist(),
                    spectralReturn=halation.has_spectral(key), negative=stocks.is_negative(key),
                    points=[[(x+.5)/WIDTH, (y+.5)/HEIGHT] for x, y in PROBES])
        for effect, finish in EXAMPLES.items():
            recipe = lab.resolve(replace(cfg, assist=False, finish=replace(finish, gate_mm=8)))
            result = recipe.render(scene, accelerated=True)[50:50+HEIGHT, 720:720+WIDTH]
            pixels = np.rint(255 * encode_srgb(result)).astype(np.uint8)
            Image.fromarray(pixels).save(destination / f"{code}-{effect}.png")
            if effect in ("plain", "halation"):
                data[effect] = [pixels[y, x].tolist() for x, y in PROBES]
        if data["plain"][0] != data["plain"][1] or data["halation"][0] == data["halation"][1]:
            raise ValueError(f"{code} no longer demonstrates equal inputs and spatial return")
        (destination / f"{code}.json").write_text(json.dumps(data, allow_nan=False))


if __name__ == "__main__":
    build(Path(sys.argv[1]))
