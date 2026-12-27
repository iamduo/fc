"""R10B. Film Computer slide pipeline supplied with an independent E-4000 layer.

Keep the released modules, caches, stock identifiers and fingerprint untouched.
Only the slide path with no assistance, filters or viewing bias is needed here.
"""
from functools import lru_cache

import numpy as np

from filmcomputer import detail, grain_sampling, material, optics, slide_view, spectra
from filmcomputer.darkroom import Finish
from filmcomputer.types import Controls
from research.e100 import r7, spectral as spec

REVISION = "ektachrome100-independent-r10b"
STOCK = "reversal"
OPTIC = optics.PROPERTIES[STOCK]


def identity():
    from research.e100.r10 import identify
    return identify("b")


@lru_cache(maxsize=1)
def layer():
    """Make a 5 nm positive on the original log10(lux second) axis.

    The sensitivity data are integrals, not point samples. Contract the 1 nm
    D55 weights against each piecewise-linear basis function of the FC grid.
    Use the monotone inverse BEFORE R7's development odds or FC's gray solve.
    """
    grid = spectra.WAVELENGTH
    hats = np.stack([np.interp(spec.NM, grid, row) for row in np.eye(len(grid))])
    light = spec.lamp("D55")[:, None] * spec.film_weights()
    sensitivity = (hats @ light) / spectra._cie()[1][:, None]
    steps = r7.formation().steps
    if not np.array_equal(grid, spec.NM[::5]):
        raise ValueError("Expected 5 nm film grid")
    dye = steps.basis[:, ::5]
    clear = steps.amounts[-1]
    # FC stores residual clear-film absorption separately. Account for it once.
    return material._layer(sensitivity, dye, clear @ dye, steps.log_h,
                           steps.amounts - clear, positive=True)


def positive(film):
    """The positive branch of material._process with an explicit Layer."""
    view = spectra.viewing(film.base)

    def see(x):
        return material._transmit(film.develop(x[None, :]), film.dye, view)[0]

    grey = material._solve(lambda x: see(x) - material._MID)

    def at(x):
        return np.log2(see(grey + x))

    tangent = np.column_stack([(at(v) - at(-v)) / .002 for v in .001 * np.eye(3)])
    correction = np.linalg.solve(tangent, material._BIAS)
    return material.Process(film, None, view, grey, None, None, .28, correction)


@lru_cache(maxsize=1)
def process():
    return positive(layer())


@lru_cache(maxsize=1)
def table():
    return spectra.exposure_table(layer().sensitivity, 0)


def margin(full_width, gate_mm=36.):
    return detail._margin(OPTIC, 1000. * gate_mm / full_width, Finish(), STOCK)


def _render(rgb, base, exposure, finish, view, ev, origin, shape):
    """Run the native slide operations with explicit tables, including area grain.

    This small adapter follows detail.native_crop. It accepts already padded
    tiles and their original frame shape, so the released grain counter stays
    in full-frame coordinates without registering a temporary stock.
    """
    h, w = rgb.shape[:2]
    y, x = origin
    if (len(shape) != 2 or not 0 <= y <= shape[0] - h or not 0 <= x <= shape[1] - w
            or not -16 <= ev <= 16):
        raise ValueError("Invalid exposure or slide crop")
    p = slide_view.for_view(base, view)
    pitch = finish.gate_mm * 1000. / max(shape)
    ctl = Controls(film_ev=ev)
    bias = np.zeros(2)
    step = max(1, material._TILE // w)
    field = np.empty(rgb.shape, np.float32)
    spatial = finish.diffusion or finish.halation or finish.grain
    for i in range(0, h, step):
        block = rgb[i:i+step].reshape(-1, 3)
        if not np.isfinite(block).all():
            raise ValueError("Nonfinite input")
        incident = spectra.expose(np.maximum(block.astype(float), 0.), exposure)
        if not spatial:
            d = material._density(incident, p, ctl, bias)
            incident = material._finish(d, p, ctl, bias)
        field[i:i+step].reshape(-1, 3)[:] = incident
    if not spatial:
        return field

    temp = np.empty((h, w), np.float32)
    optics._optical(field, pitch, OPTIC, finish.halation, finish.diffusion, temp)
    for i in range(0, h, step):
        block = field[i:i+step].reshape(-1, 3)
        block[:] = material._density(block.astype(float), p, ctl, bias)
    optics._adjacency(field, pitch, OPTIC, finish.diffusion, temp)
    del temp
    maximum = p.film.develop(np.full((1, 3), p.film.lo))[0]
    if finish.grain:
        grain_sampling.add_noise(field, origin, shape, STOCK, finish.seed,
                                 finish.grain, pitch, maximum)
    pixels = field.reshape(-1, 3)
    for i in range(0, len(pixels), material._TILE):
        block = pixels[i:i+material._TILE]
        block[:] = material._finish(np.clip(block.astype(float), 0., maximum), p, ctl, bias)
    return field


def render(rgb, *, view="lightbox", gate_mm=36., full_shape=None, origin=(0, 0),
           grain=1., diffusion=1., halation=1., seed=137, ev=0.):
    """Input is metered scene-linear Rec.2020. Return display-linear sRGB."""
    a = np.asarray(rgb)
    if a.ndim != 3 or a.shape[-1] != 3 or not a.size:
        raise ValueError("Expected a nonempty H×W×3 image")
    f = Finish(grain=grain, halation=halation, diffusion=diffusion, gate_mm=gate_mm, seed=seed)
    shape = a.shape[:2] if full_shape is None else full_shape
    return _render(a, process(), table(), f, view, ev, origin, shape)
