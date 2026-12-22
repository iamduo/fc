"""Verification suite for Ektachrome E100 v3 and Kodachrome 64 v3."""
from dataclasses import replace
import json
from pathlib import Path
from statistics import mean
from tempfile import TemporaryDirectory
import unittest

import colour
import numpy as np
from scipy.ndimage import convolve1d
from scipy.optimize import brentq

from filmcomputer import (
    balance, darkroom, derivatives, detail, fast, grain_sampling, grain_v2,
    material, metal, optics, photo, preview, slides, spectra as sp, stock_lab, stocks,
)
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings
from filmcomputer.types import Controls
from filmcomputer.versions import history, stock_revision
from research import check_material as cm, slide_character as sc_char, stock_texture as st, stock_versions


def _measure_slide_rms(stock, pitch, seed, amount=1.0, count=48):
    """Measure 48 um diffuse visual RMS granularity using the grain_resolution protocol."""
    proc = slides.process(stock)
    opt = slides.optic(stock)
    film = proc.film
    cmf, _, d50 = sp._cie()
    weights = cmf[:, 1] * d50
    weights = weights / weights.sum() * (10.0 ** (-film.base))
    maximum = film.develop(np.full((1, 3), film.lo))[0]

    def dye_at(ev):
        inc = np.full((1, 3), 0.18 * (2.0 ** ev))
        return material._density(inc, proc, Controls(), np.zeros(2))[0]

    def dens(vals):
        return -np.log10(10.0 ** (-vals @ film.dye) @ weights)

    ev = brentq(lambda s: dens(dye_at(s)) - 1.0, -16, 16)
    dye = dye_at(ev)
    n, factor = 48 // pitch, 6 // pitch
    size = (count + 2) * n
    field = np.broadcast_to(dye, (size, size, 3)).astype('f').copy()
    w_kern = grain_v2.kernel(opt.grain_um, pitch)
    noise = optics._random_field(seed, size, 0, size, 0.0)
    for axis in (0, 1):
        convolve1d(noise, w_kern, axis=axis, mode='reflect', output=noise)
    shared = np.sqrt(opt.correlation) * noise[:, :, 3]
    for c in range(3):
        comb = shared + np.sqrt(1.0 - opt.correlation) * noise[:, :, c]
        p = np.clip(field[:, :, c] / maximum[c], 0.0, 1.0)
        field[:, :, c] += (amount * opt.concentration_rms) * np.sqrt(4.0 * p * (1.0 - p)) * comb
    sample = field[n:-n, n:-n].reshape(-1, 3)
    trans = np.empty(len(sample))
    for i in range(0, len(sample), 16384):
        a = np.clip(sample[i:i + 16384], 0, maximum)
        trans[i:i + len(a)] = 10.0 ** (-a @ film.dye) @ weights
    grid = trans.reshape(count * 8, factor, count * 8, factor).mean(axis=(1, 3))
    reads = np.einsum('ijkl,jl->ik', grid.reshape(count, 8, count, 8), st.aperture(6))
    return float(1000.0 * np.std(-np.log10(reads), ddof=1))


class SlidesV3Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.root = Path(cls.tmp.name)
        rng = np.random.default_rng(2026)
        img = rng.uniform(0.015, 0.92, (112, 168, 3)).astype('f')
        img[:20, :40] = 0.18
        img[20:40, 40:80] = 1.4
        cls.src = cls.root / 'slide_test.png'
        photo.write_image(cls.src, img)
        cls.photo = photo.load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_zero_drift_on_other_stocks_and_legacy_revisions(self):
        stock_versions.check()
        reg = history()
        # Every other stock's active revision and hash stay bit-identical.
        unchanged = {
            'negative': 'portra400-endura-v2',
            'cinestill800t': 'cinestill800t-v5',
            'provia100f': 'provia100f-v2',
            'velvia100': 'velvia100-v2',
            'original': 'original01-v2',
            'neutral': 'neutral-v1',
        }
        for stock, expected_rev in unchanged.items():
            ref, acc = stock_versions.default_renderer(stock)
            self.assertEqual(stock_revision(stock, ref), expected_rev)
            entry = next(r for r in reg[stock] if r['revision'] == expected_rev)
            self.assertEqual(ref, entry['reference_sha256'])
            self.assertEqual(acc, entry['accelerated_sha256'])
        # Upgraded slides register v3 while keeping v1, v2, and grain-experiment hashes intact.
        for stock, prefix in (('reversal', 'ektachrome100'), ('kodachrome64', 'kodachrome64')):
            ref, acc = stock_versions.default_renderer(stock)
            self.assertEqual(stock_revision(stock, ref), f'{prefix}-v3')
            self.assertEqual(stock_revision(stock, material.fingerprint(stock)), f'{prefix}-v1')
            self.assertEqual(stock_revision(stock, grain_sampling.fingerprint(stock)), f'{prefix}-v2')
            self.assertEqual(stock_revision(stock, grain_v2.fingerprint(stock)), f'{prefix}-v2-grain-experiment-1')
            self.assertEqual(acc, slides.fingerprint(stock, accelerated=True))

    def test_shared_d50_lightbox_base_viewing_and_neutrals(self):
        # Verify exact shared D50 lightbox gain = 1 / Y_clear_E100.
        e100_base = material._profile('kodak_ektachrome_100').base
        view_d50 = sp.viewing(np.zeros(len(sp.WAVELENGTH)))
        y_clear_e100 = float(((10.0 ** (-e100_base))[:, None] * view_d50).sum(axis=0) @ sp.SRGB_TO_XYZ[1])
        self.assertAlmostEqual(slides._LIGHTBOX_GAIN, 1.0 / y_clear_e100, places=12)

        # Exact middle gray at 0.18 on both stocks.
        gray = np.full((1, 3), 0.18)
        for stock in ('reversal', 'kodachrome64'):
            out = slides.forward(gray, stock)[0]
            np.testing.assert_allclose(out, [0.18, 0.18, 0.18], atol=1e-7)

        # Clear base and +2 EV highlights: E100 reaches crisp white, K64 retains warmer denser base (no cool inversion!).
        hi = np.array([[0.18 * 4.0] * 3, [0.18 * 256.0] * 3])
        e_lab = sc_char.lab(slides.forward(hi, 'reversal'))
        k_lab = sc_char.lab(slides.forward(hi, 'kodachrome64'))
        self.assertGreater(e_lab[1, 0], 99.5)  # E100 clear base reaches display white
        self.assertLess(k_lab[1, 0], 95.5)     # K64 clear base retains ~0.07 D physical density
        self.assertGreater(k_lab[1, 0], 91.5)
        self.assertGreater(k_lab[0, 2], e_lab[0, 2] + 1.5)  # K64 +2 EV warmer than E100
        self.assertGreater(k_lab[1, 2], e_lab[1, 2] + 2.0)  # K64 clear base warmer than E100

    def test_kodachrome64_status_a_and_clean_spectral_edges(self):
        # Dye spectra finite, non-negative, with smooth tail decay (not flat clamped) and UV blue cutoff.
        k64 = slides.process('kodachrome64').film
        self.assertTrue(np.isfinite(k64.dye).all() and np.all(k64.dye >= 0.0))
        self.assertLess(k64.dye[0, 0], k64.dye[0, 10])  # UV cyan tail decays cleanly
        self.assertLess(k64.dye[0, -1], k64.dye[0, 62]) # IR cyan tail decays cleanly
        # Blue sensitivity drops >2 log10 units from 415 nm to 380 nm (UV cutoff).
        self.assertLess(k64.sensitivity[0, 2] / k64.sensitivity[7, 2], 0.01)

        # Held-out Status A alignment against Kodak E-55 (< 0.004 D RMSE, < 0.012 D peak).
        report = cm.slide_calibration()
        sa = report['kodachrome64_status_A']
        self.assertTrue(all(v < 0.004 for v in sa['rmse_rgb']), sa)
        self.assertTrue(all(v < 0.012 for v in sa['peak_absolute_rgb']), sa)

    def test_mtf_grating_and_remjet_halation(self):
        report = cm.slide_calibration()['mtf']
        e_rmse = report['reversal']['mtf_other_frequency_rmse']
        k_rmse = report['kodachrome64']['mtf_other_frequency_rmse']
        self.assertTrue(all(v < 0.032 for v in e_rmse), e_rmse)
        self.assertTrue(all(v < 0.015 for v in k_rmse), k_rmse)
        # E100 has monotonic MTF (no artificial edge overshoot).
        self.assertEqual(slides.optic('reversal').inhibition, (0.0, 0.0, 0.0))
        self.assertLessEqual(max(report['reversal']['mtf']['8']['model']), 1.0)
        # Kodachrome 64 restores the ~121% K-14 edge-enhancement peak at 8-10 c/mm.
        self.assertGreater(min(report['kodachrome64']['mtf']['8']['model']), 1.18)
        self.assertGreater(min(report['kodachrome64']['mtf']['10']['model']), 1.16)
        # Remjet backing suppresses red halation >6x relative to E100 AHU.
        self.assertLess(slides.optic('kodachrome64').return_fraction[0] * 6.0,
                        slides.optic('reversal').return_fraction[0])

    def test_calibrated_48um_rms_granularity_ordering_and_invariance(self):
        e_fine = mean(_measure_slide_rms('reversal', 2, s, 1.0, count=40) for s in (141, 142))
        e_coarse = mean(_measure_slide_rms('reversal', 6, s, 1.0, count=40) for s in (141, 142))
        k_fine = mean(_measure_slide_rms('kodachrome64', 2, s, 1.0, count=40) for s in (141, 142))
        k_coarse = mean(_measure_slide_rms('kodachrome64', 6, s, 1.0, count=40) for s in (141, 142))
        self.assertAlmostEqual(e_fine, 8.0, delta=0.45)
        self.assertAlmostEqual(e_coarse, 8.0, delta=0.45)
        self.assertAlmostEqual(k_fine, 10.0, delta=0.55)
        self.assertAlmostEqual(k_coarse, 10.0, delta=0.55)
        self.assertLess(abs(e_coarse / e_fine - 1.0), 0.03)
        self.assertLess(abs(k_coarse / k_fine - 1.0), 0.03)
        self.assertGreater(k_coarse, e_coarse + 1.4)

    def test_analytical_derivatives_match_finite_differences(self):
        rng = np.random.default_rng(77)
        x = rng.uniform(0.01, 0.9, (64, 3)) ** 2
        ctl = Controls(0.15, 0.0, 0.08, -0.05)
        for stock in ('reversal', 'kodachrome64'):
            for k in range(3):
                y, jac = derivatives.linearize(x, stock, ctl, spectrum=k, slide_v3=True)
                np.testing.assert_allclose(y, slides.forward(x, stock, ctl, spectrum=k), atol=1e-12)
                h = 1e-6
                fd = np.stack([
                    (slides.forward(x, stock, Controls(*(np.array(ctl.vector()) + d)), spectrum=k)
                     - slides.forward(x, stock, Controls(*(np.array(ctl.vector()) - d)), spectrum=k)) / (2 * h)
                    for d in np.eye(4) * h
                ], axis=2)
                np.testing.assert_allclose(jac, fd, rtol=0, atol=1e-7)

    def test_cross_backend_filters_stock_lab_and_replay(self):
        for slide_name, stock in (('ektachrome100', 'reversal'), ('kodachrome64', 'kodachrome64')):
            for extra_kwargs in (
                dict(),
                dict(filter_81c=True),
                dict(lens_filter='81B'),
                dict(lens_filter='80A'),
            ):
                cfg = Settings(
                    material='reversal', slide_stock=slide_name, assist=True,
                    manual=Controls(0.2, 0.0, 0.06, -0.04),
                    finish=Finish(grain=1.0, halation=1.0, diffusion=1.0, gate_mm=36.0, seed=137),
                    **extra_kwargs,
                )
                recipe = self.room.resolve(cfg)
                self.assertEqual(recipe.as_dict()['stock_revision'], f'{slide_name}-v3')
                self.assertEqual(Recipe.parse(json.loads(json.dumps(recipe.as_dict()))), recipe)

                ref = recipe.render(self.photo, accelerated=False)
                acc = recipe.render(self.photo, accelerated=True)
                cpu_prev = preview.cpu(self.photo.rgb, cfg, preview.prepare(recipe), lambda: None)
                np.testing.assert_allclose(acc, cpu_prev, atol=2e-6, rtol=0)
                de = colour.delta_E(sc_char.lab(ref), sc_char.lab(acc), method='CIE 2000')
                self.assertLess(float(np.percentile(de, 95)), 0.15)
                self.assertLess(float(np.max(de)), 0.9)

                crop = detail.native_crop(self.photo, recipe, 24, 18, 60, 44)
                np.testing.assert_allclose(crop, ref[18:62, 24:84], atol=2e-6)
                if metal.available():
                    m_out, backend = preview.render(recipe, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    np.testing.assert_allclose(m_out, cpu_prev, atol=2e-4)
                    m_crop = preview.detail(recipe, self.photo, 24, 18, 60, 44, lambda: None)
                    self.assertIsNotNone(m_crop)
                    np.testing.assert_allclose(m_crop, crop, atol=3e-4)

            # Stock Lab variation builds on v3 parent and agrees between reference and preview.
            draft = stock_lab.VirtualStock.draft(stock, {'r.peak': -8.0, 'g.contrast': 12.0, 'interaction': 0.06})
            self.assertEqual(draft.revision, f'{slide_name}-v3')
            vcfg = Settings(material='reversal', slide_stock=slide_name, assist=False, virtual=draft)
            vrec = self.room.resolve(vcfg)
            self.assertEqual(Recipe.parse(vrec.as_dict()), vrec)
            vref = vrec.render(self.photo, accelerated=False)
            vcpu = preview.cpu(self.photo.rgb, vcfg, preview.prepare(vrec), lambda: None)
            np.testing.assert_allclose(vref, vcpu, atol=0.003)

            # Legacy v1 still replays live; legacy v2 is rejected cleanly instead of silently changing pixels.
            v1_cfg = Settings(material='reversal', slide_stock=slide_name, assist=False, area_grain=False)
            v1_rec = self.room.resolve(v1_cfg)
            self.assertEqual(v1_rec.as_dict()['stock_revision'], f'{slide_name}-v1')
            self.assertFalse(np.allclose(v1_rec.render(self.photo), self.room.resolve(replace(v1_cfg, area_grain=True)).render(self.photo)))

            stale_v2 = self.room.resolve(replace(v1_cfg, area_grain=True)).as_dict()
            stale_v2['renderer_sha256'] = grain_sampling.fingerprint(stock)
            stale_v2['stock_revision'] = f'{slide_name}-v2'
            with self.assertRaisesRegex(ValueError, 'different material version'):
                Recipe.parse(stale_v2)


if __name__ == '__main__':
    unittest.main()
