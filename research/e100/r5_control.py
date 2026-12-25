"""Optional current-renderer baselines. Run only in the released app environment.

This separate evaluation reads the installed stock. Never imported by independent
preparation, development, projection, slide export or recipe replay.
"""
import argparse
import json
from pathlib import Path
import tempfile

import numpy as np
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from filmcomputer import catalog, grain_sampling, material, slide_view
from research import e100_spatial as spatial
from research.e100 import balance, exposure_check, film, optics, r5_check, render
from research.e100 import scan_check, spectral as spec, target_check


def matched_gray():
    baseline = exposure_check.gray_control()
    slide = optics.slide()

    def luminance(ev):
        h = film.exposures(np.full((1, 3), film.GRAY), ev)
        dye = balance.develop(h)
        rgb = slide.transmittance(dye) @ slide.observer("lightbox")
        return float(render.screen(rgb)[0] @ spec.sp.SRGB_TO_XYZ[1])

    offset = brentq(lambda ev: luminance(ev) - baseline["current_y"], -1., 1.)
    return dict(r4=baseline, r5=dict(independent_y=luminance(0.), diagnostic_ev=offset,
                                    matched_y=luminance(round(offset, 6))))


class Current:
    """Point response to neutral RGB and reference grain on uniform dye patches."""
    def __init__(self):
        self.proc = slide_view.for_view(material._process("reversal"), "lightbox")
        self.controls = material.Controls()
        self.bias = np.zeros(2)
        layer = self.proc.film
        self.maximum = layer.develop(np.full((1, 3), layer.lo))[0]
        self.base = np.interp(spec.NM, spec.sp.WAVELENGTH, layer.base)
        self.dyes = np.stack([np.interp(spec.NM, spec.sp.WAVELENGTH, dye) for dye in layer.dye])

    def amounts(self, ev):
        x = film.GRAY * np.exp2(np.asarray(ev)[:, None]) * np.ones(3)
        layers = spec.sp.expose(x, catalog.table("reversal", 0, False))
        return material._density(layers, self.proc, self.controls, self.bias)

    def transmission(self, a):
        # Resample optical density to use the identical 1 nm measuring instrument.
        return 10.**(-self.base - a @ self.dyes)

    def grays(self, ev):
        return target_check.appearance(self.transmission(self.amounts(ev)), "D50")

    def patch(self, pitch, edge, seed, *, rgb=False):
        def error(ev):
            t = self.transmission(self.amounts([ev]))
            return -np.log10(t @ balance.visual())[0] - 1.

        a = self.amounts([brentq(error, -8., 6.)])[0]
        field = np.broadcast_to(a, (edge, edge, 3)).astype("f")
        grain_sampling.add_noise(field, (0, 0), (edge, edge), "reversal", seed, 1., pitch, self.maximum)
        flat = np.clip(field.reshape(-1, 3).astype(float), 0., self.maximum)
        if rgb:
            return material._finish(flat, self.proc, self.controls, self.bias).reshape(field.shape)
        y = np.empty(len(flat))
        for i in range(0, len(flat), 4096):
            idx = slice(i, i+4096)
            y[idx] = self.transmission(flat[idx]) @ balance.visual()
        measured = fftconvolve(y.reshape(edge, edge), spatial._aperture(pitch), mode="valid")
        return float(np.std(np.log10(measured))*1000)


def run():
    current = Current()
    image = current.patch(scan_check.PITCH, 576, 137, rgb=True)
    tiles = image.reshape(12, 48, 12, 48, 3).transpose(0, 2, 1, 3, 4).reshape(-1, 48, 48, 3)
    summary = scan_check.report(scan_check.features(tiles, screen=False))
    rms = {width: [current.patch(spatial.pitch_um(width), 1024, seed)
                   for seed in (11, 41, 137, 809, 3011)] for width in (11664, 6016)}
    return dict(gray_scales=r5_check.grays(current.grays), matched=matched_gray(),
                current_rms=rms, current_texture=summary)


def proof(raw, folder):
    """Bind the legacy proof (which predates source hashes) to the same RAW."""
    from PIL import Image
    import tifffile

    from filmcomputer import photo
    from research import e100_proof
    from research.e100 import gallery

    camera = e100_proof.camera_id(raw)
    base = folder / "controls" / f"{camera}-current"
    reference = json.loads((folder/f"{camera}-camera.json").read_text())
    digest = photo.sha256(raw)
    if reference["source_sha256"] != digest or reference["camera"] != camera:
        raise ValueError("Current control must start from the archived RAW")
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        e100_proof.develop(raw, "current", Path(tmp))
        src = Path(tmp)/base.name
        if not any(base.with_suffix(ext).exists() for ext in (".tif", ".jpg", ".json")):
            gallery.copy_proof(src, base)
        if src.with_suffix(".json").read_bytes() != base.with_suffix(".json").read_bytes():
            raise ValueError("Mismatched current recipe")
        # Color-profile creation dates can differ between runs.
        a, b = [tifffile.memmap(item.with_suffix(".tif"), mode="r") for item in (src, base)]
        if a.shape != b.shape or any(not np.array_equal(a[i:i+128], b[i:i+128]) for i in range(0, len(a), 128)):
            raise ValueError("Different current TIFF pixels")
        with Image.open(src.with_suffix(".jpg")) as a, Image.open(base.with_suffix(".jpg")) as b:
            if not np.array_equal(a, b):
                raise ValueError("Different current preview pixels")
    signature = dict(source_sha256=digest, files={ext: photo.sha256(base.with_suffix(ext))
                                                 for ext in (".tif", ".jpg", ".json")})
    destination = base.with_suffix(".source.json")
    if destination.exists():
        if json.loads(destination.read_text()) != signature:
            raise ValueError("Changed current control")
    else:
        with destination.open("x") as f:
            json.dump(signature, f, indent=2)
            f.write("\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--proof", type=Path, help="Make or verify a matched current-renderer proof")
    parser.add_argument("--folder", type=Path, default=Path("output/E100-R5"))
    args = parser.parse_args()
    if args.proof is not None:
        proof(args.proof, args.folder)
    else:
        print(json.dumps(run(), indent=2, allow_nan=False))
