"""R5 sensitometric balance. One daylight exposure reference, before development."""
from functools import lru_cache

import numpy as np
from scipy.optimize import brentq, least_squares

from research.e100 import film, optics, spectral as spec


def neutral():
    """Relative D50 XYZ of E-4000 p.4's combined visual-neutral trace."""
    density = spec.table(spec.charts.PATH.name)[:, 7]
    return (10.**-density * spec.lamp("D50")) @ spec.observer_xyz()


@lru_cache(maxsize=1)
def factors():
    """Register the three exposure axes to one chromaticity and the old Y.

    E-4000 p.3's Status A values are instrument readings, not display RGB.
    Preserve those response curves, the clear and opaque limits, and their
    slopes. The daylight-to-sensitometer registration is an inference. It
    necessarily changes the Status A prediction for a particular scene H.
    """
    slide = optics.slide()
    weights = spec.lamp("D50")[:, None] * spec.observer_xyz()

    def xyz(stops):
        amounts = slide.develop(film.GRAY_H * np.exp2(stops))
        return slide.transmittance(amounts) @ weights

    gray = neutral()
    target = gray * (xyz(np.zeros(3))[1] / gray[1])
    fit = least_squares(lambda x: xyz(x)/target - 1, np.zeros(3),
                        bounds=(-1., 1.), gtol=1.e-13)
    if not fit.success or np.max(np.abs(fit.fun)) > 1.e-9:
        raise ArithmeticError("Cannot register E100 daylight balance")
    values = np.exp2(fit.x)
    values.setflags(write=False)
    return values


def develop(h):
    """Same three fixed multipliers for both cameras and every scene color."""
    return optics.slide().develop(np.asarray(h, dtype=float) * factors())


@lru_cache(maxsize=1)
def visual():
    """Approximate the visual transmission instrument with illuminant A and CIE Y."""
    result = spec.lamp("A") * spec.observer_xyz()[:, 1]
    result.setflags(write=False)
    return result


def step(density):
    """Neutral D55 dye amounts giving this gross diffuse visual density."""
    slide = optics.slide()

    def sample(log_h):
        return develop(np.full(3, 10.**log_h))

    def difference(x):
        return -np.log10(slide.transmittance(sample(x)) @ visual()) - density

    return sample(brentq(difference, slide.log_h[0]-1., slide.log_h[-1]+1.))
