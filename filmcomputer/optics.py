"""Linear-light scatter, spatial development and density noise on a physical gate.

Only one whole output buffer and one colour plane are kept alongside the input.
Spectral contractions and random fields use bounded working sets.
"""
from dataclasses import dataclass
import math

import numpy as np
from scipy.ndimage import gaussian_filter, uniform_filter1d, convolve1d

from . import spectra as sp
from .types import SLIDES


@dataclass(frozen=True)
class Optics:
    scatter_um: tuple
    tail_um: tuple
    tail_fraction: tuple
    inhibition: tuple
    return_fraction: tuple
    return_um: float
    inhibition_um: float
    grain_um: float
    concentration_rms: float
    correlation: float


# Widths are Gaussian sigma values. Light returned by the backing is weak,
# broadly dispersed and strongest in the deepest (red-sensitive) layer.
PROPERTIES={
    'negative': Optics((2.83,2.10,1.91),(7.99,6.,6.55),(.502,.491,.430),(.254,.271,.204),
                       (.022,.005,.0018),72.,31.6,3.8,.046,.72),
    'reversal': Optics((3.45,2.85,2.6),(8.1,6.7,6.11),(.14,)*3,(.056,)*3,
                       (.010,.002,.0010),58.,12.,2.6,.035,.64),
    'original': Optics((4.,3.8,3.5),(9.4,8.93,8.225),(.14,)*3,(.056,)*3,
                       (.035,.010,.0020),93.,14.,4.7,.038,.79),
}


# Experimental slide profiles share one spatial calibration until measured.
for _stock in SLIDES.values():
    PROPERTIES[_stock]=PROPERTIES['reversal']


def _blur(x,sigma,out):
    """Normalized even PSF with reflecting borders. Broad kernels use four boxes."""
    if sigma<.65:
        # Match the desired second moment at subpixel widths. Point-sampling
        # a Gaussian there would give an almost identity kernel.
        a=sigma*sigma/2.
        w=[a,1.-2.*a,a]
        convolve1d(x,w,axis=1,output=out,mode='reflect')
        convolve1d(out,w,axis=0,output=out,mode='reflect')
        return
    if sigma<=6.:
        gaussian_filter(x,sigma,output=out,mode='reflect')
        return
    width=(3.*sigma*sigma+1.)**.5
    low=int((width-1.)//2)*2+1
    high=low+2
    count=round(4*(width*width-low*low)/(high*high-low*low))
    for i in range(4):
        k=high if i<count else low
        uniform_filter1d(x if not i else out,k,axis=1,output=out,mode='reflect')
        uniform_filter1d(out,k,axis=0,output=out,mode='reflect')


def _mix(x,sigma,fraction,temp):
    if sigma<=.001 or fraction==0.:
        return
    _blur(x,sigma,temp)
    x*=1.-fraction
    temp*=fraction
    x+=temp


def _optical(field,pitch,optic,halation,diffusion,temp):
    # Both terms preserve a uniformly illuminated field. No clipping or
    # highlight threshold intervenes before chemical development.
    for c in range(3):
        x=field[:,:,c]
        if diffusion:
            sigma=optic.scatter_um[c]*math.sqrt(diffusion)/pitch
            _mix(x,sigma,1.,temp)
            _mix(x,optic.tail_um[c]*math.sqrt(diffusion)/pitch,optic.tail_fraction[c],temp)
        if halation:
            energy=optic.return_fraction[c]*halation
            # Two scattering lengths. Augment the tail with a weak second return.
            _mix(x,optic.return_um/pitch,.76*energy,temp)
            _mix(x,optic.return_um*2.6/pitch,.24*energy/(1.-.76*energy),temp)


def _adjacency(field,pitch,optic,intensity,temp):
    # The characteristic curves already encode development on uniform
    # regions. Hold large edges in check by saturating inhibitor release.
    if not intensity:
        return
    for c in range(3):
        x=field[:,:,c]
        _blur(x,optic.inhibition_um/pitch,temp)
        for i in range(0,len(x),32):
            local=x[i:i+32]
            shift=local-temp[i:i+len(local)]
            local+=optic.inhibition[c]*intensity*.08*np.tanh(shift/.08)


def _random_field(seed, width, y0, rows, sigma):
    """Four independent Gaussian fields. A Philox counter maps to one pixel."""
    # 4 x 64 bit words per step. Use a full step for each pixel to make the
    # field independent of where a caller divides the image into strips.
    generator=np.random.Philox(seed=seed,counter=int(y0*width))
    raw=generator.random_raw((rows,width,4))
    u=((raw>>40).astype(np.float32)+.5)*(1./16777216.)
    del raw
    r=np.sqrt(-2.*np.log(u[:,:,0::2]))
    phi=2.*np.pi*u[:,:,1::2]
    u[:,:,0::2]=r*np.cos(phi)
    u[:,:,1::2]=r*np.sin(phi)
    # Normalize the discrete convolution to unit RMS per colour field.
    if sigma>.15:
        radius=int(4.*sigma+.5)
        w=np.exp(-.5*(np.arange(-radius,radius+1)/sigma)**2)
        gaussian_filter(u,(sigma,sigma,0.),output=u,mode='reflect')
        u*=float(w.sum()**2 / (w@w))
    return u


def _integrated_rms(sigma_um, pitch_um):
    # Pixel-average of a 2-D Gaussian random field. Covariance in each
    # dimension is exp(-x²/(4σ²)), integrated over two pixel apertures.
    t=pitch_um/(2.*sigma_um)
    return math.sqrt(math.pi)/t*math.erf(t)+math.expm1(-t*t)/(t*t)


def _granulate(field,pitch,optic,seed,amount,maximum):
    """Correlated layer dye concentration fluctuations, before printing/viewing."""
    height,width=field.shape[:2]
    sigma=math.sqrt((optic.grain_um/pitch)**2+1./12.)
    halo=int(4*sigma+.5)
    amp=amount*optic.concentration_rms*_integrated_rms(optic.grain_um,pitch)
    step=max(1,262144//width)
    for start in range(0,height,step):
        stop=min(start+step,height)
        y0=max(0,start-halo)
        y1=min(stop+halo,height)
        grain=_random_field(seed,width,y0,y1-y0,sigma)[start-y0:stop-y0]
        shared=math.sqrt(optic.correlation)*grain[:,:,3]
        for channel in range(3):
            layer=field[start:stop,:,channel]
            noise=shared+math.sqrt(1.-optic.correlation)*grain[:,:,channel]
            concentration=np.clip(layer/maximum[channel],0.,1.)
            layer+=amp*np.sqrt(4*concentration*(1.-concentration))*noise


def spatial(x,material,controls,seed,grain,halation,gate_mm,diffusion,filter_81c=False):
    from .material import _density,_finish,_process,_table,_TILE
    h,w=x.shape[:2]
    pitch=gate_mm*1000./max(h,w)
    optic=PROPERTIES[material]
    p=_process(material)
    table=_table(material,0,filter_81c)
    bias=np.array([controls.warmth,controls.tint])
    field=np.empty(x.shape,np.float32)
    # Integrate the reconstructed spectrum against each layer BEFORE spatial
    # scatter. Incident exposure and the linear scatter operator commute.
    def chunks():
        step=max(1,_TILE//w)
        for y in range(0,h,step):
            yield y,field[y:y+step].reshape(-1,3)
    for y,tile in chunks():
        rgb=x[y:y+len(tile)//w].reshape(-1,3)
        tile[:]=sp.expose(np.maximum(np.asarray(rgb,float),0.),table)
    if diffusion or halation:
        temp=np.empty((h,w),np.float32)
        _optical(field,pitch,optic,halation,diffusion,temp)
    for _,tile in chunks():
        tile[:]=_density(tile.astype(float),p,controls,bias)
    if diffusion:
        _adjacency(field,pitch,optic,diffusion,temp)
    if diffusion or halation:
        del temp
    maximum=p.film.develop(np.full((1,3),p.film.hi if p.paper else p.film.lo))[0]
    if grain:
        _granulate(field,pitch,optic,seed,grain,maximum)
    for _,tile in chunks():
        d=np.clip(np.asarray(tile,float),0.,maximum)
        tile[:]=_finish(d,p,controls,bias)
    return field
