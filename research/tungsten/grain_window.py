"""Isolate simulated grain from everything already visible in the same RAW window."""
import numpy as np
from scipy.ndimage import gaussian_filter

from filmcomputer import photo
from . import detail, identity, negative
from .paired import lab


def latent(stem, meta):
    path = stem.with_suffix(".field.npy")
    if (meta["version"] != 6 or meta["action"] != "develop"
            or meta["files"].get(".field.npy") != photo.sha256(path)):
        raise ValueError("Require an intact R6 exposure archive")
    field = np.load(path, mmap_mode="r", allow_pickle=False)
    if field.dtype != np.float32 or list(field.shape) != meta["shape"]:
        raise ValueError("Unexpected exposure field")
    return field


def without_grain(field, meta, box, *, optical=False):
    x, y, w, h = box
    if min(x, y) < 0 or min(w, h) < 1 or x+w > field.shape[1] or y+h > field.shape[0]:
        raise ValueError("Invalid grain window")
    pitch = meta["pitch_um"]
    settings = negative.Settings(**{**meta["settings"], "grain": 0.})
    # The archive includes all light return and spread. Keep enough of the
    # development and optional lens neighborhoods for the requested window.
    from . import enlargement
    guard = enlargement.support(pitch) if optical else 0
    pad = detail.support(pitch, settings.diffusion) + guard
    top, left = max(0, y-pad), max(0, x-pad)
    region = field[top:y+h+pad, left:x+w+pad]
    dye = negative.develop(region, pitch, settings, texture=identity.texture(6))
    i, j = max(0, y-top-guard), max(0, x-left-guard)
    keep = dye[i:y-top+h+guard, j:x-left+w+guard]
    reference = np.asarray(meta["print_reference"])
    if not optical:
        return negative.print_negative(keep, reference)
    result = enlargement.print_negative(keep, reference, pitch)
    return result[y-top-i:y-top-i+h, x-left-j:x-left-j+w]


def variation(linear, pitch):
    return rms(lab(linear), pitch)


def rms(image, pitch):
    chroma = image[..., 1:].astype("f")
    residual = chroma - gaussian_filter(chroma, (25./pitch, 25./pitch, 0.))
    return float(np.sqrt(np.mean((residual**2).sum(axis=2))))


def statistics(plain, full, pitch):
    """RMS high-frequency chroma in Lab. Includes scene edges and digital noise."""
    before = lab(plain)
    change = lab(full) - before

    return dict(existing=rms(before, pitch), added=rms(change, pitch))
