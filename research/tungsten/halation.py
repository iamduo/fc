"""Energy-preserving return through a clear support, before development.

The construction and optical depths below are explicit hypotheses. The model
uses independent sensitivities, positive, angle-integrated footprints and
a separate diffuse plate path. It never imports a released film profile.
"""
from dataclasses import dataclass
from functools import lru_cache

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates
from scipy.signal import fftconvolve
from scipy.special import expit

from . import chemistry as chem

# Nominal clear triacetate and pressure-plate assumptions. All distances in µm.
BASE = 127.
INDEX = 1.485
SCATTER = .78
PLATE = .09
RETURN_BLUR = 58.
PLATE_BLUR = 340.
EXTENT = 4500.
# Resolve the backing paths on a uniform lattice, independently of scan pitch.
CELL = 15.


def fresnel(cosine):
    """Unpolarized light leaving the support, including total internal reflection."""
    ct = np.sqrt(np.maximum(1. - INDEX**2 * (1. - cosine**2), 0.))
    rs = (INDEX * cosine - ct) / (INDEX * cosine + ct)
    rp = (cosine - INDEX * ct) / (cosine + INDEX * ct)
    return (rs**2 + rp**2) / 2


def media():
    """Pre-development attenuation. The processed orange mask is absent here."""
    w = chem.NM
    sensitivity = chem.film().sensitivity / chem.QUAD[:, None]
    response = sensitivity / sensitivity.max(0)
    grains = .55 * expit((468.-w) / 14.)
    turbidity = (550./w)**1.4
    depth = (response * [.20, .72, .45] + turbidity[:, None] * [.06, .48, .20]
             + grains[:, None])
    yellow = .015 + 1.435 * expit((496.-w) / 16.)
    behind = np.c_[np.zeros(len(w)), depth[:, 0], depth[:, :2].sum(1) + yellow]
    support = .008 * (550./w)**.8 + .06 * expit((392.-w) / 8.)
    return 10.**-depth, 10.**-behind, 10.**-support[:, None]


def capture(layer, below, sec):
    """Pass through, reflect, traverse deeper layers again, absorb on return."""
    return layer * below**(1+sec) * (1-layer**sec) / (1-layer)


@dataclass(frozen=True)
class Paths:
    # Extra layer responses relative to direct exposure. (401, 3)
    base: np.ndarray
    plate: np.ndarray
    # Lateral radii and spectral averages for the returned paths.
    radii: np.ndarray
    energy: np.ndarray


@lru_cache(maxsize=1)
def paths():
    layer, below, support = media()
    # Lambertian flux has uniform sin²(theta). Quadrature nodes avoid grazing infinity.
    count = 2048
    u = (np.arange(count) + .5) / count
    cosine = np.sqrt(1 - u)
    reflect = fresnel(cosine)
    illuminant = chem.lamp("T3200")[:, None] * chem.film().sensitivity
    total = np.zeros_like(layer)
    radii, energies = [], []
    # Chunk the 401x3 spectral/angular integral to keep the workspace small.
    for k in range(1, 5):
        r = (2 * k * BASE) * np.sqrt(u) / cosine
        for start in range(0, count, 128):
            region = slice(start, start+128)
            sec = 1 / cosine[region, None, None]
            path = 2*k*BASE*sec
            # Only the final return traverses the emulsion. Earlier hits
            # retain 12% specularly. Beer-Lambert attenuation along the base.
            attenuation = support**(2*k*sec) * 10.**(-.25 * (path - 2*BASE) / 1000.)
            weight = (SCATTER / count) * reflect[region, None, None]**k * .12**(k-1)
            returned = weight * attenuation * capture(layer, below, sec)
            total += returned.sum(0)
            radii.append(r[region])
            energies.append((illuminant * returned).sum(1))
    escape = (1.-SCATTER) * (1.-fresnel(1.)) + SCATTER * np.mean(1.-reflect)
    plate = escape * PLATE * (1.-fresnel(1.)) * support**2.24 * capture(layer, below, 1.12)
    return Paths(total, plate, np.concatenate(radii), np.vstack(energies))


def weights(amount, glass=None):
    """Three direct and six returned response curves. Preserve uniform exposure per nm."""
    sensor = chem.film().sensitivity
    w = sensor / (chem.lamp("T3200") @ sensor)
    if glass is not None:
        w = w * glass[:, None]
    if not amount:
        return w
    p = paths()
    direct = w / (1. + amount * (p.base + p.plate))
    return np.column_stack((direct, direct * amount * p.base, direct * amount * p.plate))


def grid_step(pitch):
    return max(1, int(CELL / pitch))


def radius(pitch):
    return int(np.ceil(EXTENT / pitch))


def support(pitch):
    step = grid_step(pitch)
    return (radius(step*pitch) + 2) * step


@lru_cache(maxsize=6)
def kernels(pitch):
    """Project annular flux into the film plane, keeping the high-angle tail.

    Conditional angular shapes use a 3200 K spectrum per layer. The two
    paths' relative amplitudes still vary per wavelength at every pixel.
    """
    p = paths()
    n = radius(pitch)
    coord = np.arange(-n, n+1) * pitch
    distance = np.hypot(coord[:, None], coord)
    index = np.minimum(np.rint(distance/pitch).astype(int), n+1)
    counts = np.bincount(index.ravel(), minlength=n+2)
    taper = .5 + .5 * np.cos(np.pi * np.clip((distance / EXTENT - .88) / .12, 0., 1.))
    kernels = []
    slot = np.rint(p.radii / pitch).astype(int)
    for energy in p.energy.T:
        annuli = np.bincount(slot, weights=energy, minlength=n+2)[:n+2]
        annuli[-1] = 0.
        profile = (annuli / np.maximum(1, counts))[index]
        spread = gaussian_filter(profile, RETURN_BLUR / pitch, mode="constant") * taper
        kernels.append(spread / spread.sum())
    plate = np.exp(-.5 * (distance / PLATE_BLUR)**2) * taper
    return np.stack([*kernels, plate/plate.sum()]).astype("f")


def reflect_blur(plane, kernel):
    radius = len(kernel)//2
    padded = np.pad(plane, radius, mode="symmetric")
    out = fftconvolve(padded, kernel, mode="valid")
    return np.maximum(out, 0.)


def add(field, reduced, pitch):
    """Add the two broad returns to the full-resolution direct field in place."""
    grid = grid_step(pitch)
    kernels_ = kernels(grid*pitch)
    h, w = field.shape[:2]
    x = (np.arange(w) + .5) / grid - .5
    for c in range(3):
        scatter = reflect_blur(reduced[..., c], kernels_[c])
        scatter += reflect_blur(reduced[..., c+3], kernels_[3])
        if grid == 1:
            field[..., c] += scatter
            continue
        for y in range(0, h, 128):
            dest = field[y:y+128, :, c]
            v = (np.arange(y, y+len(dest)) + .5) / grid - .5
            coords = np.broadcast_arrays(v[:, None], x)
            dest += map_coordinates(scatter, coords, order=1, mode="nearest")
    return field
