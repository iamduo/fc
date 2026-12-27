"""Pack R10's grain calibration for the independent E100 CPU renderer."""
import numpy as np

from research import e100_spatial as spatial
from research.e100 import emulsion, r6, r10_grain


def _mean_projection():
    """Project the six mean-transmission corrections into three dye shifts.

    The native viewer interpolates a 3D transmission table. Linearize the
    D50 projection in the small covariance correction, allowing its mapping
    to vary affinely with the three perturbed dyes. Fit in linear observer
    space over the dye cube, with room above the darkest developed values.
    """
    slide = r6.slide()
    dyes = np.log(10.) * slide.basis
    observer = slide.observer("lightbox")
    axis = np.linspace(0., 4.5, 14)
    points = np.stack(np.meshgrid(axis, axis, axis), axis=-1).reshape(-1, 3)
    t = slide.transmittance(points)
    i, j = np.triu_indices(3)
    jacobian = (t[:, None, :] * dyes) @ observer
    target = (t[:, None, :] * (dyes[i] * dyes[j])) @ observer
    affine = np.column_stack((np.ones(len(points)), points))
    matrix = np.einsum("nij,nk->njki", jacobian, affine).reshape(-1, 12)
    rhs = target.transpose(0, 2, 1).reshape(-1, 6)
    return np.linalg.lstsq(matrix, rhs, rcond=None)[0].T.reshape(6, 4, 3)


def write(stream):
    """Append the fixed-size, little-endian record read by fcfilm::Grain."""
    ref, slope = r10_grain.reference()
    constants = np.r_[ref, ref*slope, emulsion.widths().ravel(), emulsion.COUPLING,
                      r10_grain.model(1.)[0]]
    # R5's first segment covers [0, .2]. Split it to keep uniform indexing.
    envelope = np.interp(np.arange(27) / 10., *emulsion.envelope())
    stream.write(constants.astype("<f8").tobytes())
    for values in (envelope, _mean_projection(), spatial._normal()):
        stream.write(values.astype("<f4").tobytes())
