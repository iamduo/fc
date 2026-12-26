"""Fixed X2D 3FR input curve for RAW profile v2. See README for calibration limits."""
import numpy as np


# Fit to embedded preview midtones through the existing Neutral display
# shoulder. The gain approaches unity at black and stays bounded at white.
# Keep these coefficients immutable for recipe replay. iPad uses this table.
CURVE = (5.84484541, 0.04684022)
CAMERA_CURVES = {
    '3fr/hasselblad/x2d 100c': CURVE,
    '3fr/hasselblad/x2d 100c-100c': CURVE,
}


def matches(extension, make, model, version):
    key = '/'.join(part.strip().casefold() for part in (extension, make, model))
    return version == 2 and key in CAMERA_CURVES


def apply_inplace(rgb):
    """Map native Rec.2020 luminance, retaining channel ratios and float headroom."""
    amount, pivot = map(np.float32, CURVE)
    # No second full-size float raster for a medium-format negative.
    for row in range(0, len(rgb), 64):
        band = rgb[row:row + 64]
        y = band[..., 0] * np.float32(.2627)
        y += band[..., 1] * np.float32(.678)
        y += band[..., 2] * np.float32(.0593)
        gain = 1 + amount * y / (pivot + y)
        band *= gain[..., None]
