"""Does the published geometry of element 2-1 explain the sign?

Diagnostic only. Solve continuous R9 kinetics on eight imaging coats using
US6737229B2 examples 1 and 2. No parameters estimated here. Keep separate
grain populations in a coat but share the local concentration. Exchange
and sensitization within or between grains remain unknown.
"""
import numpy as np
from scipy.integrate import solve_ivp
from scipy.optimize import root

from research.e100 import physical, reversal, step_flash

# Layer number, Ag (g/m²), mole fraction I, diameter (µm).
POPULATIONS = np.array([
    [2, .27, .04, .30], [3, .44, .04, .55], [4, .54, .03, 1.], [4, .06, .048, .15],
    [6, .37, .04, .32], [7, .36, .03, .55], [8, .47, .03, 1.], [8, .05, .048, .15],
    [10, .19, .03, .55], [10, .19, .03, .95], [11, .60, .02, 2.2]])
GELATIN = np.array([.83, .97, 1.41, .74, .90, 1.61, 1.24, 2.03])
GAPS = np.array([0., 0., .81, 0., 0., .81, 0.])
# Table 2. Only these fine-grain additions distinguish 2-2 through 2-4.
# Changes of blue density for a green step, all four starting densities.
VARIANTS = {"2-1": (7, 0., step_flash.OBSERVED[1, 2]),
            "2-2": (7, .16, [.12, .06, -.05, -.15]),
            "2-3": (7, .32, [.19, .15, .06, -.05]),
            "2-4": (3, .32, [-.07, -.19, -.30, -.38])}


def bath(*, overcoat=.98, fine_layer=7, fine_ag=0., control=False):
    """Build an isolated shadow of the research bath, independent of its LUT.

    For the added non-imaging fines, a sensitivity test releases iodide
    in proportion to conversion of the host imaging population. They never
    contribute dye. The zero-release case is identical to the control 2-1.
    """
    if control:
        # This separate integrator should recover R9 on its original stack.
        layer = np.arange(6)
        ag, iodide, speed = reversal.AG, reversal.IODIDE, reversal.SPEED
        width, overcoat = reversal.WIDTH, 1.40+.97
        rec = layer//2
    else:
        layer, ag, iodide, diameter = POPULATIONS.T
        rec = (layer > 4).astype(int) + (layer > 8)
        speed = (diameter/np.array([.30, .32, .55])[rec])**2
        width = GELATIN + .5*(np.r_[0., GAPS]+np.r_[GAPS, 0.])
    _, idx = np.unique(layer, return_inverse=True)
    release = (ag*iodide + .05*fine_ag*(layer == fine_layer))[:, None]*np.eye(len(width))[idx]
    weights = ag[:, None]*np.eye(3)[rec]
    weights /= weights.sum(axis=0)
    # Gelatin as distance. Reflect at the support, sink above topcoat.
    edges = np.diff(np.eye(len(width)), axis=0)
    spacing = (width[1:]+width[:-1])/2.
    lap = -edges.T @ (edges/spacing[:, None])
    lap[-1, -1] -= 1./(.5*width[-1]+overcoat)
    transport = .5*width.sum()**2*lap/width[:, None]
    k, g = reversal.inhibition(), physical.growth()
    n = len(ag)

    def solve(drive):
        remain = np.exp(-np.asarray(drive)[:, rec]*speed)
        initial = np.column_stack([remain, (1.-remain) @ release])

        def rhs(t, y):
            rows = y.reshape(initial.shape)
            s, mobile = rows[:, :n], rows[:, n:]
            reaction = g*s*(1.-s)/(1.+k*(mobile/width)[:, idx])
            return np.column_stack([-reaction, mobile @ transport+reaction @ release]).ravel()

        result = solve_ivp(rhs, (0., 1.), initial.ravel(), method="DOP853",
                           rtol=1.e-9, atol=1.e-12, t_eval=[1.])
        if not result.success:
            raise ArithmeticError(result.message)
        final = result.y[:, -1].reshape(initial.shape)[:, :n]
        return reversal.dye(final @ weights)

    return solve


def flash(model, pairs):
    """Solve receiver drives for isolated low donor states, then saturate."""
    target = np.tile(step_flash.DENSITIES, len(pairs))
    donors, receivers = np.repeat(pairs, len(step_flash.DENSITIES), axis=0).T
    rows = np.arange(len(target))

    def read(level, high=False):
        drive = np.zeros((len(target), 3))
        drive[rows, receivers] = np.exp(level)
        if high:
            drive[rows, donors] = reversal.SATURATED
        dye = model(drive)
        return np.column_stack([reversal.record_density(dye, i) for i in range(3)])[rows, receivers]

    # Baselines are independent. The Jacobian is diagonal.
    level = root(lambda x: read(x)-target, np.log(np.tile([.3, .09, .04, .01], len(pairs))),
                 options=dict(band=(0, 0)))
    if not level.success or abs(read(level.x)-target).max() > 1.e-7:
        raise ArithmeticError("Could not match flash densities")
    change = (read(level.x, True)-target).reshape(len(pairs), -1)
    return {step_flash.name(p): d.tolist() for p, d in zip(pairs, change, strict=True)}


def run():
    pairs = list(step_flash.OBSERVED)
    eight = flash(bath(), pairs)
    control = flash(bath(control=True), pairs)
    # The first overcoat gelatin is unspecified. Vary the boundary resistance.
    extended = flash(bath(overcoat=2.38), [(1, 2)])
    variants = {}
    for key, (layer, ag, observed) in VARIANTS.items():
        trial = flash(bath(fine_layer=layer, fine_ag=ag), [(1, 2)]) if ag else eight
        variants[key] = dict(reported=observed, predicted=trial["G_to_B"])
    return dict(six=control, eight=eight, score=step_flash.score(eight),
                extended=extended, fine_grains=variants)
