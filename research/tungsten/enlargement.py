"""R4. Project the R3 negative through an f/8 lens onto an 8× optical print.

Airy diffraction before paper exposure, then two separate substrate paths.
The paper transport constants are Engeldrum's example in PICS 2003, p.132.
They describe a generic paper. The spectral material remains Portra Endura.
"""
from functools import lru_cache

import numpy as np
from scipy.signal import fftconvolve, oaconvolve
from scipy.special import j1

from . import chemistry as chem, detail, halation, interaction, negative

MAGNIFICATION = 8.
F_NUMBER = 8.
REFLECTANCE = .80
SCATTER_PER_MM = 143.
PASS = .50
NODES = np.linspace(380., 780., 9)
RANK = 20


def radial(pitch, limit, resolution, law):
    """Integrate a positive circular PSF over pixel footprints, in film µm."""
    if pitch >= 2 * limit:
        return np.ones((1, 1))
    radius = int(np.floor(limit/pitch + .5))
    count = max(3, int(np.ceil(pitch/resolution)))
    axis = (np.arange(-radius, radius+1)[:, None] + (np.arange(count)+.5)/count - .5) * pitch
    r = np.hypot(axis.ravel()[:, None], axis.ravel())
    surface = np.where(r <= limit, law(r), 0.)
    length = len(axis)
    k = surface.reshape(length, count, length, count).sum((1, 3))
    return k / k.sum()


def airy(pitch, nm):
    # Effective f-number in the plane of the negative, unit pupil magnification.
    wave = .001 * nm * F_NUMBER * (1. + 1./MAGNIFICATION)

    def intensity(r):
        z = np.pi * r / wave
        amplitude = np.divide(2*j1(z), z, where=z > 0., out=np.ones_like(z))
        return amplitude**2

    return radial(pitch, 20.*wave, wave/8., intensity)


@lru_cache(maxsize=8)
def paper_psf(pitch):
    # Eq. A1. Unit normalization is necessary because sensitometry already
    # includes the substrate's DC response. Paper distances scale back to film.
    rate = SCATTER_PER_MM * (1./REFLECTANCE - REFLECTANCE) * MAGNIFICATION / 1000.

    def surface(r):
        t = np.exp(-rate*r)
        return t / (1.-REFLECTANCE**2 * t)**2

    return radial(pitch, 12./rate, .10/rate, surface)


@lru_cache(maxsize=8)
def projection(pitch):
    """Combine the pupil and both emulsion exposure paths (Eq. 2, Tf≈1)."""
    paper = paper_psf(pitch)
    filters = []
    for wavelength in NODES:
        direct = airy(pitch, wavelength)
        indirect = fftconvolve(direct, paper)
        n = len(paper)//2
        total = np.pad(direct, n) + REFLECTANCE * PASS * np.maximum(indirect, 0.)
        filters.append(total / total.sum())
    return filters


def support(pitch):
    # One more paper traversal when viewing the reflective print.
    return max(map(len, projection(pitch)))//2 + len(paper_psf(pitch))//2


def blur(x, k):
    if len(k) == 1:
        return x
    r = len(k)//2
    return oaconvolve(np.pad(x, r, mode="symmetric"), k, mode="valid")


def bands(lamp):
    """Interpolate the diffraction kernel over λ. Retain all 401 spectral samples."""
    grid = np.eye(len(NODES))
    mix = np.stack([np.interp(chem.NM, NODES, col) for col in grid], axis=1)
    return (mix[:, :, None] * lamp[:, None, :]).reshape(len(chem.NM), -1)


def paper_image(dye, lamp, pitch):
    height, width = dye.shape[:2]
    kernels = projection(pitch)
    spare = max(map(len, kernels))//2
    step = max(64, 1_100_000 // width)
    layers = np.empty_like(dye, dtype=np.float32)
    for y in range(0, height, step):
        a, b = max(0, y-spare), min(height, y+step+spare)
        region = dye[a:b].reshape(-1, 3)
        light = np.empty((len(region), len(kernels)*3))
        for i in range(0, len(region), 8192):
            t = np.exp(-chem.LOG10 * (region[i:i+8192] @ chem.film().dye))
            light[i:i+8192] = t @ lamp
        light = light.reshape(b-a, width, len(kernels), 3)
        out = layers[y:y+step]
        for c in range(3):
            x = np.zeros((len(out), width))
            for j, k in enumerate(kernels):
                x += blur(light[..., j, c], k)[y-a:y-a+len(out)]
            out[..., c] = np.log10(np.maximum(x, 1.e-30))
        out[:] = chem.paper().develop(out.astype(float))
    return layers


@lru_cache(maxsize=1)
def basis():
    """A basis for *differences* between neighboring half-path transmission spectra."""
    paper = chem.paper()
    grid = np.indices((7, 7, 7)).reshape(3, -1).T * (paper.loads[-1]/6.)
    spectra = 10.**(-.5 * (grid @ paper.dye))
    return np.linalg.svd(spectra, full_matrices=False)[2][:RANK]


def half(values):
    return np.exp(-.5 * chem.LOG10 * (values @ chem.paper().dye))


def view(paper, pitch):
    """View through the developed paper, scatter under the dyes, then return.

    Use an orthogonal projection for the off-pixel change only. Direct and
    return transmittance and the D50 observer use the full wavelength grid.
    """
    surface = paper_psf(pitch)
    b = basis()
    height, width = paper.shape[:2]
    step = max(64, 1_100_000 // width)
    spare = len(surface)//2
    out = np.empty_like(paper, dtype=np.float32)
    for y in range(0, height, step):
        first, end = max(0, y-spare), min(height, y+step+spare)
        region = paper[first:end].reshape(-1, 3)
        components = np.empty((len(region), len(b)))
        for i in range(0, len(region), 8192):
            components[i:i+8192] = half(region[i:i+8192]) @ b.T
        for component in components.T:
            x = component.reshape(end-first, width)
            x[:] = blur(x, surface) - x
        start = (y-first) * width
        result = out[y:y+step].reshape(-1, 3)
        for i in range(0, len(result), 8192):
            s = slice(start+i, start+min(i+8192, len(result)))
            t = half(region[s])
            result[i:i+8192] = (t * (t + components[s] @ b)) @ chem.booth()
    return out


def print_negative(dye, reference, pitch):
    """One fixed optical projection. No display transfer function or sharpening."""
    lamp = bands(chem.enlarger(reference))
    paper = paper_image(dye, lamp, pitch)
    return view(paper, pitch)


def render(rgb, settings, *, reference, table=None):
    pitch = 1000. * settings.gate_mm / max(rgb.shape[:2])
    field = negative.expose(rgb, pitch, settings, table)
    dye = negative.develop(field, pitch, settings, texture=interaction.granulate)
    return print_negative(dye, reference, pitch)


def crop(rgb, box, settings, *, reference, table=None):
    h, w = rgb.shape[:2]
    x, y, width, height = box
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid native crop")
    edge = max(h, w)
    pitch = 1000. * settings.gate_mm / edge
    guard = support(pitch)
    pad = negative.margin(edge, settings) + guard
    step = halation.grid_step(pitch) if settings.halation else 1
    top, left = max(0, (y-pad)//step*step), max(0, (x-pad)//step*step)
    expanded = rgb[top:y+height+pad, left:x+width+pad]
    layers = negative.expose(expanded, pitch, settings, table)
    dev = detail.support(pitch, settings.diffusion)
    dy, dx = max(0, y-top-guard-dev), max(0, x-left-guard-dev)
    values = layers[dy:y-top+height+guard+dev, dx:x-left+width+guard+dev]
    top, left = top+dy, left+dx
    dye = negative.develop(values, pitch, settings, origin=(top, left), texture=interaction.granulate)
    i, j = max(0, y-top-guard), max(0, x-left-guard)
    sub = dye[i:y-top+height+guard, j:x-left+width+guard]
    print_rgb = print_negative(sub, reference, pitch)
    return print_rgb[y-top-i:y-top-i+height, x-left-j:x-left-j+width]
