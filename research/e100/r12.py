"""Independent E100 R12. Preserve the R11 coating, limit reliance on as-shot tint.

We have a temperature on the CIE daylight locus and a two-coordinate white
from the camera calibration. Neither identifies the actual spectrum. The
midpoint in power is equidistant from the two unit-luminance hypotheses,
including after linear integration through any layer or reflectance.
"""
import hashlib
from pathlib import Path

import colour

from research.e100 import r10a, r11, spectral as spec

REVISION = "ektachrome100-independent-r12"
chemistry = r11.chemistry
meter = r11.meter
margin = r11.margin
develop = r11.develop
predictor = r11.predictor
render = r11.render


def identity():
    parent = r11.identity()
    digest = hashlib.sha256(bytes.fromhex(parent["renderer_sha256"]))
    digest.update(Path(__file__).read_bytes())
    return dict(revision=REVISION, profiles=parent["profiles"], renderer_sha256=digest.hexdigest())


def midpoint(temperature, reported):
    """Fixed equal weight. No per-photo decisions or fitting to measured targets."""
    return (spec.lamp(float(temperature)) + spec.light(reported)) * .5


def daylight(neutral, matrices):
    light = r10a.daylight(neutral, matrices)
    spectrum = midpoint(light["kelvin"], light["spectrum"])
    xyz = spectrum @ spec.observer_xyz()
    return dict(kelvin=light["kelvin"], distance_uv=light["distance_uv"],
                source="daylight_midpoint", as_shot_xy=light["xy"],
                xy=colour.XYZ_to_xy(xyz).tolist(), spectrum=spectrum.tolist())
