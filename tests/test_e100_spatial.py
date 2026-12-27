"""Checks for the independent E100 spatial research model. No photographs required."""
import unittest
from unittest.mock import patch

import numpy as np
from scipy.signal import fftconvolve

from research import e100_spatial as spatial


class E100SpatialTests(unittest.TestCase):
    def test_exact_stripes_at_native_pitch(self):
        # Exercise the fitter and its finite support without requiring the Kodak PDF.
        f = np.geomspace(2.55, 81.5, 128)
        mtf = np.exp(-.5 * (2 * np.pi * f[:, None] * np.array([5., 4., 3.]) / 1000)**2)
        p = spatial.pitch_um(11664)
        kernels = spatial._fit(p, np.column_stack((f, mtf)))
        self.assertEqual(spatial.margin(p), 24)
        np.testing.assert_allclose(np.sum(kernels, axis=1), 1., atol=1.e-14)
        self.assertGreaterEqual(np.min(kernels), 0.)
        x = np.random.default_rng(2026).random((137, 167, 3), dtype=np.float32)
        with patch.object(spatial, "kernels", return_value=kernels):
            np.testing.assert_array_equal(spatial.spread(np.ones_like(x), p), np.ones_like(x))
            full = spatial.spread(x, p)
            m = spatial.margin(p)
            tile = spatial.spread(x[41-m:79+m, 67-m:106+m], p)
            np.testing.assert_array_equal(tile[m:-m, m:-m], full[41:79, 67:106])

    @unittest.skipUnless(spatial.MTF.exists(), "Optional local Kodak MTF extraction")
    def test_axial_mtf_against_chart(self):
        table = spatial.chart()
        for edge in (11664, 6016):
            p = spatial.pitch_um(edge)
            taps = np.array(spatial.kernels(p))
            x = p * np.arange(-spatial.margin(p), spatial.margin(p) + 1) / 1000
            response = np.cos(2 * np.pi * table[:, :1] * x) @ taps.T
            diff = response - table[:, 1:]
            self.assertLess(np.max(np.sqrt(np.mean(diff**2, axis=0))), .016)
            self.assertLess(np.max(np.abs(diff)), .03)

    def test_grain_is_addressable(self):
        p = spatial.pitch_um(6016)
        full = spatial.granularity((177, 213), p)
        for y, x in ((0, 0), (0, 3), (3, 0), (9, 19), (31, 72), (110, 135)):
            tile = spatial.granularity((67, 78), p, origin=(y, x))
            np.testing.assert_array_equal(tile, full[y:y + 67, x:x + 78])
        self.assertFalse(np.array_equal(full, spatial.granularity(full.shape, p, seed=12)))

    def test_visual_grain_at_unit_density(self):
        # Average *transmission* over the 48 µm aperture before measuring density.
        for edge in (11664, 6016):
            p = spatial.pitch_um(edge)
            field = spatial.granularity((1024, 1024), p, seed=99)
            transmittance = fftconvolve(10.**(-1. - field), spatial._aperture(p), mode="valid")
            density = -np.log10(transmittance)
            self.assertAlmostEqual(density.mean(), 1., delta=.001)
            self.assertAlmostEqual(1000 * density.std(), 8., delta=.35)
