"""R10A. Put the metered RAW on R8's exposure axis, keeping both white coordinates."""
from dataclasses import replace
from functools import lru_cache

import colour
import numpy as np

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import camera, film, r3, r6, r8, r10_grain as grain_model
from research.e100 import render as r2, skylight, spectral as spec

REVISION = "ektachrome100-independent-r10a"
margin = r8.margin


def identity():
    from research.e100.r10 import identify
    return identify("a")


@lru_cache(maxsize=1)
def meter():
    """ISO 2240-inspired proxy, not an ISO speed measurement.

    Use the clear endpoint as Dmin and the A × Y visual approximation.
    Place FC's *metered mean* here. This last step is the test hypothesis.
    The RAW's own highlight protection and metering limits remain intact.
    """
    dmin = grain_model.visual(r6.slide().log_h[-1])
    lp, ls = (grain_model.at_density(dmin + v) for v in (.2, 2.))
    mid = 10.**((lp + ls) / 2)
    patch = np.full((4, 4, 3), film.GRAY)
    level = film.GRAY * np.exp2(photo.meter_ev(patch))
    shift = np.log2(mid / level * film.GRAY / film.GRAY_H)
    return dict(d_min=float(dmin), h_p=10.**lp, h_s=10.**ls, h_m=mid,
                slope=-1.8 / (lp - ls), meter_level=float(level), change_ev=float(shift))


@lru_cache(maxsize=1)
def daylight_basis():
    """Map white XYZ to coefficients of S0, S1, S2 on our actual 1 nm grid."""
    bank = colour.colorimetry.SDS_BASIS_FUNCTIONS_CIE_ILLUMINANT_D_SERIES
    basis = np.array([np.interp(spec.NM, bank[k].wavelengths, bank[k].values)
                      for k in ("S0", "S1", "S2")])
    return np.linalg.solve(basis @ spec.observer_xyz(), basis)


def daylight(neutral, matrices):
    """Recover a daylight-family spectrum without discarding the tint coordinate.

    Follow R8's interpolated matrix for the as-shot white. Keeping the
    displacement from the CIE daylight locus is a model of the light, not a
    post-development tint correction. Reject unsupported extrapolations.
    """
    kelvin, distance = camera.daylight(neutral, matrices)
    m = dict(matrices)
    if len(m) == 1:
        matrix = next(iter(m.values()))
    else:
        a = np.clip((1/kelvin - 1/5003.) / (1/2856. - 1/5003.), 0., 1.)
        matrix = a*m["A"] + (1-a)*m["D50"]
    xyz = np.linalg.solve(matrix, neutral)
    white = spec.light(xyz @ daylight_basis())
    return dict(kelvin=kelvin, distance_uv=distance,
                xy=colour.XYZ_to_xy(xyz).tolist(), spectrum=white.tolist())


def predictor(key, light):
    """Keep R4's relative sky correction, refit the material estimate to this white."""
    sensor = spec.sensor_weights(key)
    sky = skylight.calibrated(key, light["kelvin"])
    return replace(sky, material=camera.fit(sensor, light["spectrum"]))


def render(rgb, *, camera=None, light=None, view="lightbox", gate_mm=36., full_width=None,
           origin=(0, 0), grain=1., diffusion=1., seed=137, ev=0.):
    """Render direct white-balanced camera data, or the shared D55 RGB control."""
    h, w, _ = r3._shape(rgb)
    edge = max(h, w) if full_width is None else full_width
    if ((camera is None) != (light is None) or len(origin) != 2
            or not all(isinstance(i, (int, np.integer)) and i >= 0 for i in origin)
            or max(origin[0]+h, origin[1]+w) > edge or diffusion not in (0, 1)
            or not 0 <= grain <= 2 or not isinstance(seed, (int, np.integer))
            or not 0 <= seed < 2**64):
        raise ValueError("Invalid camera, scene light, crop or finish")
    pitch = spatial.pitch_um(edge, gate_mm)
    margin(edge, gate_mm)
    project = (r2.exposure_function(None, None) if camera is None
               else predictor(camera, light).predict)
    weights = r6.slide().observer(view)
    reference = meter()
    gray_h = reference["h_m"] * film.GRAY / reference["meter_level"]
    out = np.empty((h, w, 3), np.float32)
    for y, layers in r2._strips(rgb, project, pitch, diffusion):
        amounts = r8.develop(film.exposures(layers, ev, gray_h))
        if grain:
            z = grain_model.fields(amounts.shape, pitch, seed=seed,
                                   origin=(origin[0]+y, origin[1])).reshape(-1, 3)
        flat = amounts.reshape(-1, 3)
        dst = out[y:y+len(amounts)].reshape(-1, 3)
        for i in range(0, len(flat), 4096):
            part = slice(i, i+4096)
            t = grain_model.transmit(flat[part], pitch, z[part] if grain else None, grain)
            dst[part] = r2.screen(t @ weights)
    return out
