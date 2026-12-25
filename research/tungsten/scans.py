"""Additional grain diagnostics on finished photographs. No pixels enter the stock."""
import json
from io import BytesIO

import numpy as np
from PIL import Image, ImageCms

from filmcomputer import photo
from . import prepare, source, texture_check as check


def photograph(name):
    with Image.open(BytesIO(source.checked(name, prepare.GRAIN_REFERENCES))) as im:
        icc = ImageCms.ImageCmsProfile(BytesIO(im.info["icc_profile"]))
        if "srgb" not in ImageCms.getProfileDescription(icc).lower():
            return ImageCms.profileToProfile(im, icc, ImageCms.createProfile("sRGB"), outputMode="RGB")
        return im.convert("RGB")


def flat_regions(im, pitch):
    """Rank by residual structure at low frequency, never by high-frequency power."""
    side = 128
    n = round(side * check.PITCH / pitch)
    w, h = im.size
    # A plane fitted to block means. Reject bends, edges and strong lighting gradients.
    grid = np.indices((8, 8)).reshape(2, -1).T
    design = np.c_[np.ones(len(grid)), grid - 3.5]
    fit = np.linalg.pinv(design)
    small = im.crop((0, 0, w//n*n, h//n*n)).resize((w//n*8, h//n*8), Image.Resampling.BOX)
    coarse = np.asarray(small) / 255.
    for y in range(h//n):
        for x in range(w//n):
            mean = coarse[y*8:y*8+8, x*8:x*8+8].reshape(-1, 3)
            plane = fit @ mean
            residual = 100. * (mean - design @ plane)
            rms = np.sqrt(np.mean(residual**2))
            if rms > 1.2 or np.max(np.abs(residual)) > 5. or np.abs(plane[1:]).max()*7 > .10:
                continue
            if np.min(mean) < .025 or np.max(mean) > .975:
                continue
            a, b = x*n, y*n
            block = im.crop((a, b, a+n, b+n))
            if n > side:
                block = block.resize((side, side), Image.Resampling.LANCZOS)
            values = np.asarray(block) / 255.
            if np.mean((values <= 0.) | (values >= 1.)) > .005:
                continue
            lightness = check.lab(photo.decode_srgb(values).mean((0, 1)))[0]
            if 42. <= lightness <= 66.:
                yield rms, (a, b), values


def evaluate():
    results = {}
    for name in prepare.GRAIN_REFERENCES:
        im = photograph(name)
        pitch = (56000 if name == "gate.jpg" else 36000) / max(im.size)
        samples = sorted(flat_regions(im, pitch), key=lambda r: r[0])
        rows = [check.stats(z) for _, _, z in samples[:32]]
        result = dict(native_um=pitch, available=len(samples), measured=len(rows))
        if rows:
            result.update(check.summarize(rows))
        results[name] = result
    return results


if __name__ == "__main__":
    print(json.dumps(evaluate(), indent=2, allow_nan=False))
