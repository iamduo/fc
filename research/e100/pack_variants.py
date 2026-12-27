"""Compile the shared D55 RGB paths. Never include a source photo or a target scan."""
from functools import lru_cache
import os
from pathlib import Path
from tempfile import NamedTemporaryFile

import numpy as np

from filmcomputer import filters, spectra as sp
from research.e100 import detail, r6, r7, r8, r10a, r11, r14, r15, r16, r17, spectral as spec

MODELS = (r17, r16, r15, r14, r11, r10a)
OUTPUT = Path(".work/stock-variants")


def tables(model):
    weights = spec.film_weights()
    grid = r8.grid()
    if model is r10a:
        # R7's rational conversion is applied after interpolating the step wedge.
        # Sample it densely and keep the original knots.
        x = np.unique(np.r_[np.linspace(grid[0], grid[-1], 8193), grid])
        amounts = r7.develop(10.**np.repeat(x[:, None], 3, axis=1))
        response = r8.response()
    else:
        neutral = r17.neutral_curve() if model is r17 else r11.neutral_curve()
        x, amounts = neutral.log_h, neutral.amounts
        if model in (r11, r14):
            response = r11.response()
            if model is r14:
                weights = r14.film_weights()
        else:
            coating = model.coating()
            response = coating.response()
            weights = coating.calibration()[2]
        if model is r17:
            grid = r17.grid()
    low, high = amounts[-1], amounts[0]
    if model is r17:
        low, span = r17.limits()
        high = low + span
    return grid, response, x, amounts, low, high, weights


def exposure(weights, *, legacy=False):
    """Use the bare D55 white for every filter. Slot zero stays bit-identical.

    The original pack normalized each glass against itself. Retain that
    calculation only when rebuilding v1 for exact replay.
    """
    interp = np.stack([np.interp(spec.NM, sp.WAVELENGTH, row) for row in np.eye(81)])
    yield r14.shared_table(weights)
    daylight = spec.lamp("D55")[:, None] * weights
    white = daylight.sum(axis=0)
    i, j, _, basis = sp.reconstruction(0)
    for code in filters.CODES:
        trans = (filters.transmission(code) @ interp)[:, None]
        if legacy:
            yield r14.shared_table(weights * trans)
            continue
        table = np.zeros((sp.N+2, sp.N+2, 3))
        table[i, j] = basis @ (interp @ (daylight * trans)) / white
        yield table


def correction(model, mid):
    # Same definition of warmth and tint as the editor. Derive the neutral
    # tangent from this coating, without opening the installed E100 profile.
    develop = r8.develop if model is r10a else model.develop
    slide = r6.slide()
    def see(delta):
        a = develop(mid * 10.**delta)
        return np.log2(slide.transmittance(a) @ slide.observer("lightbox"))
    jac = np.column_stack([(see(d)-see(-d))/.002 for d in .001*np.eye(3)])
    return np.linalg.solve(jac, [[.5, 1/3], [0., -2/3], [-.5, 1/3]])


@lru_cache(maxsize=1)
def observer():
    # Positive XYZ allows interpolation in log space. Project through the
    # chosen white only after integrating 401 bands through the dye mixture.
    slide = r6.slide()
    xyz = spec.lamp("D50")[:, None] * spec.observer_xyz()
    matrices = [np.linalg.lstsq(xyz, slide.observer(v), rcond=None)[0]
                for v in ("lab_scan", "lightbox")]
    axis = 5. * np.linspace(0., 1., 65)**2
    nodes = np.stack(np.meshgrid(axis, axis, axis, indexing="ij"), axis=-1).reshape(-1, 3)
    log_xyz = np.empty_like(nodes)
    for start in range(0, len(nodes), 4096):
        s = slice(start, start+4096)
        log_xyz[s] = np.log(slide.transmittance(nodes[s]) @ xyz)
    return matrices, log_xyz


@lru_cache(maxsize=1)
def kernels():
    # Tabulate fits at a range of film pitches, including common proof sizes.
    # Each fit has unit energy. Blend adjacent fits at run time.
    edges = [11656, 11648, 11632, 11600, 6000, 5984, 4096, 3072, 2048, 1600, 1024, 560]
    pitches = np.unique(np.r_[np.geomspace(1., 128., 60), 36000. / np.array(edges)])
    return [(p, np.array(detail.kernels(float(p)))) for p in pitches]


def pack(stream, model, *, legacy=False):
    def write(*arrays, dtype="<f4"):
        for value in arrays:
            if not np.isfinite(value).all():
                raise ArithmeticError("Invalid variant data")
            stream.write(np.asarray(value, dtype=dtype).tobytes())

    grid, response, x, amounts, low, high, weights = tables(model)
    meter = r10a.meter()
    scale = meter["h_m"] / meter["meter_level"]
    write(0x45464301, len(grid), len(x), len(filters.CODES)+1, dtype="<i4")
    write(scale, correction(model, scale*.18), low, high, grid, response, x, amounts,
          *exposure(weights, legacy=legacy), *observer())
    write(len(kernels()), dtype="<i4")
    for pitch, kernel in kernels():
        write(kernel.shape[-1], dtype="<i4")
        write(pitch, kernel)


def main():
    from research.e100 import pack_grain
    OUTPUT.mkdir(exist_ok=True, parents=True)
    for model in MODELS:
        for version in (1, 2):
            name = f"{model.REVISION}-rgb-v{version}"
            print("Compiling", name, flush=True)
            with NamedTemporaryFile(dir=OUTPUT, delete=False) as stream:
                pack(stream, model, legacy=version == 1)
                pack_grain.write(stream)
            os.replace(stream.name, OUTPUT / (name + ".fcv"))


if __name__ == "__main__":
    main()
