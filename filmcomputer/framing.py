"""Output framing in oriented, normalized source coordinates."""
import math


def bounds(crop, width, height):
    if crop is None:
        return 0, 0, width, height
    x, y, w, h = crop
    left = min(width-1, math.floor(x*width+.5))
    top = min(height-1, math.floor(y*height+.5))
    return (left, top, min(width-left, max(1, math.floor(w*width+.5))),
            min(height-top, max(1, math.floor(h*height+.5))))


def frame(image, crop):
    if crop is None:
        return image
    x, y, w, h = bounds(crop, image.shape[1], image.shape[0])
    return image[y:y+h, x:x+w]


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
