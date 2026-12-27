"""Optional controls for the exposure experiment. Only this module needs Spektrafilm."""
import os
from pathlib import Path
import sys

import numpy as np


def baselines(stock):
    from filmcomputer import material, spectra
    root = Path(os.environ["FC_DATA"]) / "spektrafilm-0.3.3/src"
    sys.path.insert(0, str(root))
    try:
        import spektrafilm as sf
        if not Path(sf.__file__).resolve().is_relative_to(root.resolve()):
            raise ValueError("Expected the local Spektrafilm 0.3.3 installation")
    finally:
        sys.path.pop(0)
    key = {"e100": "reversal", "portra400": "negative"}[stock]
    p = sf.init_params(material._PROFILES[key][0], "kodak_portra_endura")
    p.io.input_color_space = "ITU-R BT.2020"
    p.io.input_cctf_decoding = False
    p.io.scan_film = key == "reversal"
    p.settings.neutral_print_filters_from_database = False
    stage = sf.Simulator(sf.digest_params(p))._pipeline._filming_stage
    table = material._table(key, 0)

    def compare(rgb):
        # Only the exposure functions. Anchor each layer on flat D55 gray once.
        frame = np.vstack(([.18, .18, .18], rgb))
        a = stage._rgb_to_film_raw(frame[None], color_space=p.io.input_color_space,
                                   apply_cctf_decoding=False)[0]
        b = spectra.expose(frame, table)
        return {"sf-0.3.3": .18 * a[1:] / a[0], "fc-current": .18 * b[1:] / b[0]}
    return compare
