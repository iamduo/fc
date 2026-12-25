"""Optional Bayer input study, separate from the film and disabled by default.

Estimate a shot plus read variance from the photograph alone, then shrink
fine-scale fluctuations on linear photosites. Never write the original or
infer values for saturated photosites. High-frequency scene structure can
bias the estimate. Prefer an untreated input when that risk is unacceptable.
"""
from dataclasses import replace
from hashlib import sha256
from pathlib import Path

import numpy as np
import rawpy
from scipy.ndimage import convolve1d, maximum_filter, uniform_filter
from scipy.optimize import least_squares

from filmcomputer import photo


def variance(phase, maximum):
    """Fit variance = slope × mean + intercept in black-subtracted camera codes.

    Same-color HH differences cancel locally linear tones. Their coefficients
    have unit L2 norm. Estimate standard deviation by a robust absolute median.
    """
    h, w = np.array(phase.shape) // 2 * 2
    cells = phase[:h, :w].reshape(h//2, 2, w//2, 2)[::5]
    level = cells.mean(axis=(1, 3))
    hh = (cells[:, 0, :, 0] - cells[:, 0, :, 1] - cells[:, 1, :, 0] + cells[:, 1, :, 1])*.5
    bins = []
    for value in 2.**np.arange(3, 15):
        valid = (value <= level) & (level < min(2*value, .94*maximum))
        if valid.sum() >= 3000:
            sigma = np.median(abs(hh[valid])) / .67448975
            if sigma > 0.:
                bins.append((np.median(level[valid]), sigma))
    if len(bins) < 3:
        raise ValueError("Not enough tonal levels for the optional sensor estimate")
    mu, std = np.asarray(bins, dtype=float).T

    def residual(z):
        return np.log(mu*z[0]+z[1]) - 2*np.log(std)

    fit = least_squares(residual, [1., 25.], bounds=(.01, np.inf), loss="soft_l1", f_scale=.12)
    if not fit.success:
        raise ValueError("Sensor variance did not converge")
    return fit.x


def isolated(raw, parameters, ceiling):
    """Suppress only faint single sites well above their brightest neighbor."""
    mask = np.ones((5, 5), dtype=bool)
    mask[2, 2] = False
    peak = maximum_filter(raw, footprint=mask)
    gain, read = np.median(parameters, axis=0).astype("f")
    scale = np.sqrt(np.maximum(peak, 0.) * gain + read)
    candidate = (raw > peak + 4.*scale) & (raw < .2*ceiling)
    replacement = (25*uniform_filter(raw, 5)-raw)/24.
    return np.where(candidate, replacement, raw)


def shrink(planes, parameters):
    """Undecimated spline wavelets. Separate common and color residuals.

    At each scale integrate the squared difference of the two low-pass
    kernels to obtain noise power. Use the local variance estimate to
    whiten the four sites before deciding how much detail to retain.
    """
    gain, read = parameters.T.astype("f")[:, :, None, None]
    noise = gain*np.maximum(uniform_filter(planes, (1, 5, 5)), 0.) + read
    acc = np.zeros_like(planes)
    kernel = np.ones(1)
    for step in (1, 2, 4, 8):
        taps = np.zeros(4*step+1)
        taps[::step] = np.array([1, 4, 6, 4, 1])/16
        smooth = convolve1d(convolve1d(planes, taps, axis=2), taps, axis=1)
        new = np.convolve(kernel, taps)
        dot = kernel @ new[2*step:-2*step]
        power = float((kernel @ kernel)**2 + (new @ new)**2 - 2*dot**2)
        side = 4*step + 1
        predicted = power*uniform_filter(noise, size=(1, side, side))
        std = np.sqrt(np.maximum(predicted, 1.e-9))
        detail = (planes-smooth)/std
        common = detail.mean(axis=0)
        light = uniform_filter(common**2, side)*4.
        color = uniform_filter(((detail-common)**2).sum(0), side)/3.
        # Mildly more conservative about retaining a chromatic fluctuation.
        keep_l = np.maximum(0., 1.-1.25/np.maximum(light, 1.e-9))
        keep_c = np.maximum(0., 1.-1.45/np.maximum(color, 1.e-9))
        acc += std*(common*(keep_l-keep_c)+detail*keep_c)
        planes, kernel = smooth, new
    return acc + planes


def filter_mosaic(image, black, white):
    """Filter only LibRaw's writable in-memory buffer, in overlapping bands."""
    if image.ndim != 2 or any(i % 2 for i in image.shape) or image.dtype != np.uint16:
        raise ValueError("Expected a 16-bit Bayer mosaic with even dimensions")
    if (black.shape != (2, 2) or white.shape != (2, 2) or not np.all(white > black)):
        raise ValueError("Invalid sensor limits")
    phases = list(np.ndindex(2, 2))
    planes = np.stack([image[i::2, j::2].astype("f")-float(black[i, j]) for i, j in phases])
    limits = (white-black).ravel()
    parameters = np.array([variance(c, m) for c, m in zip(planes, limits, strict=True)])
    for row in range(0, planes.shape[1], 480):
        # More than the accumulated spline, variance and impulse-filter support.
        top = max(0, row-96)
        end = min(planes.shape[1], row+480+96)
        part = planes[:, top:end]
        raw = part.reshape(2, 2, end-top, -1).transpose(2, 0, 3, 1).reshape(2*(end-top), -1)
        fixed = isolated(raw, parameters, limits.min())
        corrected = shrink(np.stack([fixed[i::2, j::2] for i, j in phases]), parameters)
        for idx, (i, j) in enumerate(phases):
            original = image[2*row+i:2*(row+480):2, j::2]
            value = corrected[idx, row-top:row-top+len(original)] + float(black[i, j])
            ceiling = int(white[i, j])
            # Preserve the near-white mask exactly, including partial clips.
            use = original < .97*ceiling
            original[use] = np.rint(value[use]).clip(0, int(.97*ceiling)-1).astype("uint16")
    return parameters


def preprocess(frame):
    if not frame.info.get("daylight_gate"):
        raise ValueError("The optional sensor treatment requires a Bayer RAW")
    if photo.sha256(frame.path) != frame.digest:
        raise ValueError("RAW changed since metering")
    with rawpy.imread(str(frame.path)) as raw:
        if raw.raw_pattern is None or raw.raw_pattern.shape != (2, 2):
            raise ValueError("Expected a 2 by 2 Bayer mosaic")
        pattern = raw.raw_colors_visible[:2, :2]
        if sorted(raw.color_desc[c] for c in pattern.ravel()) != sorted(b"RGGB"):
            raise ValueError("Expected red, two green and blue photosites")
        black = np.array(raw.black_level_per_channel)[pattern]
        limits = raw.camera_white_level_per_channel
        if not limits or min(limits) <= 0:
            limits = [raw.white_level]*4
        parameters = filter_mosaic(raw.raw_image_visible, black, np.array(limits)[pattern])
        pixels = raw.postprocess(use_camera_wb=False, use_auto_wb=False, no_auto_bright=True,
                                 adjust_maximum_thr=0, gamma=(1, 1), output_bps=16, bright=1.,
                                 output_color=rawpy.ColorSpace.Rec2020,
                                 highlight_mode=rawpy.HighlightMode.Blend)
    rgb = photo.resize(pixels, max(frame.rgb.shape[:2]))
    if rgb.shape != frame.rgb.shape:
        raise ValueError("New input geometry differs from the original")
    np.maximum(rgb, 0., out=rgb)
    rgb *= np.float32(2.**frame.anchor)
    record = dict(kind="bayer-variance-1", method_sha256=sha256(Path(__file__).read_bytes()).hexdigest(),
                  variance=parameters.tolist())
    return replace(frame, rgb=rgb), record
