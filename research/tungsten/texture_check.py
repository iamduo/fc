"""Flat-region diagnostics. Keep print texture distinct from 48 µm negative RMS."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

from filmcomputer import photo
from . import chemistry as chem, identity
from .paired import lab

# Extra public CS-413 TIFFs used exclusively to evaluate finished output.
SCANS = {
    9: "24db14f1b2121b43bd8e5f9d4e17242d569a50f6bef6061393192b1ccbe9554c",
    11: "d8a0d6d2bf6fb3c254d830f8339e6f31bea5cda9f597b109fb66717ce23e8908",
    13: "13799c4c9aa3dbdb1c1b4149da705c6c8458509dd5de08664d23b21836708db7",
    15: "fd084b437e1857394fe26f7bdcc287ffe74193a690b4061bc0150eecd2e341aa",
    8: "20f8cf64309b0ddc870973d24f9d6533956d0e2b810351cbd03c465837d4bb2c",
    10: "74e30a382dec39772206c7387ce5867a93c28986af05a223d0c51bc88659df41",
    12: "c7a7020b2fcccda891df39fed0ff461ab81beae5ea50380c2c2fc0b050ad06bb",
    14: "2c6a866c40e6b9ed4eab2bbc7ac711909042d5cca454642556cf6a2ba018cb4d",
    16: "b97cbb1165c78c53252c9c3d1040bb07c80e1b0faa07379ed859a5ca1da30088",
    17: "01aac1210631ba80dbed3fdd6d214ff7313651424840537526cfc6573a585b3c",
    19: "9462c8fc051be540ab04116cd97a0baf3787c64bb5e76cfabda70ae3706d6050",
    24: "d4710333932260eef78b5d6fbedbded6ee3590488bbe3cc8cdc71761fab447b4",
    29: "6980d7cc6ee60062066abd5f1a601000a70c2a3e5c17d826a3c522a63960d76e",
    34: "0015b2dbd8c3a43d8b2c81146804018a060104757016c4fe5eed0050608e681c",
}
PITCH = 36000 / 5456
SIDE = 256


def scan(root, index):
    path = root / f"film{index}.tif"
    if photo.sha256(path) != SCANS[index]:
        raise ValueError(f"Unexpected scan {index}")
    with Image.open(path) as im:
        expected = {8: (5344, 3575), 17: (5414, 3621)}.get(index, (5456, 3649))
        if im.size != expected or im.mode != "RGB":
            raise ValueError("Unrecognized scan")
        return np.asarray(im)


def stats(encoded):
    """sRGB code values in [0,1]. Same sampling and analysis for both sources."""
    pixels = lab(photo.decode_srgb(encoded))
    detail = pixels - gaussian_filter(pixels, (12., 12., 0.))
    lightness = detail[..., 0]
    n = len(lightness)
    f = np.fft.fftfreq(n)
    radius = np.hypot(f[:, None], f)
    window = np.hanning(n)
    power = np.abs(np.fft.fft2(lightness * window * window[:, None]))**2
    lag = np.mean([np.mean(row[1:] * row[:-1]) for row in (lightness, lightness.T)]) / np.mean(lightness**2)
    return dict(lightness=float(pixels[..., 0].mean()), rms_L=float(np.std(lightness)),
                chroma_over_L=float(np.linalg.norm(detail[..., 1:].std((0, 1))) / np.std(lightness)),
                lag1=float(lag), high=float(power[radius >= .25].sum() / power.sum()))


def summarize(rows):
    return {key: float(np.median([row[key] for row in rows])) for key in rows[0]}


def field(linear):
    # 8-bit scan quantization applies to model and scans alike.
    return np.rint(255. * photo.encode_srgb(linear)) / 255.


def observations(root):
    answer = {}
    all_rows = []
    for i in (24, 29, 34):
        original = scan(root, i)
        samples = []
        for y in range(800, 2600, 320):
            for x in range(1500, 3970, 320):
                crop = original[y:y+SIDE, x:x+SIDE] / 255.
                if (crop.min(2) < .01).mean() > .005 or (crop.max(2) > .99).mean() > .005:
                    continue
                sample = stats(crop)
                if 42. <= sample["lightness"] <= 66.:
                    samples.append(sample)
        answer[str(i)] = dict(count=len(samples), **summarize(samples))
        all_rows.extend(samples)
    answer["pooled"] = dict(count=len(all_rows), **summarize(all_rows))
    return answer


def patch(ev, seed, arm):
    size = 2 * SIDE
    if arm == "v5":
        from filmcomputer import balance, material, stocks
        from filmcomputer.types import Controls
        stock = "cinestill800t"
        process = balance.process(stock, one_light=True)
        mean = process.film.develop(np.full((1, 3), ev * np.log10(2.)))[0]
        maximum = process.film.develop(np.full((1, 3), process.film.hi))[0]
        patch = np.broadcast_to(mean, (size, size, 3)).astype(np.float32)
        stocks.add_noise(patch, (0, 0), (size, size), stock, seed, 1., PITCH, maximum)
        flat = np.clip(patch, 0., maximum).reshape(-1, 3)
        return material._finish(flat, process, Controls(), np.zeros(2)).reshape(patch.shape)
    v = int(arm[1:])
    h = np.full(3, chem.REFERENCE)
    loads = np.broadcast_to(chem.film().develop(h+ev*np.log10(2.)), (size, size, 3)).astype("f")
    dye = identity.texture(v)(loads, PITCH, seed, 1.)
    return identity.project(dye, identity.printer_reference(v, h), PITCH, v)


def simulated(arm):
    rows = []
    for ev in (-.5, 0., .5, 1.):
        proof = field(patch(ev, 137, arm))
        for y in (0, SIDE):
            for x in (0, SIDE):
                row = stats(proof[y:y+SIDE, x:x+SIDE])
                if 42. <= row["lightness"] <= 66.:
                    rows.append(row)
    return dict(count=len(rows), **summarize(rows))


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    p.add_argument("--released", action="store_true")
    args = p.parse_args()
    results = dict(scans=observations(args.folder), r3=simulated("r3"), r4=simulated("r4"),
                   r6=simulated("r6"), r7=simulated("r7"))
    if args.released:
        results["v5"] = simulated("v5")
    print(json.dumps(results, indent=2, allow_nan=False))
