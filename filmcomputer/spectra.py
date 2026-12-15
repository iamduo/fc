"""Observer-constrained reconstruction for the material research renderer.

Spectra live on a triangular chromaticity mesh. Interpolating spectra and
integrating them against film sensitivity commute. Only the latter contraction
is cached. The print and viewing integrations stay spectral at every pixel.
"""
from functools import lru_cache
import numpy as np
from scipy.spatial import ConvexHull

WAVELENGTH = np.arange(380., 781., 5.)
N = 36
RGB_TO_XYZ = np.array([[.6369580483,.1446169036,.1688809752],
                       [.2627002120,.6779980715,.0593017165],
                       [0.,.0280726930,1.0609850577]])
SRGB_TO_XYZ = np.array([[.4123907993,.3575843394,.1804807884],
                        [.2126390059,.7151686788,.0721923154],
                        [.0193308187,.1191947798,.9505321522]])
REC_TO_SCREEN = (np.linalg.inv(SRGB_TO_XYZ) @ RGB_TO_XYZ).T
CONE = np.array([[.8951,.2664,-.1614],[-.7502,1.7135,.0367],[.0389,-.0685,1.0296]])


def gauss(center, sigma):
    return np.exp(-.5*((WAVELENGTH-center)/sigma)**2)


@lru_cache(maxsize=1)
def _cie():
    import colour
    shape=colour.SpectralShape(380,780,5)
    cmf=colour.MSDS_CMFS["CIE 1931 2 Degree Standard Observer"].copy().align(shape).values
    d55,d50=[colour.SDS_ILLUMINANTS[k].copy().align(shape).values for k in ('D55','D50')]
    return cmf,d55,d50


def observer(light, rgb_to_xyz):
    """Rows map fractional transmission to RGB, adapted to the light's white."""
    cmf,_,_=_cie()
    spectra=cmf*light[:,None]
    white=spectra.sum(axis=0)
    to=np.linalg.solve(CONE,np.diag((CONE @ rgb_to_xyz.sum(1))/(CONE @ white)) @ CONE)
    return spectra @ np.linalg.solve(rgb_to_xyz,to).T


def viewing(base_density):
    return observer(_cie()[2]*np.power(10.,-base_density),SRGB_TO_XYZ)


def _entropy(q, target, prior):
    # Maximum entropy consistent with the observed red/green chromaticities.
    # Solve the 2-variable convex dual using bounded Newton steps.
    uv = q[:,:2]
    xy = np.zeros((len(target),2))
    powers=np.column_stack((uv[:,0]**2,uv[:,1]**2,uv[:,0]*uv[:,1]))
    for _ in range(60):
        logits=xy@uv.T
        weight=np.exp(logits-logits.max(axis=1,keepdims=True))*prior
        weight/=weight.sum(axis=1,keepdims=True)
        mean=weight@uv
        err=target[:,:2]-mean
        if np.max(np.abs(err))<1e-12:
            break
        a,b,c=(weight@powers).T
        a-=mean[:,0]**2
        b-=mean[:,1]**2
        c-=mean[:,0]*mean[:,1]
        delta=np.column_stack((b*err[:,0]-c*err[:,1],a*err[:,1]-c*err[:,0]))
        delta/=np.maximum(a*b-c*c,1e-25)[:,None]
        xy+=delta/np.maximum(1.,np.max(np.abs(delta),axis=1,keepdims=True)/5.)
    if np.max(np.abs(err))>1e-8:
        raise ValueError(f'unsatisfied spectral constraints {np.max(np.abs(err))}')
    return weight


@lru_cache(maxsize=3)
def reconstruction(spectrum):
    """Return mesh indices, target RGBs, and relative spectra under D55."""
    if spectrum not in (0,1,2):
        raise ValueError('spectrum must be 0, 1 or 2')
    obs=observer(_cie()[1],RGB_TO_XYZ)
    total=obs.sum(1)
    assert min(total)>0.
    i,j=np.triu_indices(N+1)
    j=N-j
    rgb=np.column_stack((i,j,N-i-j))/N
    # Inset only the three infeasible boundary nodes of the discretized
    # locus, identically across priors. The 700 feasible nodes stay exact.
    hull=ConvexHull((obs/total[:,None])[:,:2]).equations
    outside=np.max(rgb[:,:2]@hull[:,:2].T+hull[:,2],axis=1)>0.
    rgb[outside]=rgb[outside]*.99+.01/3.
    prior=(np.ones(len(obs)),
           .42+1.45*gauss(447,14)+.60*gauss(610,52),
           .48+.85*gauss(505,22)+1.3*gauss(635,17))[spectrum]
    p=_entropy(obs/total[:,None],rgb,total*prior)
    return i,j,rgb,p/total


def wratten_81c():
    """Approximate Wratten 2 No. 81C transmission, before exposure compensation.

    Kodak 81-series chart, green trace, diffuse density every 5 nm from
    400 to 700 nm. Hold each endpoint outside the documented interval.
    https://www.kodak.com/content/products-brochures/Film/Light-Balancing-Filters-81-Series-Spectral-Transmittance.pdf
    """
    density = [.3360,.3355,.3321,.3225,.3099,.2960,.2801,.2610,.2429,.2296,
               .2181,.2085,.2010,.1959,.1920,.1896,.1870,.1846,.1820,.1796,
               .1780,.1775,.1769,.1759,.1740,.1715,.1669,.1580,.1490,.1455,
               .1429,.1416,.1400,.1389,.1379,.1379,.1371,.1345,.1310,.1270,
               .1210,.1130,.1049,.0984,.0930,.0890,.0859,.0835,.0809,.0795,
               .0780,.0764,.0751,.0735,.0719,.0700,.0680,.0665,.0650,.0635,.0610]
    return 10.**-np.interp(WAVELENGTH,np.arange(400.,701.,5.),density)


def exposure_table(sensitivity, spectrum, filter_81c=False):
    """Contract the spectral primary responses before pixel interpolation."""
    i,j,_,s=reconstruction(spectrum)
    weights=_cie()[1][:,None]*sensitivity
    table=np.zeros((N+2,N+2,3))
    # Keep the UNFILTERED reference white. Normalizing each filtered
    # channel independently would white-balance away the lens filter.
    denominator=weights.sum(axis=0)
    if filter_81c:
        weights=weights*(wratten_81c()*np.exp2(1./3.))[:,None]
    table[i,j]=s@weights/denominator
    return table


def expose(rgb, table):
    # At each triangle exactly three non-negative barycentric weights.
    power=rgb.sum(axis=1)
    xy=(N/np.maximum(power,1e-30))[:,None]*rgb[:,:2]
    ij=xy.astype(np.int32)
    x,y=(xy-ij).T
    i,j=ij.T
    upper=np.minimum(0.,1.-x-y)
    a=table[i,j+1]
    b=table[i+1,j]
    c=table[i,j]
    p=c+(b-c)*x[:,None]+(a-c)*y[:,None]
    # The upper triangle replaces the lower corner with its opposite.
    p-=(table[i+1,j+1]+c-a-b)*upper[:,None]
    return p*power[:,None]
