"""Output framing and geometry in oriented, normalized source coordinates."""
from dataclasses import dataclass
import math
import numpy as np


@dataclass(frozen=True)
class CropGeometry:
    rotate: int = 0        # 0, 90, 180, 270 clockwise degrees
    flip_h: bool = False   # horizontal mirror after discrete rotation
    flip_v: bool = False   # vertical mirror after discrete rotation
    angle: float = 0.0     # fine clockwise straighten in degrees [-45, 45]

    def __post_init__(self):
        if type(self.rotate) is not int or self.rotate not in (0, 90, 180, 270):
            raise ValueError('Rotation must be 0, 90, 180 or 270 degrees')
        if type(self.flip_h) is not bool or type(self.flip_v) is not bool:
            raise ValueError('Flip flags must be boolean')
        if type(self.angle) not in (int, float) or not math.isfinite(self.angle) or abs(self.angle) > 45.0001:
            raise ValueError('Straighten angle must be between -45 and +45 degrees')
        ang = float(self.angle)
        object.__setattr__(self, 'angle', 0.0 if abs(ang) < 1e-6 else round(ang, 4))

    @property
    def is_identity(self) -> bool:
        return self.rotate == 0 and not self.flip_h and not self.flip_v and abs(self.angle) < 1e-6

    @property
    def has_straighten(self) -> bool:
        return abs(self.angle) >= 1e-6

    def oriented_size(self, width: int, height: int) -> tuple[int, int]:
        if self.rotate in (90, 270):
            return height, width
        return width, height

    def as_dict(self) -> dict:
        return dict(rotate=self.rotate, flip_h=self.flip_h, flip_v=self.flip_v, angle=self.angle)

    @classmethod
    def parse(cls, data):
        if data is None:
            return None
        if isinstance(data, cls):
            return None if data.is_identity else data
        if not isinstance(data, dict):
            raise ValueError('Invalid crop geometry')
        g = cls(
            rotate=int(data.get('rotate', 0)) if type(data.get('rotate', 0)) is int else data.get('rotate'),
            flip_h=data.get('flip_h', False),
            flip_v=data.get('flip_v', False),
            angle=data.get('angle', 0.0),
        )
        return None if g.is_identity else g


def oriented_size(width: int, height: int, geometry: CropGeometry | None = None) -> tuple[int, int]:
    if geometry is None:
        return width, height
    return geometry.oriented_size(width, height)


def bounds(crop, width, height, geometry: CropGeometry | None = None):
    w1, h1 = oriented_size(width, height, geometry)
    if crop is None:
        return 0, 0, w1, h1
    x, y, w, h = crop
    left = min(w1 - 1, max(0, math.floor(x * w1 + .5)))
    top = min(h1 - 1, max(0, math.floor(y * h1 + .5)))
    return (left, top, min(w1 - left, max(1, math.floor(w * w1 + .5))),
            min(h1 - top, max(1, math.floor(h * h1 + .5))))


def _map_oriented_to_source(u, v, src_w, src_h, w1, h1, g: CropGeometry):
    if g.has_straighten:
        cx = (w1 - 1) * 0.5
        cy = (h1 - 1) * 0.5
        rad = math.radians(g.angle)
        c = math.cos(rad)
        s = math.sin(rad)
        dx = u - cx
        dy = v - cy
        u = cx + dx * c + dy * s
        v = cy - dx * s + dy * c
    if g.flip_h:
        u = (w1 - 1) - u
    if g.flip_v:
        v = (h1 - 1) - v
    if g.rotate == 90:
        return v, (src_h - 1) - u
    if g.rotate == 180:
        return (src_w - 1) - u, (src_h - 1) - v
    if g.rotate == 270:
        return (src_w - 1) - v, u
    return u, v


def source_bounds_for_region(src_w: int, src_h: int, crop, geometry: CropGeometry | None,
                             region_x: int, region_y: int, region_w: int, region_h: int) -> tuple[int, int, int, int]:
    """Tight bounding box in native full-frame source coordinates needed to sample an output region."""
    g = geometry if (geometry is not None and not geometry.is_identity) else None
    left, top, _, _ = bounds(crop, src_w, src_h, g)
    if g is None:
        return left + region_x, top + region_y, region_w, region_h
    w1, h1 = g.oriented_size(src_w, src_h)
    us = (float(left + region_x), float(left + region_x + region_w - 1))
    vs = (float(top + region_y), float(top + region_y + region_h - 1))
    xs, ys = [], []
    for u in us:
        for v in vs:
            sx, sy = _map_oriented_to_source(u, v, src_w, src_h, w1, h1, g)
            xs.append(sx)
            ys.append(sy)
    pad = 3 if g.has_straighten else 0
    x0 = max(0, min(src_w - 1, math.floor(min(xs)) - pad))
    y0 = max(0, min(src_h - 1, math.floor(min(ys)) - pad))
    x1 = max(x0, min(src_w - 1, math.ceil(max(xs)) + pad))
    y1 = max(y0, min(src_h - 1, math.ceil(max(ys)) + pad))
    return x0, y0, x1 - x0 + 1, y1 - y0 + 1


def _catmull_weights(t: np.ndarray):
    t2 = t * t
    t3 = t2 * t
    w0 = (-0.5 * t + t2 - 0.5 * t3).astype(np.float32)
    w1 = (1.0 - 2.5 * t2 + 1.5 * t3).astype(np.float32)
    w2 = (0.5 * t + 2.0 * t2 - 1.5 * t3).astype(np.float32)
    w3 = (-0.5 * t2 + 0.5 * t3).astype(np.float32)
    return w0, w1, w2, w3


def transform_region(tile: np.ndarray, tile_origin_x: int, tile_origin_y: int,
                     src_w: int, src_h: int, crop, geometry: CropGeometry | None,
                     region_x: int, region_y: int, region_w: int, region_h: int) -> np.ndarray:
    """Sample an output region (region_x/y/w/h) of the framed+transformed image from a developed source tile."""
    g = geometry if (geometry is not None and not geometry.is_identity) else None
    left, top, _, _ = bounds(crop, src_w, src_h, g)
    if g is None:
        lx = left + region_x - tile_origin_x
        ly = top + region_y - tile_origin_y
        return tile[ly:ly + region_h, lx:lx + region_w]

    w1, h1 = g.oriented_size(src_w, src_h)
    tile_h, tile_w = tile.shape[:2]

    if not g.has_straighten:
        # Exact lossless discrete pixel permutation
        u = np.arange(left + region_x, left + region_x + region_w, dtype=np.int64)[None, :]
        v = np.arange(top + region_y, top + region_y + region_h, dtype=np.int64)[:, None]
        if g.flip_h:
            u = (w1 - 1) - u
        if g.flip_v:
            v = (h1 - 1) - v
        if g.rotate == 90:
            sx = np.broadcast_to(v, (region_h, region_w))
            sy = np.broadcast_to((src_h - 1) - u, (region_h, region_w))
        elif g.rotate == 180:
            sx = np.broadcast_to((src_w - 1) - u, (region_h, region_w))
            sy = np.broadcast_to((src_h - 1) - v, (region_h, region_w))
        elif g.rotate == 270:
            sx = np.broadcast_to((src_w - 1) - v, (region_h, region_w))
            sy = np.broadcast_to(u, (region_h, region_w))
        else:
            sx = np.broadcast_to(u, (region_h, region_w))
            sy = np.broadcast_to(v, (region_h, region_w))
        tx = np.clip(sx - tile_origin_x, 0, tile_w - 1)
        ty = np.clip(sy - tile_origin_y, 0, tile_h - 1)
        return np.ascontiguousarray(tile[ty, tx])

    # Process in row chunks to bound peak memory on 100 MP images
    out = np.empty((region_h, region_w, tile.shape[2]), dtype=np.float32)
    cx = (w1 - 1) * 0.5
    cy = (h1 - 1) * 0.5
    rad = math.radians(g.angle)
    cos_a = math.cos(rad)
    sin_a = math.sin(rad)
    dx_row = (np.arange(left + region_x, left + region_x + region_w, dtype=np.float64) - cx)[None, :]
    chunk_rows = max(16, min(region_h, (1 << 20) // max(1, region_w)))

    for y_start in range(0, region_h, chunk_rows):
        y_end = min(region_h, y_start + chunk_rows)
        dy_col = (np.arange(top + region_y + y_start, top + region_y + y_end, dtype=np.float64) - cy)[:, None]
        u = cx + dx_row * cos_a + dy_col * sin_a
        v = cy - dx_row * sin_a + dy_col * cos_a
        if g.flip_h:
            u = (w1 - 1) - u
        if g.flip_v:
            v = (h1 - 1) - v
        if g.rotate == 90:
            sx, sy = v, (src_h - 1) - u
        elif g.rotate == 180:
            sx, sy = (src_w - 1) - u, (src_h - 1) - v
        elif g.rotate == 270:
            sx, sy = (src_w - 1) - v, u
        else:
            sx, sy = u, v

        lx = sx - tile_origin_x
        ly = sy - tile_origin_y
        ix = np.floor(lx).astype(np.int64)
        iy = np.floor(ly).astype(np.int64)
        wx = _catmull_weights(lx - ix)
        wy = _catmull_weights(ly - iy)

        xs = [np.clip(ix + k - 1, 0, tile_w - 1) for k in range(4)]
        ys = [np.clip(iy + k - 1, 0, tile_h - 1) for k in range(4)]
        acc = np.zeros((y_end - y_start, region_w, tile.shape[2]), dtype=np.float32)
        for ky in range(4):
            wy_k = wy[ky][..., None]
            row_acc = np.zeros_like(acc)
            py = ys[ky]
            for kx in range(4):
                row_acc += tile[py, xs[kx]] * wx[kx][..., None]
            acc += row_acc * wy_k
        np.maximum(acc, 0.0, out=acc)
        out[y_start:y_end] = acc
    return out


def frame(image, crop, geometry: CropGeometry | None = None):
    g = geometry if (geometry is not None and not geometry.is_identity) else None
    if crop is None and g is None:
        return image
    src_h, src_w = image.shape[:2]
    if g is None:
        x, y, w, h = bounds(crop, src_w, src_h)
        return image[y:y + h, x:x + w]
    if not g.has_straighten:
        # Fast exact discrete path using NumPy views
        arr = image
        if g.rotate == 90:
            arr = np.rot90(arr, k=-1)
        elif g.rotate == 180:
            arr = np.rot90(arr, k=2)
        elif g.rotate == 270:
            arr = np.rot90(arr, k=1)
        if g.flip_h:
            arr = arr[:, ::-1]
        if g.flip_v:
            arr = arr[::-1, :]
        if crop is not None:
            x, y, w, h = bounds(crop, src_w, src_h, g)
            arr = arr[y:y + h, x:x + w]
        return np.ascontiguousarray(arr)
    _, _, out_w, out_h = bounds(crop, src_w, src_h, g)
    return transform_region(image, 0, 0, src_w, src_h, crop, g, 0, 0, out_w, out_h)


def camera_metadata(path):
    """Read both LibRaw insets on demand. rawpy.sizes only exposes inset zero."""
    import ctypes as c
    from pathlib import Path
    import rawpy

    # Match the public libraw_data_t prefix for the pinned Mac wheel only.
    # No unpack, demosaic or access to rawpy's private Python object layout.
    if rawpy.libraw_version != (0, 22, 2):
        return None

    class Header(c.Structure):
        _fields_ = [('image', c.c_void_p), ('dimensions', c.c_ushort*8),
                    ('pitch', c.c_uint), ('pixel_aspect', c.c_double),
                    ('flip', c.c_int), ('mask', c.c_int*32),
                    ('aspect', c.c_ushort), ('insets', c.c_ushort*8)]

    try:
        lib = c.CDLL(str(Path(rawpy.__file__).with_name('libraw_r.dylib')))
    except OSError:
        return None
    lib.libraw_init.restype = c.POINTER(Header)
    handle = lib.libraw_init(0)
    if not handle:
        return None
    try:
        if lib.libraw_open_file(handle, bytes(path)):
            return None
        s = handle.contents
        return [*s.dimensions[2:6], s.flip, s.aspect, *s.insets]
    finally:
        lib.libraw_close(handle)
