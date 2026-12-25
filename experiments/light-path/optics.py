"""Build local Portra 400 / Endura tables and check the browser against Film Computer."""
import json
from pathlib import Path
import subprocess

import numpy as np

from filmcomputer import material, photo, spectra as sp
from filmcomputer.types import Controls


PRIORS = (0, 2)
CREDIT = (
    "Kodak Portra 400 and Portra Endura profiles adapted from Spektrafilm 0.3.3 "
    "by Andrea Volpato, © 2026 https://github.com/andreavolpato/spektrafilm/tree/v0.3.3 "
    "under CC BY-SA 4.0 https://creativecommons.org/licenses/by-sa/4.0/. "
    "Profile adaptations under the same license include endpoint fills, monotone "
    "curves, cubic coefficients and balanced filtration. CIE 1931 2° observer and "
    "daylight illuminants via Colour https://www.colour-science.org/."
)


def _mesh(prior, directions, d55):
    # The renderer's entropy solution is an exponential family. Relative to
    # one interior node the log spectrum lies in span(u, v, 1), independent
    # of the shape of the prior. Store three coefficients instead of 81.
    i, j, _, basis = sp.reconstruction(prior)
    reference = basis[(i == sp.N // 3) & (j == sp.N // 3)][0]
    basis = basis[np.lexsort((j, i))]
    coefs = np.linalg.lstsq(directions, np.log(basis / reference).T, rcond=None)[0].T
    restored = reference * np.exp(coefs @ directions.T)
    np.testing.assert_allclose(restored, basis, rtol=1e-11, atol=1e-13)
    return dict(prior=prior, reference=reference * d55, coefs=coefs)


def _layer(layer):
    knots = layer.curves[0].x
    for curve in layer.curves:
        np.testing.assert_array_equal(curve.x, knots)
    return dict(sensitivity=layer.sensitivity.T, base=layer.base, absorption=layer.dye,
                knots=knots, cubic=[curve.c for curve in layer.curves])


def parameters():
    """JSON-ready model for the generated page. Keep these local tables out of Git."""
    p = material._process('negative')
    _, d55, d50 = sp._cie()
    observer = sp.observer(d55, sp.RGB_TO_XYZ)
    uv = observer[:, :2] / observer.sum(axis=1, keepdims=True)
    directions = np.column_stack((uv, np.ones(len(uv))))
    # The calibrated lamp matrix already includes the film base and Endura
    # sensitivity. Factor those out so the demo can show incident lamp power.
    weights = p.paper.sensitivity * (10. ** -p.film.base[:, None])
    lamp = p.lamp.sum(axis=1) / weights.sum(axis=1)
    np.testing.assert_allclose(weights * lamp[:, None], p.lamp, atol=1e-14)
    data = dict(n=sp.N, uv=uv, meshes=[_mesh(k, directions, d55) for k in PRIORS],
                rec2020=photo.REC709_TO_2020, inputY=photo.REC709_Y, luma=sp.SRGB_TO_XYZ[1],
                d55=d55, d50=d50, lamp=lamp, film=_layer(p.film), paper=_layer(p.paper),
                strength=p.strength, offsets=p.offsets, view=p.view.T,
                d50View=sp.observer(d50, sp.SRGB_TO_XYZ).T, credit=CREDIT)
    return json.loads(json.dumps(data, default=lambda a: a.tolist(), allow_nan=False))


def verify():
    """Cross-check both 81-band paths on primaries, gray, sea, sky and random sRGB."""
    data = parameters()
    probes = [[0, 0, 0], [255, 255, 255], [118]*3, [53, 121, 135], [129, 188, 216],
              [173, 41, 0], [255, 0, 0], [0, 255, 0], [0, 0, 255]]
    probes.extend(np.random.default_rng(137).integers(0, 256, (256, 3)).tolist())
    bundle = json.dumps(dict(params=data, probes=probes), separators=(',', ':'))
    run = subprocess.run(['node', Path(__file__).with_name('verify.cjs')],
                         input=bundle, text=True, check=True, stdout=subprocess.PIPE)

    # Decode the byte samples just as photo._rendered does, at double precision.
    linear = photo.decode_srgb(np.array(probes, float) / 255)
    y = linear @ photo.REC709_Y
    gain = np.where(y > .18, (.18 + (y - .18)*.82/np.maximum(1-y, .14))/np.maximum(y, 1e-6), 1.)
    rgb = (linear @ photo.REC709_TO_2020.T) * gain[:, None]
    p = material._process('negative')
    _, d55, d50 = sp._cie()
    observer = sp.observer(d55, sp.RGB_TO_XYZ)
    results = json.loads(run.stdout)
    assert len(results) == len(PRIORS)
    for prior, rows in zip(PRIORS, results):
        js = {key: np.array([row[key] for row in rows]) for key in rows[0]}
        i, j, _, basis = sp.reconstruction(prior)
        mesh = np.zeros((sp.N+2, sp.N+2, len(d55)))
        mesh[i, j] = basis
        power = sp.expose(rgb, mesh) * d55
        exposure = sp.expose(rgb, sp.exposure_table(p.film.sensitivity, prior))
        dyes = material._density(exposure, p, Controls(), np.zeros(2))
        tint = 10. ** -(dyes @ p.film.dye)
        transmission = tint * 10. ** -p.film.base
        paper_x = tint @ p.lamp
        paper_d = p.paper.develop(np.log10(np.maximum(paper_x, 1e-15)))
        reflected = d50 * 10. ** -(paper_d @ p.paper.dye + p.paper.base)
        negative = 1.31 * transmission @ sp.observer(d50, sp.SRGB_TO_XYZ)
        final = material.forward(rgb, 'negative', spectrum=prior)
        target = dict(power=power, exposure=exposure, dyes=dyes, transmission=transmission,
                      paperExposure=paper_x, paperDyes=paper_d, reflected=reflected, printLinear=final,
                      negative=np.rint(photo.encode_srgb(negative)*255),
                      print=np.rint(photo.encode_srgb(final)*255))
        for key, expected in target.items():
            np.testing.assert_allclose(js[key], expected, atol=1e-10, rtol=1e-11, err_msg=key)
        seen = (js['power'] / d55) @ observer
        np.testing.assert_allclose(seen, rgb, atol=1e-11, rtol=0)
        print(f"Prior {prior}, {len(probes)} colors, max absolute error "
              f"observer {np.max(abs(seen-rgb)):.3g}, print {np.max(abs(js['printLinear']-final)):.3g}")


if __name__ == '__main__':
    verify()
