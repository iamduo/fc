import unittest
import numpy as np
import colour

from filmcomputer import material,fast,spectra
from filmcomputer.types import Controls,MATERIALS


class FastTests(unittest.TestCase):
    def check(self,x,m,controls=Controls(),**settings):
        ref=material.render(x,m,controls,**settings)
        comp=fast.render(x,m,controls,**settings)
        self.assertEqual(ref.shape,comp.shape)
        self.assertTrue(np.isfinite(comp).all())
        self.assertTrue(((comp>=0.) & (comp<=1.)).all())
        if not x.size:
            return
        lab=lambda a:colour.XYZ_to_Lab(a@spectra.SRGB_TO_XYZ.T)
        de=colour.delta_E(lab(ref),lab(comp),method='CIE 2000')
        self.assertLess(float(np.max(de)),1.)
        self.assertLess(float(np.percentile(de,95)),.15)

    def test_complete_path(self):
        x=np.random.default_rng(351).uniform(0.,1.,(96,129,3)).astype('f')**2
        for m in MATERIALS:
            with self.subTest(material=m):
                self.check(x,m,Controls(.8,.4,.1,-.06),
                           diffusion=1.,grain=.7,halation=.7,gate_mm=8.,seed=0)
                self.check(x[:,::2],m,Controls(-.8,-.3,-.1,.06))

    def test_empty_and_small(self):
        for m in MATERIALS:
            for h,w in ((0,0),(1,1),(1,2048),(8,7),(257,1)):
                src=np.full((h,w,3),.18,'f')
                self.check(src,m,grain=1.,halation=1.,diffusion=1.,gate_mm=8.)

    def test_seed_and_antialiasing(self):
        # Narrow enough gate to exercise multiple filters and many strips.
        gray=np.full((172,1600,3),.18,'f')
        config=dict(gate_mm=8.,grain=1.,halation=.7,diffusion=1.)
        self.check(gray,'negative',seed=137,**config)
        a=fast.render(gray,'negative',seed=0,**config)
        b=fast.render(gray,'negative',seed=0,**config)
        c=fast.render(gray,'negative',seed=1,**config)
        np.testing.assert_array_equal(a,b)
        self.assertGreater(float(np.mean(abs(b-c))),.005)

    def test_dynamic_lamp_and_identity(self):
        x=np.full((10,20,3),.18,'f')
        a=fast.render(x,'negative',Controls(warmth=-.2))
        b=fast.render(x,'negative',Controls(warmth=.2))
        self.assertGreater(float(np.mean(b[:,:,0]-a[:,:,0])),.02)
        self.assertLess(float(np.mean(b[:,:,2]-a[:,:,2])),-.02)
        self.assertEqual(len({backend.fingerprint(m) for backend in (material,fast) for m in MATERIALS}),8)
        with self.assertRaises(ValueError):
            fast.render(x,'negative',gate_mm=0.)
        with self.assertRaises(ValueError):
            fast.render(x,'negative',seed=-1)
        with self.assertRaises(ValueError):
            fast.render(x,'negative',grain=3.)

    def test_saturated_primaries_and_monochrome(self):
        x=np.vstack((np.zeros((1,3)),np.eye(3),np.ones((1,3)),1.-np.eye(3)))
        x=x[None,:,:]*np.geomspace(1e-8,1e4,333)[:,None,None]
        for m in MATERIALS:
            self.check(x,m)


if __name__=='__main__':
    unittest.main()
