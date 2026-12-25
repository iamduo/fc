"""Independent E100 numerical audits. Outputs contain no photograph information."""
import argparse
import hashlib
import io
import json
from pathlib import Path

import colour
import numpy as np
from scipy.optimize import brentq
from scipy.signal import fftconvolve

from research import camera_fidelity as sensors, e100_independent as r1, e100_spatial as spatial
from research.e100 import camera, detail, film, grain, spectral as spec

OTHER_TABLES = {
    "5294_grain.csv": "bc8ae55f066a67ebcd63946e89529e859bb2ccd13b79e7aa85c6b6c58e0f9a06",
    "w80.csv": "e2d728ff8d72a213dae32b1a9e6d55d149ab295d12510ffdbbf9f55c74e77f7f",
}


def diagnostic(name):
    data = (spec.charts.PATH.parent / name).read_bytes()
    if hashlib.sha256(data).hexdigest() != OTHER_TABLES[name]:
        raise ValueError(f"Unexpected diagnostic {name}")
    return np.loadtxt(io.BytesIO(data), delimiter=",", skiprows=1)


def error(values):
    return {"rmse": float(np.mean(values**2)**.5), "max": float(abs(values).max())}


def steps():
    """Read both slides at the same nominal log H, using each one's own instrument."""
    records = spec.table("e100_status_a.csv")
    log_h = np.repeat(records[:, :1], 3, axis=1)
    h = 10.**log_h
    targets = records[:, 1:]
    old = r1.slide()
    shift = old.anchor - np.log10(film.GRAY_H)
    original = -np.log10(old.transmit(old.develop(log_h + shift), r1.status_weights()))
    old_direct = -np.log10(old.transmit(old.develop(log_h), r1.status_weights()))
    slide = film.slide()
    measured = slide.measure(slide.develop(h))
    # Keep every third step and the final boundary. Do not evaluate on fitted steps.
    retained = np.arange(len(records)) % 3 == 0
    retained[-1] = True
    fit = film.solve_steps(targets[retained], slide.basis, spec.status_a())
    reduced = film.Transparency(records[retained, 0], fit, slide.basis)
    estimate = reduced.measure(reduced.develop(h[~retained]))
    return dict(count=len(records), r1_shift_ev=(shift/np.log10(2.)).tolist(),
                r1_nominal=error(original-targets), r1_unshifted=error(old_direct-targets),
                r2=error(measured-targets), omitted=int((~retained).sum()),
                interpolated=error(estimate-targets[~retained]))


def tone_scale():
    s = film.slide()
    ev = np.arange(-7., 6.)
    h = film.GRAY_H * np.exp2(ev[:, None]) * np.ones((1, 3))
    values = s.view(h) @ spec.sp.SRGB_TO_XYZ[1]
    neutral = s.transmittance(np.ones(3)) @ s.observer("lightbox")
    return dict(ev=ev.tolist(), luminance=values.tolist(), normalized_dyes_rgb=neutral.tolist(),
                clear_y=float(s.transmittance(s.amounts[-1]) @ grain.visual()),
                darkest_y=float(s.transmittance(s.amounts[0]) @ grain.visual()))


def frequency(kernels, pitch):
    """Fourier response at all tabulated frequencies below Nyquist, 0° through 45°."""
    kernels = np.array(kernels)
    chart = spatial.chart()
    refs = chart[chart[:, 0] <= 500 / pitch]
    r = (kernels.shape[1] - 1) // 2
    angle = np.linspace(0, np.pi / 4, 37)
    x = np.arange(-r, r+1) * (2*np.pi*pitch/1000)
    phase = refs[None, :, 0, None] * x
    c = np.cos(phase * np.cos(angle)[:, None, None])
    s = np.cos(phase * np.sin(angle)[:, None, None])
    values = np.einsum("afi,cij,afj->afc", c, kernels, s, optimize=True)
    residual = values - refs[None, :, 1:]
    return dict(frequencies=len(refs), angles=len(angle), rmse_by_layer=np.sqrt(
        np.mean(residual**2, axis=(0, 1))).tolist(),
        worst_error=float(abs(residual).max()), max_rotation_change=float(np.ptp(values, axis=0).max()))


def granularity(pitch, density, edge=1024, *, model=grain, slide=None, lamp="D50"):
    """Use either the D50 display or a separate illuminant A visual instrument."""
    if slide is None:
        slide = film.slide()
    visual = spec.lamp(lamp) * spec.observer_xyz()[:, 1]

    def level(x):
        return slide.develop(np.full(3, 10.**x))

    def residual(x):
        return -np.log10(slide.transmittance(level(x)) @ visual) - density

    amount = level(brentq(residual, slide.log_h[0], slide.log_h[-1]))
    fields = grain.fields((edge, edge), pitch).reshape(-1, 3)
    weights = np.column_stack((visual, slide.observer("lightbox")))
    expected = slide.transmittance(amount) @ weights
    values = np.empty((len(fields), 4))
    for i in range(0, len(fields), 4096):
        block = fields[i:i+4096]
        a = np.broadcast_to(amount, block.shape)
        values[i:i+len(block)] = model.transmit(a, pitch, block) @ weights
    smooth = fftconvolve(values[:, 0].reshape(edge, edge), spatial._aperture(pitch), mode="valid")
    return dict(rms=float(1000 * np.log10(smooth).std()),
                relative_mean_error=(values.mean(0)/expected - 1.).tolist())


def other_stock():
    """Density-normalized trend check for the related 5294/7294 coating."""
    data = diagnostic("5294_grain.csv")
    densities = np.arange(2, 23, 2) / 10
    ratios = []
    for i in range(3):
        pairs = data[data[:, 0] == i, 2:]
        pairs = pairs[pairs[:, 0].argsort()]
        values = np.interp(densities, *pairs.T)
        ratios.append(values / values[4])
    fits = {str(power): error(np.log(np.array(ratios)/densities**power)) for power in (0, .5, 1)}
    return dict(samples=len(data), densities=densities.tolist(), relative=np.array(ratios).tolist(),
                log_errors=fits)


def tungsten():
    """E-4000 p.1 starting points for 3200 K and 3400 K.

    Check the film alone, at fixed incident photopic exposure. Keep the
    transmission loss of the filter. A normalized filtered lamp would erase it.
    """
    filters = diagnostic("w80.csv")
    if not np.array_equal(filters[:, 0], spec.NM):
        raise ValueError("Different filter and film sampling")
    results = {}
    for i, label, temperature, ei in [(1, "80A", 3200, 25), (2, "80B", 3400, 32)]:
        lamp = spec.light(colour.sd_blackbody(temperature, spec.GRID).values)
        base = lamp @ spec.film_weights()
        filtered = (lamp * 10.**(-filters[:, i])) @ spec.film_weights()
        result = np.log2(filtered * 100 / ei)
        results[label] = dict(kelvin=temperature, reference_ei=ei,
                              geometric_mean_ei=float(100 * np.prod(filtered)**(1/3)),
                              unfiltered_span=float(np.ptp(np.log2(base))),
                              corrected_span=float(np.ptp(result)), residual_ev=result.tolist())
    return results


def jacobian(cam):
    """Probe for color folds and same-channel reversal inside the fitted hull."""
    sensor = spec.sensor_weights(cam)
    axis = np.linspace(-3, 3, 101)
    grid = np.stack(np.meshgrid(axis, axis), axis=-1).reshape(-1, 2)
    minima = []
    for light in sensors.LIGHTS + sensors.EXTRA:
        fitted = camera.fit(sensor, spec.lamp(light))
        uv = grid[(grid @ fitted.boundary.T).max(axis=1) < 1.]
        def evaluate(points):
            return camera.terms(points, fitted.centers) @ fitted.coefficients
        base = evaluate(uv)
        x, y = [(evaluate(uv + step*1.e-4) - base) * 1.e4 for step in np.eye(2)]
        det = (x[:, 0]-x[:, 1])*(y[:, 2]-y[:, 1]) - (x[:, 2]-x[:, 1])*(y[:, 0]-y[:, 1])
        diagonal = np.column_stack([x[:, 0], 1 - x[:, 1] - y[:, 1], y[:, 2]])
        minima.append((det.min(), diagonal.min()))
    return dict(lights=len(minima), minimum_chroma_determinant=float(min(x for x, y in minima)),
                minimum_same_channel_slope=float(min(y for x, y in minima)))


def measured_check():
    from research.e100 import optics, r3

    slide = optics.slide()
    chart = spec.table("e100_status_a.csv")
    steps = slide.measure(slide.amounts)
    keep = np.arange(len(chart)) % 3 == 0
    keep[-1] = True
    instrument = spec.status_a() * (10.**-slide.fixed)[:, None]
    amount = film.solve_steps(chart[keep, 1:], slide.basis, instrument)
    reduced = optics.Slide(chart[keep, 0], amount, slide.basis, slide.fixed)
    h = 10.**np.repeat(chart[~keep, :1], 3, axis=1)
    omitted = reduced.measure(reduced.develop(h)) - chart[~keep, 1:]
    level = slide.view(np.full(3, film.GRAY_H)) @ spec.sp.SRGB_TO_XYZ[1]
    result = dict(steps=error(steps-chart[:, 1:]), interpolated=error(omitted),
                  lightbox_gray_y=float(level),
                  clear_y=float(slide.transmittance(slide.amounts[-1]) @ grain.visual()))
    for width in [11664, 6016]:
        pitch = spatial.pitch_um(width)
        result[str(width)] = {str(d): granularity(pitch, d, model=r3, slide=slide) for d in (.2, 1., 2.)}
        result[str(width)]["visual_a"] = granularity(pitch, 1., model=r3, slide=slide, lamp="A")
    return result


def run():
    outputs = dict(steps=steps(), tone=tone_scale(), measured=measured_check(),
                   filters=tungsten(), other_grain=other_stock(),
                   jacobian={cam: jacobian(cam) for cam in sensors.CAMERAS})
    for width in [11664, 6016]:
        pitch = spatial.pitch_um(width)
        old = [np.outer(k, k) for k in spatial.kernels(pitch)]
        outputs[str(width)] = dict(r1=frequency(old, pitch), r2=frequency(detail.kernels(pitch), pitch),
                                   grain={str(d): granularity(pitch, d) for d in (.2, 1., 2.)})
    return outputs


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path(".work/e100-film-check.json"))
    args = parser.parse_args()
    report = run()
    args.out.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print("Wrote", args.out)
