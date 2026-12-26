"""Monte Carlo check of the two R8 red-return footprints, independent of photos.

A numerical cross-check under the same coating assumptions. Step through the
emulsion, carrying the position with each direction and following refraction
in both directions. Never sample the renderer's kernels or conditional law.
"""
from __future__ import annotations

import json

import numpy as np

from . import chemistry as chem, coupled, detail, halation as base, transport


def critical_fractions():
    """Show what the same fitted sharpness leaves undetermined.

    Let t run from entry (0) to exit (1). A deflection moves the ray over
    a remaining distance z(1-t). For normalized scattering power profiles
    2(1-t), 1, and 2t, the mean of (1-t)² is 1/2, 1/3, and 1/6. Rescale
    each to give the *same* two Gaussian exit spreads. The slope variance
    and probability of reaching total internal reflection still change.
    These examples never select or modify a renderer parameter.
    """
    core, skirt, share = detail.fit()[0, :3]
    target = (np.array([core, skirt])/transport.DEPTH)**2
    pupil = (4*transport.F_NUMBER*base.INDEX)**-2
    critical_squared = 1. / (base.INDEX**2 - 1.)
    fractions = {}
    for key, lever in (("early", .5), ("uniform", 1./3), ("late", 1./6)):
        variance = target/lever + pupil
        # Squared radius of two independent equal-variance Gaussian slopes.
        tail = np.exp(-critical_squared/(2*variance))
        fractions[key] = float(tail @ [share, 1.-share])
    return fractions


def sample(rng, count, steps):
    """Yield (path, radial distance, weight, total reflection mask) for 3200 K red."""
    core, skirt, share = detail.fit()[0, :3]
    sigma = np.where(rng.random(count) < share, core, skirt)
    z = transport.DEPTH
    dz = z/steps
    kick = sigma*np.sqrt(3. / steps) / z
    slope = np.zeros((2, count))
    pos = np.zeros_like(slope)
    for _ in range(steps):
        change = rng.normal(size=slope.shape)*kick
        pos += dz*(slope + .5*change)
        slope += change
    slope += rng.normal(size=slope.shape) / (4 * transport.F_NUMBER * base.INDEX)

    # Importance sample wavelengths before selecting a path. Use the same
    # wavelength for both plate legs, retaining their spectral dependence.
    law = chem.lamp("T3200") * chem.film().sensitivity[:, 0]
    ix = rng.choice(len(law), size=count, p=law/law.sum())
    layer, below, support = (v[ix, 0] for v in base.media())
    sec = np.sqrt(1. + np.sum(slope**2, axis=0))
    reflect = base.fresnel(1./sec)
    record = base.capture(layer, below, sec)
    for k in range(1, 5):
        # Fresnel reflection reverses the normal component only.
        span = 2*k*base.BASE
        hit = pos + span*slope
        survival = support**(2*k*sec) * 10.**(-.25*(span*sec - 2*base.BASE)/1000.)
        yield 0, np.hypot(*hit), record * survival * reflect**k * .12**(k-1), reflect == 1.

    # Transmit through the support-air interface, then scatter independently
    # from an ideal diffuse pressure plate and refract back into the base.
    passed = reflect < 1.
    air_sin = slope[:, passed] * base.INDEX / sec[passed]
    air_cos = np.sqrt(1. - np.sum(air_sin**2, axis=0))
    hit = pos[:, passed] + base.BASE*slope[:, passed] + transport.AIR_GAP*air_sin/air_cos
    sine = np.sqrt(rng.random(hit.shape[1]))
    phi = 2*np.pi*rng.random(hit.shape[1])
    direction = np.stack((np.cos(phi), np.sin(phi)))
    hit += direction * (transport.AIR_GAP*sine / np.sqrt(1. - sine**2))
    inside = sine/base.INDEX
    cosine = np.sqrt(1. - inside**2)
    hit += direction * (base.BASE*inside/cosine)
    plate = base.PLATE * (1.-reflect[passed]) * (1.-base.fresnel(cosine))
    plate *= support[passed]**(sec[passed]+1./cosine)
    yield 1, np.hypot(*hit), plate * base.capture(layer[passed], below[passed], 1./cosine), None


def check(count=2**20, steps=64, seed=800):
    """Compare conditional RMS radii and mass lost outside the numerical support."""
    if count < 1 or steps < 1:
        raise ValueError("Use positive ray and step counts")
    rng = np.random.default_rng(seed)
    moments = np.zeros((2, 3))
    critical = np.zeros(3)
    block = 16384
    for start in range(0, count, block):
        for path, r, weight, tir in sample(rng, min(block, count-start), steps):
            keep = r < transport.EXTENT
            moments[path] += [weight.sum(), weight[keep].sum(), weight[keep] @ r[keep]**2]
            if tir is not None:
                # Four specular orders share each initial direction. Count
                # each direction once, retaining all four return energies.
                selected = tir & keep
                critical += [tir.sum()/4, weight[selected].sum(), weight[selected] @ r[selected]**2]
    total, kept, second = moments.T
    if np.any(kept <= 0.):
        raise ValueError("Insufficient samples on one of the two return paths")
    report = dict(rays=count, steps=steps, seed=seed, rms_um=np.sqrt(second/kept).tolist(),
                  tail_fraction=(1.-kept/total).tolist())
    report["total_internal_reflection"] = dict(
        angle_degrees=float(np.degrees(np.arcsin(1./base.INDEX))),
        incident_fraction=float(critical[0]/count),
        boundary_weight_fraction=float(critical[1]/kept[0]),
        boundary_second_moment_fraction=float(critical[2]/second[0]))
    report["same_spread_incident_fractions"] = critical_fractions()
    pitch = 10.
    for key, module in (("r7", transport), ("r8", coupled)):
        k = module.kernels(pitch)[[0, 3]]
        coord = pitch * (np.arange(k.shape[1])-k.shape[1]//2)
        r2 = coord[:, None]**2 + coord**2
        report[key+"_rms_um"] = np.sqrt((r2*k).sum((1, 2))).tolist()
    return report


if __name__ == "__main__":
    print(json.dumps(check(), indent=2, allow_nan=False))
