"""Versioned RAW input profiles, shared with the iPad catalog. No scene metering."""
import ctypes as c
import math
from pathlib import Path
import struct

from PIL import Image
import rawpy

from . import camera_profile

CURRENT_VERSION = 2


def validate_version(version):
    if type(version) is not int or version not in (1, CURRENT_VERSION):
        raise ValueError('Unsupported RAW profile version')


# EV relative to our pinned LibRaw linear decode. Use make, model and format,
# never the sensor alone. Keep the X2D's original gain for version 1 replay.
PROFILES = {
    '3fr/hasselblad/x2d 100c': 2.0,
    '3fr/hasselblad/x2d 100c-100c': 2.0,  # LibRaw's 3FR model suffix
    'rw2/panasonic/dc-g9': 2.5,
    'rw2/panasonic/dc-lx100m2': 2.25,
    'cr2/canon/eos 40d': 2.0,
    # Galaxy S24 Ultra Camera2 DNGs report postRawSensitivityBoostRange=[100, 100]
    # (BaselineExposure = 0) while sitting ~1.75 EV dark under LibRaw highlight=2.
    'dng/samsung/sm-s928b': 1.75,
    'dng/samsung/sm-s928n': 1.75,
    'dng/samsung/sm-s928u': 1.75,
    'dng/samsung/sm-s928u1': 1.75,
    'dng/samsung/sm-s928w': 1.75,
    'dng/samsung/sm-s9280': 1.75,
    'dng/samsung/sm-s928q': 1.75,
}
_NON_DNG_FORMATS = {key.split('/')[0] for key in PROFILES if not key.startswith('dng/')}


def _profile(extension, make, model, version):
    if camera_profile.matches(extension, make, model, version):
        return 0.0, True
    key = '/'.join((extension, make.strip(), model.strip())).lower()
    return PROFILES.get(key, 0.0), False


def profile(extension, make, model, version=CURRENT_VERSION):
    """Fixed EV alone. A tone curve contributes no flat EV gain."""
    validate_version(version)
    return _profile(extension, make, model, version)[0]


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


def resolve(path, version=CURRENT_VERSION):
    """Return (fixed EV, use X2D tone curve). A curve replaces the fixed gain."""
    validate_version(version)
    path = Path(path)
    ext = path.suffix[1:].lower()
    if ext in _NON_DNG_FORMATS:
        model = _identify(path)
        if model is not None:
            return _profile(ext, *model, version)
    elif ext != 'dng':
        return 0.0, False
    # DNG carries a signed BaselineExposure in IFD0. ExposureBiasValue is
    # the photographer's capture decision and must never be applied again.
    try:
        exif = Image.Exif()
        with path.open('rb') as fp:
            exif.load_from_fp(fp)
            make, model = str(exif.get(271, '')), str(exif.get(272, ''))
            if model.lower().startswith(make.lower() + ' '):
                model = model[len(make)+1:]
            if ext == 'dng':
                ev = float(exif.get(50730, 0)) if exif.get(50706) else 0.0
                # Match LibRaw's single-precision value on iPad for exact replay.
                dng_ev = c.c_float(ev).value if math.isfinite(ev) and -8 <= ev <= 8 else 0.0
                prof_ev = _profile(ext, make, model, version)[0]
                total = prof_ev + dng_ev
                return (total if math.isfinite(total) and -8 <= total <= 8 else 0.0), False
            return _profile(ext, make, model, version)
    except (OSError, SyntaxError, TypeError, ValueError, OverflowError, ZeroDivisionError, struct.error):
        return 0.0, False


def baseline(path, version=CURRENT_VERSION):
    return resolve(path, version)[0]
