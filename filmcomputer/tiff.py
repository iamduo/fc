"""Use the same floating-point ColorSync importer as the iPad editor."""
import ctypes as C
from functools import lru_cache
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import weakref

import numpy as np


@lru_cache(maxsize=1)
def _library():
    root = Path(__file__).resolve().parents[1]
    source = root / 'native/iPad/Core/Tiff.mm'
    digest = hashlib.sha256(source.read_bytes() + source.with_name('Bridge.h').read_bytes()).hexdigest()
    directory = root / '.work/kernels'
    directory.mkdir(exist_ok=True, parents=True)
    target = directory / ('tiff-' + digest[:20] + '.dylib')
    if not target.exists():
        with tempfile.TemporaryDirectory(dir=directory) as tmp:
            build = Path(tmp) / 'tiff.dylib'
            subprocess.run(['clang++', '-std=c++17', '-O3', '-fobjc-arc', '-dynamiclib', str(source),
                            '-framework', 'Foundation', '-framework', 'ImageIO',
                            '-framework', 'CoreGraphics', '-o', str(build)], check=True)
            os.replace(build, target)
    lib = C.CDLL(str(target))
    lib.fc_tiff.argtypes = [C.c_char_p, C.c_int, C.POINTER(C.c_void_p),
                            *([C.POINTER(C.c_int)] * 4), C.POINTER(C.c_double)]
    lib.fc_tiff_free.argtypes = [C.c_void_p]
    lib.fc_tiff_free.restype = None
    return lib


def read(path):
    lib = _library()
    data, peak = C.c_void_p(), C.c_double()
    w, h, nw, nh = (C.c_int() for _ in range(4))
    status = lib.fc_tiff(os.fsencode(path), 0, data, w, h, nw, nh, peak)
    if status:
        if status == 2:
            raise ValueError('TIFF exceeds the 200 MP limit')
        if status == 3:
            raise MemoryError('Insufficient memory to decode TIFF')
        raise ValueError('Could not decode TIFF at full precision')
    # Keep ownership on the backing object so views need no full-frame copy.
    buffer = (C.c_float * (w.value * h.value * 3)).from_address(data.value)
    weakref.finalize(buffer, lib.fc_tiff_free, data)
    # ctypes exposes '<f' even on a native little-endian Mac. OpenImageIO's
    # preview scaler expects the native 'f' buffer code. Keep the same pixels.
    rgb = np.ctypeslib.as_array(buffer).view(np.float32).reshape(h.value, w.value, 3)
    return rgb, dict(profile='ColorSync to linear Rec.2020', latitude='display-limited',
                     decoder='ImageIO float TIFF', source_peak_fraction=peak.value)
