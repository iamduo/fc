"""Read camera-linear Bayer evidence without demosaicing, white balance or a display transform."""
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import rawpy
import tifffile


@dataclass(frozen=True)
class RawEvidence:
    camera: str
    rgb: np.ndarray
    clipped: np.ndarray
    floor: np.ndarray
    block: int
    neutral: np.ndarray
    matrices: tuple[tuple[str, np.ndarray], ...]

    @property
    def illuminant(self):
        return self.matrices[0][0]

    @property
    def matrix(self):
        """Embedded XYZ-to-camera ColorMatrix. Its illuminant need not match this scene."""
        return self.matrices[0][1]


def _rationals(tags, code, count):
    pairs = np.asarray(tags.get(code, ()), dtype=float)
    if (pairs.size != 2 * count or not np.all(np.isfinite(pairs))
            or np.any(pairs.ravel()[1::2] == 0)):
        raise ValueError(f"Missing or invalid rational values in camera tag {code}")
    a, b = pairs.reshape(count, 2).T
    return a / b


def _metadata(tags):
    names = tuple(str(tags.get(i, "")).strip().upper() for i in (271, 272))
    cameras = {("HASSELBLAD", "X2D 100C"): "x2d", ("LEICA CAMERA AG", "LEICA Q (TYP 116)"): "q1"}
    if names not in cameras:
        raise ValueError("Expected a Hasselblad X2D 100C or Leica Q (Typ 116)")
    camera = cameras[names]
    neutral = _rationals(tags, 50728, 3)
    if np.any(neutral <= 0):
        raise ValueError("Invalid AsShotNeutral")
    # The Q1 has two calibrations. Select by the illuminant tag, not the matrix index.
    # The native X2D 3FR can omit the lamp tag. Do not infer it from white balance.
    lamps = {0: "unknown", 17: "A", 20: "D55", 21: "D65", 22: "D75", 23: "D50"}
    matrices = []
    for i in range(2):
        if 50721 + i in tags:
            matrix = _rationals(tags, 50721 + i, 9).reshape(3, 3)
            if np.linalg.matrix_rank(matrix) != 3:
                raise ValueError("Singular ColorMatrix")
            code = tags.get(50778 + i, 0)
            matrices.append((lamps.get(code, f"EXIF-{code}"), matrix))
    if not matrices:
        raise ValueError("Missing ColorMatrix")
    if camera == "q1":
        matrices.sort(key=lambda item: item[0] != "D50")
        if matrices[0][0] != "D50":
            raise ValueError("Missing Leica Q D50 calibration")
    return camera, neutral / neutral[1], tuple(matrices)


def _blocks(mosaic, cfa, colors, black, white, block):
    if not isinstance(block, int) or block < 2 or block % 2 or block > min(mosaic.shape):
        raise ValueError("Block width must be an even number of photosites fitting the mosaic")
    if cfa.shape != (2, 2) or sorted(colors[i] for i in cfa.flat) != sorted("RGBG"):
        raise ValueError("Expected an RGB Bayer pattern")
    h, w = (n // block for n in mosaic.shape)
    clipped = np.zeros((h, w), dtype=bool)
    floor = np.zeros_like(clipped)
    rgb = np.zeros((h, w, 3), dtype=np.float32)
    for (y, x), idx in np.ndenumerate(cfa):
        low, high = black[idx], white[idx]
        if not high > low:
            raise ValueError("Invalid camera black or white level")
        # Strided views of each CFA phase avoid a full-resolution float image.
        phase = mosaic[y:h * block:2, x:w * block:2].reshape(h, block // 2, w, block // 2)
        clipped |= phase.max(axis=(1, 3)) >= high
        floor |= phase.min(axis=(1, 3)) <= low
        channel = "RGB".index(colors[idx])
        level = (phase.mean(axis=(1, 3)) - low) / (high - low)
        rgb[..., channel] += level * (0.5 if channel == 1 else 1.0)
    return rgb, clipped, floor


def read_raw(path, block=16):
    """Average complete square blocks in visible sensor order, leaving signed noise intact.

    Each mask marks blocks with at least one site at or beyond the respective limit.
    The neutral is green-normalized metadata only. The first matrix is the selected one.
    """
    path = Path(path)
    with tifffile.TiffFile(path) as file:
        tags = file.pages[0].tags
        codes = (271, 272, 50721, 50722, 50728, 50778, 50779)
        camera, neutral, matrices = _metadata({k: tags[k].value for k in codes if k in tags})
    if path.suffix.lower() != {"x2d": ".3fr", "q1": ".dng"}[camera]:
        raise ValueError("Expected a native X2D .3FR or Leica Q .DNG")
    with rawpy.imread(str(path)) as raw:
        if raw.raw_pattern is None or raw.raw_pattern.shape != (2, 2):
            raise ValueError("Expected a Bayer mosaic")
        top, left = raw.sizes.top_margin, raw.sizes.left_margin
        cfa = np.array([[raw.raw_color(top + y, left + x) for x in range(2)] for y in range(2)])
        white = raw.camera_white_level_per_channel or [raw.white_level] * 4
        rgb, clipped, floor = _blocks(raw.raw_image_visible, cfa, raw.color_desc.decode("ascii"),
                                      raw.black_level_per_channel, white, block)
    return RawEvidence(camera, rgb, clipped, floor, block, neutral, matrices)
