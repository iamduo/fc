"""Spatial diagnostics use the registered renderer and existing Grain control."""
import unittest

import numpy as np

from filmcomputer import optics
from filmcomputer.types import RELEASED_SLIDES
from research import stock_texture as study


class StockTextureTests(unittest.TestCase):
    def test_aperture_area_and_density_reference(self):
        for pitch in (2, 3, 6):
            kernel = study.aperture(pitch)
            self.assertEqual(kernel.shape, (48 // pitch, 48 // pitch))
            np.testing.assert_array_equal(kernel, kernel[::-1, ::-1])
            self.assertAlmostEqual(float(kernel.sum()), 1.)
            self.assertLess(kernel[0, 0], kernel[len(kernel)//2, len(kernel)//2])
        for stock in RELEASED_SLIDES.values():
            flat = study.flat_field(stock, amount=0, count=12)
            self.assertLess(flat['rms'], 1e-8)
            self.assertLess(abs(flat['drift']), 1e-6)
            if stock == 'provia100f':
                self.assertGreater(flat['target'], 1.)
            else:
                self.assertEqual(flat['target'], 1.)

    def test_grain_amplitude_and_replay(self):
        self.assertEqual(set(study.GRAIN_TRIAL), set(RELEASED_SLIDES.values()))
        for stock, value in study.GRAIN_TRIAL.items():
            standard = study.flat_field(stock, count=20, amount=.7)
            trial = study.flat_field(stock, count=20, amount=value)
            self.assertEqual(trial, study.flat_field(stock, count=20, amount=value))
            self.assertAlmostEqual(trial['rms']/standard['rms'], value/.7, delta=.015)
            self.assertEqual(trial['clipped'], 0.)
            self.assertLess(abs(trial['drift']), .003)

    def test_edge_and_optical_return(self):
        control = study.edge('neutral')
        self.assertAlmostEqual(control['retained'], 1.)
        for stock, width in [('reversal', 9.67), ('provia100f', 10.00),
                             ('velvia100', 9.68), ('kodachrome64', 9.52)]:
            self.assertAlmostEqual(study.edge(stock)['width_um'], width, delta=.015)
            for amplitude in (1., 2.):
                field = np.zeros((513, 513, 3))
                field[256, 256] = amplitude
                optics._optical(field, study.PITCH, optics.PROPERTIES[stock], 1., 0.,
                                np.empty(field.shape[:2]))
                np.testing.assert_allclose(field.sum(axis=(0, 1)), amplitude, atol=1e-10)
                if amplitude == 1.:
                    first = field
                    self.assertGreater(field[256,266,0], field[256,266,1])
                else:
                    np.testing.assert_allclose(field, 2*first, atol=1e-12)
