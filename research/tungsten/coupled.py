"""R8. Couple the emulsion exit position and ray slope before reflection.

Use the R5 path probabilities, spectra and incident blur, the R6 negative
texture and the R7 optical print. All distances are film-plane micrometres.
No light source detection, clipping compensation or post-print tint.
"""
from functools import lru_cache

import numpy as np
from scipy.ndimage import map_coordinates
from scipy.signal import fftconvolve

from . import detail, enlargement, exposure, halation, negative, transport


def conditional(sigma):
    """E[exit offset | slope] per unit slope and residual per-axis RMS.

    For independent small angular kicks at a constant rate through depth z,
    X is the integral of the slope. Var(X) = sigma² and Cov(X,S) = z*a/2,
    where a is the variance of the scattering slope. The focused pupil adds
    independent slope variance at the reference plane. See the derivation
    and limitations of the 500T proxy in Independent-800T.md.
    """
    z = transport.DEPTH
    a = 3. * (sigma / z)**2
    pupil = 1. / (4 * transport.F_NUMBER * halation.INDEX)
    fraction = a / (a + pupil**2)
    return .5 * z * fraction, sigma * np.sqrt(1. - .75 * fraction)


def incident(plate):
    """Pair the frozen angular quadrature with its original spectral flux.

    The archived transport stores (distance, flux) in integration batches.
    Match on the unshifted, unique radii so this does not depend on batch
    order. Both paths leave the *same* coating before the base. A pressure
    plate reflection randomizes only the second leg.
    """
    paths = transport.paths()
    radius, energy = paths.leaving if plate else paths.boundary
    groups = []
    for (slope, _), sigma in zip(transport.rays(), detail.fit()[0, :2], strict=True):
        if plate:
            distance, _ = transport.passage(1. / np.hypot(1., slope))
        else:
            # Each specular round trip continues in the same lateral direction.
            distance = np.concatenate([2*k*halation.BASE*slope for k in range(1, 5)])
            slope = np.tile(slope, 4)
        shift, residual = conditional(sigma)
        groups.append((distance, distance + shift*slope, residual))

    original = np.concatenate([g[0] for g in groups])
    order = np.argsort(original)
    indices = np.argsort(radius)
    if not (np.array_equal(original[order], radius[indices])
            and np.all(np.diff(original[order]) > 0.)):
        raise ValueError("Ambiguous ray identity in the archived quadrature")
    matched = np.empty_like(energy)
    matched[order] = energy[indices]
    for (_, shifted, residual), flux in zip(groups, np.split(matched, len(groups)), strict=True):
        yield shifted, flux, residual


def footprint(pitch, plate):
    """Keep angular selection of each component before averaging over azimuth."""
    total = 0.
    for radius, flux, residual in incident(plate):
        # footprint normalizes each record. Restore the component's actual
        # share of returned exposure, including angle-dependent attenuation.
        mass = flux[radius < transport.EXTENT].sum(0)
        image = transport.footprint((radius, flux), pitch, incident=False)
        for channel in image:
            channel[:] = detail.smooth(channel, residual / pitch)
        total = total + mass[:, None, None] * image
    return total / total.sum((1, 2), keepdims=True)


@lru_cache(maxsize=6)
def kernels(pitch):
    boundary = footprint(pitch, plate=False)
    leaving = footprint(pitch, plate=True)
    entering = transport.footprint(transport.paths().entering, pitch, incident=False)
    plate = np.maximum(0., fftconvolve(leaving, entering, mode="same", axes=(1, 2)))
    plate /= plate.sum((1, 2), keepdims=True)
    return np.concatenate((boundary, plate)).astype(np.float32)


def expose(rgb, pitch, settings, table=None):
    """Redistribute the same six spectral returns on the original sampling grid."""
    if table is None:
        table = transport.lookup(settings.halation, settings.filter_code)
    field, reduced = exposure.separate(rgb, table, pitch)
    detail.spread(field, pitch, settings.diffusion)
    if reduced is None:
        return field
    step = halation.grid_step(pitch)
    psfs = kernels(pitch*step)
    h, w = field.shape[:2]
    x = (np.arange(w)+.5)/step - .5
    for c in range(3):
        ret = halation.reflect_blur(reduced[..., c], psfs[c])
        ret += halation.reflect_blur(reduced[..., c+3], psfs[c+3])
        if step == 1:
            field[..., c] += ret
            continue
        for y in range(0, h, 128):
            out = field[y:y+128, :, c]
            v = (np.arange(y, y+len(out))+.5)/step - .5
            out += map_coordinates(ret, np.broadcast_arrays(v[:, None], x), order=1, mode="nearest")
    return field


def render(rgb, settings, *, reference, texture, table=None):
    pitch = 1000. * settings.gate_mm / max(rgb.shape[:2])
    field = expose(rgb, pitch, settings, table)
    dye = negative.develop(field, pitch, settings, texture=texture)
    return enlargement.print_negative(dye, reference, pitch)


def crop(rgb, box, settings, *, reference, texture, table=None):
    """Use the full frame pitch and retain all contributing paths at each stage."""
    h, w = rgb.shape[:2]
    x, y, width, height = box
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid native crop")
    pitch = 1000. * settings.gate_mm / max(h, w)
    step = halation.grid_step(pitch) if settings.halation else 1
    backing = (int(np.ceil(transport.EXTENT/(pitch*step))) + 2)*step if settings.halation else 0
    adjacency = detail.support(pitch, settings.diffusion)
    printer = enlargement.support(pitch)

    def area(pad, grid=1):
        return (max(0, y-pad)//grid*grid, max(0, x-pad)//grid*grid,
                min(h, y+height+pad), min(w, x+width+pad))

    def trim(image, outer, inner):
        top, left = outer[:2]
        return image[inner[0]-top:inner[2]-top, inner[1]-left:inner[3]-left]

    coat = area(printer + adjacency + max(adjacency, backing), step)
    develop, project = area(printer + adjacency), area(printer)
    light = expose(trim(rgb, (0, 0), coat), pitch, settings, table)
    dye = negative.develop(trim(light, coat, develop), pitch, settings,
                           origin=develop[:2], texture=texture)
    image = enlargement.print_negative(trim(dye, develop, project), reference, pitch)
    return trim(image, project, area(0))
