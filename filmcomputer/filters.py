"""Optional lens glass, independent of the stock calibration. See research/Materials.md."""
from functools import lru_cache
from hashlib import sha256
from pathlib import Path

import numpy as np

from . import spectra


# Nonzero iPad table indices, in wire order. Slot one retains the original 81C.
CODES = ('81C', '81A', '85B', '82A', '82B', '80A', '81B')
# Exposure increase in thirds, estimated diffuse density at 400:10:700 nm.
_CHARTS = {
    '81A': (1, [.186,.183,.171,.154,.138,.126,.119,.113,.109,.106,.105,
                .102,.100,.095,.089,.085,.083,.082,.082,.081,.077,
                .072,.065,.060,.058,.057,.057,.055,.054,.053,.050]),
    '81B': (1, [.265,.262,.244,.221,.194,.175,.162,.155,.150,.146,.144,
                .142,.139,.133,.121,.116,.113,.112,.111,.108,.100,
                .089,.080,.074,.070,.068,.067,.064,.061,.059,.056]),
    '85B': (2, [1.76,1.04,.82,.73,.68,.65,.61,.56,.51,.47,.42,
                .39,.39,.39,.38,.36,.33,.27,.18,.12,.08,
                .06,.05,.045,.043,.042,.042,.042,.042,.042,.042]),
    '82A': (1, [.096,.092,.088,.085,.084,.087,.091,.096,.102,.108,.115,
                .122,.129,.135,.137,.139,.143,.146,.146,.144,.145,
                .151,.161,.172,.181,.187,.190,.190,.191,.192,.190]),
    '82B': (2, [.115,.108,.102,.099,.099,.104,.113,.124,.136,.150,.163,
                .175,.187,.190,.193,.200,.201,.199,.202,.213,.230,
                .245,.259,.267,.269,.270,.272,.273,.272,.270,.265]),
    '80A': (6, [.19,.16,.14,.13,.13,.145,.17,.20,.235,.27,.32,
                .37,.415,.46,.50,.54,.57,.59,.61,.64,.66,
                .68,.70,.72,.735,.735,.72,.715,.725,.75,.745]),
}


def transmission(code, compensated=True):
    if code == '81C':
        t, thirds = spectra.wratten_81c(), 1
    else:
        thirds, density = _CHARTS[code]
        t = 10.**-np.interp(spectra.WAVELENGTH, np.arange(400, 701, 10), density)
    return t*np.exp2(thirds/3.) if compensated else t


def exposure(sensitivity, code):
    """Integrate incident light through the glass before development and scatter."""
    i, j, _, basis = spectra.reconstruction(0)
    weights = spectra._cie()[1][:, None]*sensitivity
    table = np.zeros((spectra.N+2, spectra.N+2, 3))
    table[i, j] = basis @ (weights*transmission(code)[:, None]) / weights.sum(axis=0)
    return table


@lru_cache(maxsize=1)
def fingerprint():
    return sha256(Path(__file__).read_bytes()).hexdigest()


def model(base, code):
    return sha256((base+fingerprint()+code).encode()).hexdigest() if code else base
