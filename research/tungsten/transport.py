"""Directional light return through clear support and an adjacent dark plate.

Extrapolating an MTF to ray angles is underdetermined. This version uses
the deepest measured layer as a proxy, small independent deflections along
the coating, a nominal lens cone, and a separate diffuse return across air.
"""
from dataclasses import dataclass
from functools import lru_cache

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.signal import fftconvolve

from . import chemistry as chem, detail, exposure, halation as base, negative

DEPTH = 35.5  # µm to red record in the 500T micrograph, Montméa, Appendix 4
AIR_GAP = 20.  # film-to-plate allowance, unmeasured
F_NUMBER = 2.8
SAMPLES = 2048
EXTENT = 2200.


@dataclass(frozen=True)
class Paths:
    returned: np.ndarray
    plate: np.ndarray
    boundary: tuple
    leaving: tuple
    entering: tuple


def rays(depth=DEPTH):
    """Radial quadrature of two isotropic Gaussians in slope space.

    With constant independent kicks, var(x) = D z³/3 and var(slope) = D z.
    Add per-axis variance of a circular pupil under paraxial refraction.
    """
    core, skirt, ratio, *_ = detail.fit()[0]
    v = (np.arange(SAMPLES) + .5) / SAMPLES
    pupil = 1. / (4 * F_NUMBER * base.INDEX)
    for blur, share in ((core, ratio), (skirt, 1.-ratio)):
        sigma = np.hypot(np.sqrt(3.) * blur / depth, pupil)
        yield sigma * np.sqrt(-2.*np.log(v)), share/SAMPLES


def passage(inside_cos):
    """Both directions see the same Fresnel fraction for reciprocal rays."""
    air_cos = np.sqrt(np.maximum(0., 1.-base.INDEX**2 * (1.-inside_cos**2)))
    air_slope = np.sqrt(np.maximum(0., 1.-air_cos**2))/np.maximum(air_cos, 1.e-10)
    lateral = base.BASE * np.sqrt(np.maximum(0., inside_cos**-2-1.)) + AIR_GAP * air_slope
    return lateral, 1. - base.fresnel(inside_cos)


def path_data(depth=DEPTH):
    layer, below, support = base.media()
    light = chem.lamp("T3200")[:, None] * chem.film().sensitivity
    total = np.zeros_like(layer)
    escape = np.zeros_like(support)
    boundary, leaving, entering = [], [], []
    for slope, share in rays(depth):
        cosine = 1. / np.hypot(1., slope)
        bounce = base.fresnel(cosine)
        distance, outward = passage(cosine)
        for start in range(0, SAMPLES, 128):
            window = slice(start, start+128)
            sec = 1. / cosine[window, None, None]
            capture = base.capture(layer, below, sec)
            # The escape and internal paths partition the incoming energy.
            outgoing = share * outward[window, None, None] * support**sec
            escape += outgoing.sum(0)
            leaving.append((distance[window], (light * outgoing).sum(1)))
            for k in range(1, 5):
                path = 2 * k * base.BASE * sec
                attenuation = support**(2*k*sec) * 10.**(-.25*(path-2*base.BASE)/1000.)
                hit = share * bounce[window, None, None]**k * .12**(k-1)
                energy = hit * capture * attenuation
                total += energy.sum(0)
                boundary.append((2*k*base.BASE*slope[window], (light * energy).sum(1)))

    # The independent reflection at the black plate randomizes the azimuth.
    # Uniform sin² in air for Lambertian *flux*. Refract back into the base.
    u = (np.arange(SAMPLES) + .5) / SAMPLES
    cosine = np.sqrt(1. - u/base.INDEX**2)
    distance, inward = passage(cosine)
    plate = np.zeros_like(layer)
    for start in range(0, SAMPLES, 128):
        window = slice(start, start+128)
        sec = 1. / cosine[window, None, None]
        amount = base.PLATE * escape * inward[window, None, None] / SAMPLES
        energy = amount * support**sec * base.capture(layer, below, sec)
        plate += energy.sum(0)
        entering.append((distance[window], (light * energy).sum(1)))

    def collect(parts):
        return tuple(np.concatenate(rows) for rows in zip(*parts))

    return Paths(total, plate, collect(boundary), collect(leaving), collect(entering))


@lru_cache(maxsize=1)
def paths():
    return path_data()


def weights(amount, glass=None):
    w = base.weights(0., glass)
    if not amount:
        return w
    p = paths()
    direct = w / (1. + amount * (p.returned + p.plate))
    return np.column_stack((direct, direct * amount * p.returned, direct * amount * p.plate))


@lru_cache(maxsize=8)
def lookup(amount, filter_code):
    return exposure.pack(exposure.daylight() @ weights(amount, exposure.glass(filter_code)))


def footprint(paths_, pitch, incident=True):
    """Integrate azimuth into pixels with bilinear deposition at the sample centers."""
    radius = int(np.ceil(EXTENT/pitch))
    max_radius = 1 + radius
    r, energy = paths_
    keep = (r < EXTENT) & (energy.sum(1) > 0.)
    r, energy = r[keep] / pitch, energy[keep]
    # Eight-fold symmetry fills the circle using a single octant.
    side = max_radius+1
    area = np.zeros((3, side, side))
    for start in range(0, len(r), 256):
        stop = min(len(r), start+256)
        count = max(32, int(np.ceil(2*np.max(r[start:stop]))))
        theta = (np.arange(count)+.5)*np.pi/(4*count)
        x = r[start:stop, None] * np.cos(theta)
        y = r[start:stop, None] * np.sin(theta)
        ix, iy = x.astype(int), y.astype(int)
        flux = energy[start:stop] / (8*count)
        for a in (0, 1):
            for b in (0, 1):
                idx = (ix+a)*side + iy+b
                value = (1.-np.abs(x-ix-a)) * (1.-np.abs(y-iy-b))
                for c in range(3):
                    result = np.bincount(idx.ravel(), (value * flux[:, c, None]).ravel(),
                                         minlength=side*side)
                    area[c] += result.reshape(side, side)
    area = area + area.swapaxes(1, 2)
    area[:, 0, :] *= 2
    area[:, :, 0] *= 2
    coords = np.abs(np.arange(-radius, radius+1))
    image = area[:, coords[:, None], coords]
    # Finite width of the incident beam, before the backing.
    for c, (small, large, ratio, *_) in enumerate(detail.fit() if incident else ()):
        image[c] = (ratio * gaussian_filter(image[c], small/pitch, mode="constant")
                    + (1.-ratio) * gaussian_filter(image[c], large/pitch, mode="constant"))
    return image / image.sum((1, 2), keepdims=True)


@lru_cache(maxsize=6)
def kernels(pitch):
    p = paths()
    direct = footprint(p.boundary, pitch)
    leaving = footprint(p.leaving, pitch)
    entering = footprint(p.entering, pitch, incident=False)
    plate = np.maximum(0., fftconvolve(leaving, entering, mode="same", axes=(1, 2)))
    plate /= plate.sum((1, 2), keepdims=True)
    return np.concatenate((direct, plate)).astype(np.float32)


def add(field, reduced, pitch):
    step = base.grid_step(pitch)
    psfs = kernels(pitch*step)
    h, w = field.shape[:2]
    x = (np.arange(w)+.5)/step - .5
    for c in range(3):
        light = base.reflect_blur(reduced[..., c], psfs[c])
        light += base.reflect_blur(reduced[..., c+3], psfs[c+3])
        if step == 1:
            field[..., c] += light
            continue
        for y in range(0, h, 128):
            band = field[y:y+128, :, c]
            v = (np.arange(y, y+len(band))+.5)/step - .5
            band += map_coordinates(light, np.broadcast_arrays(v[:, None], x), order=1, mode="nearest")


def expose(rgb, pitch, settings, table=None):
    if table is None:
        table = lookup(settings.halation, settings.filter_code)
    field, reduced = exposure.separate(rgb, table, pitch)
    detail.spread(field, pitch, settings.diffusion)
    if reduced is not None:
        add(field, reduced, pitch)
    return field


def render(rgb, settings, *, reference, texture, table=None):
    pitch = 1000.*settings.gate_mm / max(rgb.shape[:2])
    field = expose(rgb, pitch, settings, table)
    dye = negative.develop(field, pitch, settings, texture=texture)
    return negative.print_negative(dye, reference)


def crop(rgb, box, settings, *, reference, texture, table=None):
    h, w = rgb.shape[:2]
    x, y, width, height = box
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid native crop")
    edge = max(h, w)
    pitch = 1000.*settings.gate_mm / edge
    step = base.grid_step(pitch) if settings.halation else 1
    guard = detail.support(pitch, settings.diffusion)
    pad = guard + (int(np.ceil(EXTENT/(pitch*step))) + 2)*step
    top, left = max(0, (y-pad)//step*step), max(0, (x-pad)//step*step)
    light = rgb[top:y+height+pad, left:x+width+pad]
    field = expose(light, pitch, settings, table)
    dy, dx = max(0, y-top-guard), max(0, x-left-guard)
    region = field[dy:y-top+height+guard, dx:x-left+width+guard]
    top, left = top+dy, left+dx
    dye = negative.develop(region, pitch, settings, origin=(top, left), texture=texture)
    return negative.print_negative(dye[y-top:y-top+height, x-left:x-left+width], reference)
