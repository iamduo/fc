import unittest

import numpy as np
from scipy.optimize import brentq

from filmcomputer import material, spectra
from filmcomputer.derivatives import linearize
from filmcomputer.material import forward, render
from filmcomputer.optics import (_optical, _random_field, _integrated_rms, PROPERTIES)
from filmcomputer.types import Controls, MATERIALS


class ReferenceTest(unittest.TestCase):
    def test_gray_is_metered_once_and_monotone(self):
        ramp=.18*np.exp2(np.linspace(-14.,14.,2001))
        samples=np.repeat(ramp[:,None],3,axis=1)
        for m in MATERIALS:
            with self.subTest(m=m):
                rgb=forward(samples,m)
                np.testing.assert_allclose(rgb[1000],.18,atol=1e-9)
                self.assertGreaterEqual(float(np.min(np.diff(rgb@spectra.SRGB_TO_XYZ[1]))),-1.e-10)
                self.assertGreater(float((rgb[-1]-rgb[0]).mean()),.98)

    def test_shapes_values_and_failures(self):
        for m in MATERIALS:
            for shape in ((0,1,3),(1,1,3),(2,5,3)):
                x=np.full(shape,.04)
                y=render(x,m,Controls(film_ev=-1.),grain=1.,diffusion=1.,halation=1.)
                self.assertEqual(y.shape,shape)
                self.assertTrue(np.isfinite(y).all() and ((0.<=y)&(y<=1.)).all())
        for invalid in ([1,2],[1,np.nan,1],[np.inf,0,0]):
            with self.assertRaises(ValueError):
                forward(invalid,'neutral')
        with self.assertRaises(ValueError):
            forward(np.ones(3),'invalid')
        with self.assertRaises(ValueError):
            forward(np.ones(3),'negative',spectrum=3)
        with self.assertRaises(ValueError):
            render(np.ones((1,1,3)),'reversal',gate_mm=-1.)

    def test_spectral_consistency_and_contraction(self):
        x=np.random.default_rng(9).uniform(.02,2.,(64,3))
        obs=spectra.observer(spectra._cie()[1],spectra.RGB_TO_XYZ)
        for k in range(3):
            i,j,rgb,s=spectra.reconstruction(k)
            original=np.column_stack((i,j,spectra.N-i-j))/spectra.N
            # Verify the three documented infeasible boundary nodes.
            self.assertEqual(int(np.count_nonzero(np.max(abs(original-rgb),axis=1)>1e-8)),3)
            self.assertGreaterEqual(float(np.min(s)),0.)
            np.testing.assert_allclose(s@obs,rgb,rtol=0,atol=2.e-12)
            for m in MATERIALS[1:]:
                table=material._table(m,k)
                layer=material._process(m).film
                illumination=spectra._cie()[1][:,None]*layer.sensitivity
                expected=s@illumination/illumination.sum(axis=0)
                np.testing.assert_allclose(spectra.expose(original,table),expected,atol=2.e-12)
                # Compare with an explicit 81-band sum inside both triangles.
                bary=x/x.sum(axis=1,keepdims=True)*spectra.N
                mesh=np.zeros((spectra.N+2,spectra.N+2,s.shape[1]))
                mesh[i,j]=s
                refs=[]
                for (u,v,_),power in zip(bary,x.sum(axis=1)):
                    a,b=int(u),int(v)
                    du,dv=u-a,v-b
                    if du+dv>1.:
                        spec=mesh[a+1,b+1]*(du+dv-1)+(1-du)*mesh[a,b+1]+(1-dv)*mesh[a+1,b]
                    else:
                        spec=mesh[a,b]*(1-du-dv)+dv*mesh[a,b+1]+du*mesh[a+1,b]
                    refs.append(power*(spec@illumination)/illumination.sum(axis=0))
                np.testing.assert_allclose(spectra.expose(x,table),refs,atol=2.e-12)

    def test_differentiable_reference(self):
        x=np.random.default_rng(56).uniform(0.,1.,(300,3))**2
        controls=Controls(.1103,-.012,.13,.1)
        for k in range(3):
            for m in MATERIALS:
                with self.subTest(material=m,spectrum=k):
                    y,j=linearize(x,m,controls,spectrum=k)
                    np.testing.assert_array_equal(y,forward(x,m,controls,spectrum=k))
                    def f(d):
                        delta=Controls(*(np.array(controls.vector())+d))
                        return forward(x,m,delta,spectrum=k)
                    h=1e-6
                    diff=np.stack([(f(d)-f(-d))/(2*h) for d in np.eye(4)*h],axis=2)
                    np.testing.assert_allclose(diff,j,rtol=0,atol=1.e-7)

    def test_controls(self):
        pivot=np.full(3,.18)
        ramp=np.repeat(np.geomspace(.004,2.,101)[:,None],3,axis=1)
        for m in MATERIALS:
            for ev in (-1.,.5,2.):
                np.testing.assert_allclose(forward(ramp,m,Controls(film_ev=ev)),
                                           forward(ramp*2.**ev,m),rtol=0,atol=1.e-12)
            for k,axis in [('warmth',[.5,0,-.5]),('tint',[1/3,-2/3,1/3])]:
                result=np.log2(forward(pivot,m,Controls(**{k:1.e-4}))/.18)/1.e-4
                np.testing.assert_allclose(result,axis,rtol=0,atol=5.e-5)
            a,b=forward(ramp,m),forward(ramp,m,Controls(print_ev=.4))
            if m=='negative':
                self.assertLess(float(np.mean(b-a)),-.01)
            else:
                np.testing.assert_array_equal(a,b)

    def test_midgray_matched_exposure_is_not_a_noop(self):
        gray=np.full(3,.18)
        y=spectra.SRGB_TO_XYZ[1]
        def f(pe):
            return forward(gray,'negative',Controls(1.,pe))@y-.18
        pe=brentq(f,-2.,2.)
        self.assertLess(abs(f(pe)),1.e-10)
        self.assertGreater(pe,0.)
        ramp=np.repeat(np.array([.02,1.2])[:,None],3,axis=1)
        normal=forward(ramp,'negative')@y
        changed=forward(ramp,'negative',Controls(1.,pe))@y
        self.assertGreater(np.max(np.abs(normal-changed)),.001)

    def test_tiling_does_not_move_a_patch(self):
        image=np.random.default_rng(0).uniform(-.05,1.5,(160,220,3)).astype('f')
        for m in MATERIALS:
            baseline=render(image,m)
            reference=forward(image.reshape(-1,3)[material._TILE-8:material._TILE+8],m)
            np.testing.assert_allclose(baseline.reshape(-1,3)[material._TILE-8:material._TILE+8],
                                       reference,atol=7.e-8,rtol=0.)
            np.testing.assert_array_equal(baseline,forward(image,m))

    def test_gate_scatter_energy_and_radius(self):
        # At the same physical field width, doubling sample count doubles radius in pixels.
        optic=PROPERTIES['negative']
        previous=None
        for n in (193,385):
            field=np.zeros((n,n,3),float)
            center=n//2
            field[center,center]=1.
            _optical(field,10.*192/(n-1),optic,1.,0.,np.empty((n,n)))
            np.testing.assert_allclose(field.sum((0,1)),1.,atol=1.e-12)
            self.assertGreater(field[center+4,center,0],field[center+4,center,1])
            sigma=np.sqrt(np.sum(field[:,:,0]*((np.arange(n)-center)**2)))
            if previous is not None:
                self.assertAlmostEqual(sigma/previous,2.,delta=.025)
            previous=sigma

    def test_grain_repeats_across_strip_boundaries(self):
        a=_random_field(129,113,0,74,.75)
        b=_random_field(129,113,25,47,.75)
        np.testing.assert_array_equal(a[30:67],b[5:42])
        self.assertGreater(_integrated_rms(3.,4.),_integrated_rms(3.,10.))
        x=np.full((90,101,3),.18,np.float32)
        for m in MATERIALS[1:]:
            a=render(x,m,grain=1.,seed=4,gate_mm=12.)
            b=render(x,m,grain=1.,seed=4,gate_mm=12.)
            c=render(x,m,grain=1.,seed=5,gate_mm=12.)
            np.testing.assert_array_equal(a,b)
            self.assertGreater(np.mean(np.abs(a-c)),1.e-5)
            self.assertLess(float(render(x,m,grain=1.,seed=4,gate_mm=36.).std()),float(a.std()))

    def test_no_illumination_drift_on_flat_fields(self):
        white=np.full((24,91,3),[.1,.15,.2])
        for m in MATERIALS:
            expected=forward(white,m)
            out=render(white,m,halation=1.,diffusion=1.,gate_mm=8.)
            np.testing.assert_allclose(out,expected,rtol=0,atol=2.e-7)

    def test_extreme_inputs_are_finite(self):
        rgb=np.vstack([np.zeros((1,3)),np.eye(3),1.e6*np.eye(3),np.array([-.5,.03,.1])])
        for m in MATERIALS:
            out=forward(rgb,m,Controls(4.,-1.,.6,.2))
            self.assertTrue(((out>=0.)&(out<=1.)).all())
        self.assertEqual(len({material.fingerprint(m) for m in MATERIALS}),4)


if __name__=='__main__':
    unittest.main()
