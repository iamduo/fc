"""Exposure-dependent fine and clustered dye fields, calibrated in transmission.

Spatial sizes use the two-diameter power spectrum described by Stephenson
and Saunders. Montméa observed broader blue structure and smaller apparent
grain at higher exposures on scanned 500T. The transition below is a
hypothesis. Neither the transition nor channel correlations are 800T data.
"""
from functools import lru_cache

import colour
import numpy as np
from scipy.ndimage import convolve1d
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from filmcomputer import spectra
from . import aperture, chemistry as chem, grain, interaction

# A Gaussian with sigma s has noise power exp(-4 pi² s² f²). Match
# exp[-(2/(9 pi))^(1/3) (pi f d)²] for two example diameters, in µm.
WIDTHS = np.asarray([6.5, 15.]) * (2./(9*np.pi))**(1./6.) / 2.


def fractions(loads):
    """Use developed dye fraction as a proxy for recruitment of slower layers.

    The blue record retains more large clusters in the midtones. An extra
    factor of progress is the simplest monotone delay with the same endpoints.
    """
    p = np.clip(loads/chem.film().loads[-1], 0., 1.)
    p[..., 2] **= 2
    return np.stack((p, 1.-p), axis=-2)


@lru_cache(maxsize=1)
def common_fraction():
    """An explicit perceptual prior independent of sample photos and scan pitch.

    At gray, seek the least common component that keeps the mean variance
    of the two opponent dimensions below the variance in L*. Work at the
    48 µm measurement aperture, with the published per-channel RMS fixed.
    """
    f = chem.film()
    h = np.full(3, chem.REFERENCE)
    printer = chem.enlarger(h)
    mean = f.develop(h)
    target = grain.rms(f.read(mean[None, :]))
    response = chem.jacobian(10.**(-mean[None, :] @ f.dye), f.dye, f.weighted)
    mixture = np.sqrt(fractions(mean))

    def lab(x):
        return colour.XYZ_to_Lab(chem.print_exact(x, printer) @ spectra.SRGB_TO_XYZ.T)

    step = np.eye(3)*1.e-4
    grad = (lab(mean+step)-lab(mean-step)).T / 2.e-4

    def balance(rho):
        corr = (mixture.T @ mixture)*grain.correlations(rho)
        weighted = grad * grain.scales(response, target, corr)
        v = np.diag(weighted @ corr @ weighted.T)
        return v[1:].mean() - v[0]

    return brentq(balance, 0., .99999)


def moments(pitch, fractions_):
    """Whiten the lag covariance separately at each density.

    Preserve the cross-terms between the two populations when measuring
    second-order covariance through the aperture.
    """
    disk = aperture.aperture(pitch)
    overlap = fftconvolve(disk, disk[::-1, ::-1]).ravel()
    offsets = np.arange(1-len(disk), len(disk))
    radial = []
    for width in WIDTHS:
        k = grain.taps(width, pitch)
        ac = np.correlate(k, k, mode="full")
        coord = np.arange(len(ac)) - len(k) + 1
        axis = np.interp(offsets, coord, ac, left=0., right=0.)
        radial.append((np.outer(axis, axis)/(pitch*grain.disk_sigma(width))**2).ravel())
    lag = np.stack(radial)
    raw = np.sqrt(fractions_[..., :, None] * fractions_[..., None, :])
    raw *= grain.correlations(common_fraction())
    zero = np.einsum("nsij,s->nij", raw, lag[:, len(overlap)//2])
    norm = np.sqrt(np.diagonal(zero, axis1=1, axis2=2))
    mixing = np.linalg.cholesky(zero) / norm[..., None]
    amplitudes = np.sqrt(fractions_) / norm[:, None, :]
    inv = np.linalg.inv(np.linalg.cholesky(zero))[:, None, :, :]
    white = inv @ raw @ inv.swapaxes(-1, -2)
    first = np.einsum("nsij,s->nij", white, lag @ overlap)
    pair = (lag*overlap) @ lag.T
    second = np.einsum("nsik,st,ntjl->nijkl", white, pair, white)
    return mixing, first, second.reshape(len(zero), 9, 9), amplitudes


@lru_cache(maxsize=8)
def calibration(pitch):
    f = chem.film()
    axis, _, derivative, _ = grain.calibration()
    mean, j = axis[::4], derivative[::4]
    targets = f.read(mean)
    requested = grain.rms(targets)
    mix, first, second, amplitudes = moments(pitch, fractions(mean))
    z, weights, polynomials = aperture.quadrature()
    marks = z @ mix.swapaxes(1, 2)
    corr = mix @ first @ mix.swapaxes(1, 2)
    std = grain.scales(j, requested, corr)
    shift = np.zeros_like(mean)
    for _ in range(24):
        dye = aperture.develop(mean[:, None, :], std[:, None, :], shift[:, None, :], marks)
        t = np.exp(-chem.LOG10 * (dye @ f.dye)) @ f.weighted
        average = weights @ t
        alpha = t.swapaxes(1, 2) @ polynomials
        var = aperture.quadratic(alpha[..., :3], first) + .5*aperture.quadratic(alpha[..., 3:], second)
        observed = np.sqrt(var) / (chem.LOG10 * average)
        error = -np.log10(average) - targets
        if np.max(abs(observed/requested-1)) < .0005 and np.max(abs(error)) < .00005:
            return mean, std, shift, amplitudes
        std *= np.clip(requested / observed, .8, 1.25)
        shift -= np.linalg.solve(j, error[..., None])[..., 0]
    raise ValueError("Cluster calibration did not converge")


def field(band, pitch, origin, seed, axis, amplitudes):
    rho = common_fraction()
    rows, cols = band.shape[:2]
    z = np.zeros_like(band)
    for i, width in enumerate(WIDTHS):
        k = grain.taps(width, pitch)
        pad = len(k)//2
        noise = grain.normal((rows+2*pad, cols+2*pad), (origin[0]-pad, origin[1]-pad), seed, i)
        convolve1d(noise, k, axis=1, output=noise)
        convolve1d(noise, k, axis=0, output=noise)
        crop = noise[pad:pad+rows, pad:pad+cols]
        gain = 1. / (pitch*grain.disk_sigma(width))
        common = crop[..., 3] * np.float32(gain*np.sqrt(rho))
        for c in range(3):
            a = np.interp(band[..., c], axis[:, c], amplitudes[:, i, c])
            z[..., c] += (common + crop[..., c]*np.float32(gain*np.sqrt(1.-rho))) * a
    return z


def granulate(loads, pitch, seed, amount, origin=(0, 0)):
    interaction.interact(loads)
    if amount == 0:
        return loads
    axis, std, shift, amplitudes = calibration(pitch)
    step = max(16, 384_000 // loads.shape[1])
    for i in range(0, len(loads), step):
        band = loads[i:i+step]
        z = field(band, pitch, (origin[0]+i, origin[1]), seed, axis, amplitudes)

        def sample(v):
            return np.stack([np.interp(band[..., c], axis[:, c], v[:, c]) for c in range(3)], axis=-1)

        band[:] = aperture.develop(band, amount*sample(std), amount**2*sample(shift), z)
    return loads
