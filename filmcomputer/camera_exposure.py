"""Fixed RAW input gains, shared with the iPad catalog. No scene metering."""
import ctypes as c
import math
from pathlib import Path
import struct

from PIL import Image
import rawpy


# EV relative to our pinned LibRaw linear decode. Use make, model and format,
# never the sensor alone. See README for the midtone comparisons and limits.
PROFILES = {
    '3fr/hasselblad/x2d 100c': 2.0,
    '3fr/hasselblad/x2d 100c-100c': 2.0,  # LibRaw's 3FR model suffix
    'rw2/panasonic/dc-g9': 2.5,
    'rw2/panasonic/dc-lx100m2': 2.25,
    'cr2/canon/eos 40d': 2.0,
}
_FORMATS = {key.split('/')[0] for key in PROFILES}


def profile(extension, make, model):
    return PROFILES.get('/'.join((extension, make.strip(), model.strip())).lower(), 0.0)


class _Camera(c.Structure):
    # Public libraw_iparams_t prefix for the pinned Mac build.
    _fields_ = [('guard', c.c_char * 4), ('make', c.c_char * 64), ('model', c.c_char * 64)]


def _identify(path):
    # rawpy does not expose the make and model. As in framing.camera_metadata,
    # read the header via the public LibRaw API without unpacking a second RAW.
    if rawpy.libraw_version != (0, 22, 2):
        return None
    try:
        lib = c.CDLL(str(Path(rawpy.__file__).with_name('libraw_r.dylib')))
    except OSError:
        return None
    lib.libraw_init.restype = c.c_void_p
    lib.libraw_get_iparams.restype = c.POINTER(_Camera)
    lib.libraw_get_iparams.argtypes = [c.c_void_p]
    lib.libraw_open_file.argtypes = [c.c_void_p, c.c_char_p]
    lib.libraw_close.argtypes = [c.c_void_p]
    handle = lib.libraw_init(0)
    if not handle:
        return None
    try:
        if not lib.libraw_open_file(handle, bytes(path)):
            info = lib.libraw_get_iparams(handle).contents
            return info.make.decode(errors='replace'), info.model.decode(errors='replace')
    finally:
        lib.libraw_close(handle)


def baseline(path):
    path = Path(path)
    ext = path.suffix[1:].lower()
    if ext in _FORMATS:
        model = _identify(path)
        if model is not None:
            return profile(ext, *model)
    elif ext != 'dng':
        return 0.0
    # DNG carries a signed BaselineExposure in IFD0. ExposureBiasValue is
    # the photographer's capture decision and must never be applied again.
    try:
        exif = Image.Exif()
        with path.open('rb') as fp:
            exif.load_from_fp(fp)
            if ext == 'dng':
                ev = float(exif.get(50730, 0)) if exif.get(50706) else 0.0
                # Match LibRaw's single-precision value on iPad for exact replay.
                return c.c_float(ev).value if math.isfinite(ev) and -8 <= ev <= 8 else 0.0
            make, model = str(exif.get(271, '')), str(exif.get(272, ''))
            if model.lower().startswith(make.lower() + ' '):
                model = model[len(make)+1:]
            return profile(ext, make, model)
    except (OSError, SyntaxError, TypeError, ValueError, OverflowError, ZeroDivisionError, struct.error):
        return 0.0
