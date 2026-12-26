"""Export an R3 through R9 master to Film Computer Slide 1 at its original calibration.

The reference has 401 bands with an additional wavelength-dependent grain
correction. A Slide 1 pixel only has three dyes and 81 bands. Fit effective
nonnegative concentrations to the original D50 tristimulus values, common to
both views. Report the residual spectral approximation and rounding error.
"""
import argparse
from functools import lru_cache
import json
from pathlib import Path
import tempfile

import numpy as np
from scipy.sparse import csr_matrix

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import emulsion, grain, optics, r3, r4, r5, r6, r7, r8, r9, spectral as spec

MODELS = {m.REVISION: m for m in (r3, r4, r5, r6, r7, r8, r9)}


def renderer(settings):
    revision = settings.get("revision", r3.REVISION)
    if revision not in MODELS:
        raise ValueError("Unsupported E100 slide revision")
    return MODELS[revision]


@lru_cache(maxsize=2)
def data(kodak=False):
    slide = r6.slide() if kodak else optics.slide()
    base, dyes = slide.fixed[::5], slide.basis[:, ::5]
    # Replace the one-nanometer Simpson weights with the five-nanometer rule.
    # Include the fixed density only in the viewing weights and spectral header.
    five = np.array([1., *([4., 2.]*39), 4., 1.]) * 5 / 3
    factor = (five * 10.**-base / spec.INTEGRATE[::5])[:, None]
    views = {key: (slide.observer(key)[::5] * factor).tolist() for key in ("lightbox", "lab_scan")}
    xyz = spec.lamp("D50")[:, None] * spec.observer_xyz()
    compact = xyz[::5] * factor
    # Moment and partial derivatives in a single contraction.
    moments = np.column_stack((compact, *(compact * dye[:, None] for dye in dyes)))
    return base, dyes, xyz, moments, views


def header(settings, width, height):
    base, dyes, _, _, views = data(renderer(settings) in (r6, r7, r8, r9))
    applied = {k: settings[k] for k in ("gate_mm", "diffusion", "halation", "grain", "seed")}
    applied.update(film_ev=settings["ev"], warmth=0, tint=0, filter=None)
    if (not 8 <= applied["gate_mm"] <= 200 or not -3 <= applied["film_ev"] <= 3
            or not isinstance(applied["seed"], int) or not 0 <= applied["seed"] < 2**32
            or not all(0 <= applied[key] <= 2 for key in ("diffusion", "halation", "grain"))
            or not 0 < width < 2**32 or not 0 < height < 2**32 or width * height * 12 >= 2**53):
        raise ValueError("Unsupported Slide 1 dimensions or settings")
    revision = int(renderer(settings).REVISION.rsplit("-r", 1)[-1])
    meta = dict(model="fc/slide-1", id="E100-independent", revision=revision,
                process=dict(id="E-6", revision=1), width=width, height=height,
                credit=f"Film Computer R{revision}. Kodak E-4000, Wolf Faust K3 targets and CIE data. "
                       "81-band approximation of the 401-band D50 reference.",
                settings=applied, base=base.tolist(), dye=dyes.tolist(), views=views)
    line = json.dumps(meta, ensure_ascii=True, allow_nan=False, separators=(",", ":")).encode()
    if len(line) > 65536:
        raise ValueError("Slide 1 header too large")
    return line + b"\n"


def fit_dyes(guess, target, *, kodak=False):
    """Newton solve for 81-band D50 XYZ. Round only the accepted final triple."""
    _, dyes, _, moments, _ = data(kodak)
    q = guess.copy()
    for _ in range(20):
        values = np.exp(q @ (-grain.LN10 * dyes)) @ moments
        error = values[:, :3] - target
        if np.max(abs(error)) < 1.e-10:
            if not np.all((q >= 0) & (q <= 16)):
                raise ValueError("Cannot pack this color as three positive Slide 1 dyes")
            return q.astype("<f4")
        # Three columns of the density Jacobian, before the common -ln(10).
        a, b, c = values[:, 3:6], values[:, 6:9], values[:, 9:12]
        cross = np.cross(b, c)
        other = np.cross(a, error)

        def dot(x, y):
            return np.einsum("ij,ij->i", x, y)

        step = np.column_stack((dot(error, cross), dot(other, c), -dot(other, b)))
        step /= grain.LN10 * dot(a, cross)[:, None]
        q += step / np.maximum(1., 2 * np.max(abs(step), axis=1, keepdims=True))
    raise ArithmeticError("Cannot match the source tristimulus values")


def area(source, destination):
    """Exact area fractions for a rectangular output pixel on one axis."""
    rows, columns, coefficients = [], [], []
    for out in range(destination):
        start, end = out*source, (out+1)*source
        for x in range(start//destination, (end+destination-1)//destination):
            overlap = min(end, (x+1)*destination) - max(start, x*destination)
            rows.append(out)
            columns.append(x)
            coefficients.append(overlap/source)
    return csr_matrix((coefficients, (rows, columns)), shape=(destination, source))


def encode(master, settings, native, small):
    h, w = master.shape[:2]
    ratio = min(960/max(h, w), 1.)
    ph, pw = max(1, round(h*ratio)), max(1, round(w*ratio))
    native.write(header(settings, w, h))
    small.write(header(settings, pw, ph))
    horizontal, vertical = area(w, pw), area(h, ph)
    reduced = np.zeros((ph, pw*6))
    pitch = spatial.pitch_um(max(h, w), settings["gate_mm"])
    model = renderer(settings)
    kodak = model in (r6, r7, r8, r9)
    base, dyes, xyz, moments, _ = data(kodak)
    if model in (r5, r6, r7, r8, r9):
        field, transmit = emulsion.fields, r6.transmit if kodak else emulsion.transmit

        def initial(a, z):
            scale = r6.grain_scale(pitch) if kodak else 1.
            return a + settings["grain"] * scale * emulsion.amplitude(a) * z
    else:
        field, transmit = grain.fields, r3.transmit
        scale = r3.gain() * settings["grain"]
        correction = float(spatial._grain_model(pitch)[2]) * scale**2 * (dyes**2 @ np.linalg.pinv(dyes))

        def initial(a, z):
            return a * (1 + scale*z) + (a*a) @ correction
    peak, sum_squared, peak_xyz = 0., 0., 0.
    for y in range(0, h, 48):
        band = master[y:y+48]
        count = len(band)
        source = band.reshape(-1, 3)
        fields = field(band.shape, pitch, seed=settings["seed"], origin=(y, 0)).reshape(-1, 3)
        points = np.empty((len(source), 6))
        for k in range(0, len(source), 4096):
            block = slice(k, k+4096)
            a, z = source[block], fields[block]
            t = transmit(a, pitch, z, settings["grain"])
            match = t @ xyz
            packed = fit_dyes(initial(a, z), match, kodak=kodak)
            native.write(packed.tobytes())
            points[block, :3] = match
            points[block, 3:] = packed
            estimate = np.exp(packed @ (-grain.LN10*dyes))
            delta = estimate * 10.**(-base) - t[:, ::5]
            sum_squared += float((delta**2).sum())
            peak = max(peak, float(abs(delta).max()))
            peak_xyz = max(peak_xyz, float(abs(estimate @ moments[:, :3] - match).max()))
        # Average the actual transmitted light before fitting the small slide.
        columns = points.reshape(count, w, 6).transpose(1, 0, 2).reshape(w, -1)
        rows = (horizontal @ columns).reshape(pw, count, 6).transpose(1, 0, 2)
        reduced += vertical[:, y:y+count] @ rows.reshape(count, -1)
    peak_small = 0.
    reduced = reduced.reshape(-1, 6)
    for start in range(0, len(reduced), 4096):
        block = reduced[start:start+4096]
        packed = fit_dyes(block[:, 3:], block[:, :3], kodak=kodak)
        small.write(packed.tobytes())
        rgb = np.exp(packed @ (-grain.LN10*dyes)) @ moments[:, :3]
        peak_small = max(peak_small, float(abs(rgb-block[:, :3]).max()))
    return dict(native_max_xyz=peak_xyz, reader_max_xyz=peak_small, max_transmission_error=peak,
                rms_transmission_error=(sum_squared/(h*w*81))**.5, reader_size=[pw, ph])


def export(path):
    if path.suffix != ".json":
        raise ValueError("Provide the archived proof JSON")
    settings = json.loads(path.read_text())
    array = path.with_suffix(".npy")
    model = renderer(settings)
    if (any(settings.get(k) != v for k, v in model.identity().items())
            or settings["backlight"] != dict(source="D50")
            or settings.get("master_sha256") != photo.sha256(array)):
        raise ValueError("Changed renderer, slide or viewing conditions")
    master = np.load(array, mmap_mode="r", allow_pickle=False)
    if master.dtype != np.float64 or master.shape != (settings["height"], settings["width"], 3):
        raise ValueError("Invalid master format")
    full = path.with_suffix(".fcslide")
    reader = path.with_name(path.stem+"-reader.fcslide")
    report = path.with_suffix(".exchange.json")
    if any(p.exists() for p in (full, reader, report)):
        raise FileExistsError("Keep the earlier slide exchange")
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        folder = Path(temp)
        with (folder/full.name).open("xb") as big, (folder/reader.name).open("xb") as small:
            check = encode(master, settings, big, small)
        for destination in (full, reader):
            origin = folder/destination.name
            check[destination.name] = photo.sha256(origin)
            origin.chmod(0o600)
            origin.rename(destination)
        report.write_text(json.dumps(check, indent=2) + "\n")
    return check


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, nargs="+")
    for item in parser.parse_args().archive:
        print(item.stem, export(item), flush=True)
