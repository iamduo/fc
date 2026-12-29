"""Dedicated verification tests for the 6 archival vector-PDF slide stocks.

Covers Astia 100F, Provia 400X, Fujichrome T64 (3200 K tungsten), Ektachrome E100VS,
Kodachrome 25, and Kodachrome 200 across spectral physics, tungsten balance & 85B,
Lightbox vs Lab Scan, MTF/RMS granularity hierarchy, Stock Lab, Scan workspace,
and reference/accelerated/Metal parity.
"""
from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import catalog, darkroom, metal, preview, scan, slide_stocks, slide_view, spectra as sp, stock_lab, stocks
from filmcomputer.detail import native_crop
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.slide_stocks_data import SLIDE_DATA
from filmcomputer.types import Controls, RELEASED_SLIDES, REVIEW_SLIDES, SLIDES, UNDER_REVIEW_SET

NEW_SLIDES = ('astia100f', 'provia400x', 't64', 'e100vs', 'kodachrome25', 'kodachrome200')


class ArchivalSlideStocksTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(20261227)
        img = rng.uniform(0.02, 0.88, (96, 128, 3)).astype('f')
        img[:20, :20] = 0.18
        img[24:48, 12:38] = [0.68, 0.12, 0.10]   # red
        img[24:48, 44:70] = [0.14, 0.56, 0.18]   # green
        img[24:48, 76:102] = [0.12, 0.22, 0.72]  # blue
        img[56:80, 12:38] = [0.62, 0.36, 0.26]   # warm skin
        img[56:80, 44:70] = [0.76, 0.72, 0.68]   # high-key neutral
        img[56:80, 76:102] = [0.06, 0.06, 0.06]  # deep shadow
        cls.src = cls.folder / 'slide_scene.png'
        write_image(cls.src, np.clip(img, 0.0, 1.0))
        cls.photo = load(cls.src)
        cls.room = darkroom.Darkroom(cls.photo)

    def test_catalog_registration_and_metadata(self):
        for stock in NEW_SLIDES:
            with self.subTest(stock=stock):
                self.assertIn(stock, SLIDES)
                self.assertEqual(SLIDES[stock], stock)
                self.assertIn(stock, RELEASED_SLIDES)
                self.assertNotIn(stock, REVIEW_SLIDES)
                self.assertNotIn(stock, UNDER_REVIEW_SET)
                self.assertTrue(catalog.is_archive_slide(stock))
                self.assertFalse(catalog.is_review(stock))
                self.assertTrue(catalog.is_custom(stock))
                self.assertTrue(catalog.is_slide(stock))
                self.assertFalse(catalog.is_negative(stock))
                self.assertFalse(catalog.has_one_light_enlarger(stock))
                self.assertFalse(catalog.uses_lab_timing(stock))
                self.assertIsNone(catalog.default_paper(stock))
                self.assertEqual(catalog.profile_paths(stock), {})
                self.assertEqual(slide_stocks.is_tungsten(stock), stock == 't64')

    def test_astia100f_has_gentlest_highlight_contrast(self):
        gray = np.full((1, 1, 3), 0.18, dtype=np.float32)
        hi_astia = float(catalog.forward(gray, 'astia100f', Controls(film_ev=2.0))[0, 0].mean())
        hi_provia = float(catalog.forward(gray, 'provia100f', Controls(film_ev=2.0))[0, 0].mean())
        hi_velvia50 = float(catalog.forward(gray, 'velvia50', Controls(film_ev=2.0))[0, 0].mean())
        hi_velvia100 = float(catalog.forward(gray, 'velvia100', Controls(film_ev=2.0))[0, 0].mean())
        self.assertLess(hi_astia, hi_provia - 0.08)
        self.assertLess(hi_astia, hi_velvia50 - 0.08)
        self.assertLess(hi_astia, hi_velvia100 - 0.15)
        # Mid-gray remains anchored at 0.18 in Lab Scan.
        np.testing.assert_allclose(catalog.forward(gray, 'astia100f')[0, 0], 0.18, atol=1e-6)

    def test_t64_3200k_tungsten_physics_and_85b_conversion(self):
        gray = np.full((16, 16, 3), 0.18, dtype=np.float32)
        # 1. Under unfiltered D55 daylight, 3200 K T64 renders cool cyan-blue (B > G > R).
        d55_out = catalog.forward(gray, 't64')[0, 0]
        self.assertTrue(d55_out[2] > d55_out[1] > d55_out[0], d55_out)
        self.assertGreater(d55_out[2] / d55_out[0], 5.0, d55_out)

        # 2. Wratten 85B warms daylight strongly back toward neutral.
        p_d55 = Photo(Path('d55.png'), 'a' * 64, gray, {'latitude': 'display-limited'}, 0.0)
        r_plain = darkroom.Darkroom(p_d55).resolve(
            darkroom.Settings(material='reversal', slide_stock='t64', assist=False, finish=darkroom.PLAIN)
        )
        r_85b = darkroom.Darkroom(p_d55).resolve(
            darkroom.Settings(material='reversal', slide_stock='t64', assist=False,
                              lens_filter='85B', finish=darkroom.PLAIN)
        )
        out_plain = r_plain.full_frame(p_d55)[8, 8]
        out_85b = r_85b.full_frame(p_d55)[8, 8]
        self.assertGreater(float(out_85b[0] / out_85b[2]), float(out_plain[0] / out_plain[2]) * 8.0)
        self.assertAlmostEqual(float(out_85b[0] / out_85b[1]), 1.37, delta=0.25)

        # 3. Under true 3200 K blackbody illumination (neutral 18% card in Rec.2020 daylight-gate RAW),
        # T64 reproduces neutral ~0.18 in Lab Scan.
        w_t = stocks._normalized_illuminant(stocks._TUNGSTEN_K)
        w_d55 = sp._cie()[1]
        obs2020 = sp.observer(np.ones_like(w_d55), sp.RGB_TO_XYZ)
        rgb_3200 = 0.18 * (w_t @ obs2020) / (w_d55 @ obs2020)
        raw_t = np.full((8, 8, 3), rgb_3200, dtype=np.float32)
        out_t = catalog.forward(raw_t, 't64')[0, 0]
        self.assertLess(float(np.max(out_t) - np.min(out_t)), 0.025, out_t)
        self.assertAlmostEqual(float(out_t.mean()), 0.18, delta=0.015)

        # 4. RAW One-light triggers daylight_gate on T64 without needing an enlarger.
        self.assertTrue(catalog.needs_daylight_gate('t64', one_light=True, is_raw=True))
        self.assertFalse(catalog.needs_daylight_gate('t64', one_light=False, is_raw=True))

        # 5. Promoted T64 balance_exposure keeps 3200 K reference white (not D55).
        t64_sens = catalog.process('t64').film.sensitivity
        tbl_85b = catalog.balance_exposure('t64', t64_sens, '85B')
        self.assertGreater(float(tbl_85b[tbl_85b > 0].max()), 0.5)
        exp_d55_85b = sp.expose(np.array([[0.18, 0.18, 0.18]]), tbl_85b)[0]
        # Under D55 + 85B, R/B ratio stays close to neutral (~1.3x), NOT ~5x as under D55 denom.
        self.assertLess(float(exp_d55_85b[0] / exp_d55_85b[2]), 1.8)
        self.assertGreater(float(exp_d55_85b[0] / exp_d55_85b[2]), 1.0)

        # 6. Legacy 81C preview path works for all promoted slides (including velvia50).
        for stock in ('velvia50', *NEW_SLIDES):
            r81c = self.room.resolve(darkroom.Settings(
                material='reversal', slide_stock=stock, assist=False, filter_81c=True,
                finish=darkroom.PLAIN,
            ))
            img81c, _ = preview.render(r81c, self.photo, False, lambda: None)
            ref81c = r81c.render(self.photo, accelerated=False)
            np.testing.assert_allclose(img81c, ref81c, atol=0.006, rtol=0)

    def test_e100vs_vivid_chroma_preserves_neutral_gray(self):
        gray = np.full((1, 1, 3), 0.18, dtype=np.float32)
        np.testing.assert_allclose(catalog.forward(gray, 'e100vs')[0, 0], 0.18, atol=1e-6)
        # Saturated patches should have stronger chroma separation on E100VS than E100.
        patches = np.array([
            [[0.55, 0.14, 0.12]],
            [[0.14, 0.48, 0.18]],
            [[0.14, 0.22, 0.60]],
            [[0.60, 0.42, 0.12]],
        ], dtype=np.float32)
        vs_out = catalog.forward(patches, 'e100vs')
        e100_out = catalog.forward(patches, 'reversal')
        # Compute CIE L*a*b* chroma C* on each patch to verify stronger vividness on E100VS than E100.
        def _lab_chroma(rgb):
            xyz = rgb @ sp.SRGB_TO_XYZ.T
            d65 = np.array([0.95047, 1.0, 1.08883])
            t = np.clip(xyz / d65, 0.0, None)
            f = np.where(t > (6 / 29) ** 3, np.cbrt(t), t / (3 * (6 / 29) ** 2) + 4 / 29)
            a = 500.0 * (f[..., 0] - f[..., 1])
            b = 200.0 * (f[..., 1] - f[..., 2])
            return float(np.mean(np.hypot(a, b)))
        self.assertGreater(_lab_chroma(vs_out), _lab_chroma(e100_out) + 3.5)

    def test_granularity_and_kodachrome_hierarchy(self):
        # Published 48 um RMS: Astia 7, T64 7, K25 9, Provia 400X 11, E100VS 11, K200 16.
        # Integrated 48 um aperture RMS scales with concentration_rms * grain_um.
        opt = {s: catalog.optic(s) for s in NEW_SLIDES}
        eff = {s: opt[s].concentration_rms * opt[s].grain_um for s in NEW_SLIDES}
        self.assertLess(opt['kodachrome25'].grain_um, opt['kodachrome200'].grain_um * 0.70)
        self.assertLess(eff['kodachrome25'], eff['kodachrome200'] * 0.65)
        self.assertLess(eff['astia100f'], eff['provia400x'] * 0.70)
        self.assertLess(eff['t64'], eff['e100vs'] * 0.78)
        # Kodachrome 25 captures the 122% MTF adjacency overshoot via strong inhibition.
        self.assertGreater(opt['kodachrome25'].inhibition[0], 0.20)
        # E100VS has distinct per-channel RGB scatter from 3-channel Kodak MTF data.
        self.assertGreater(opt['e100vs'].scatter_um[0], opt['e100vs'].scatter_um[1])

    def test_lightbox_scan_finish_metal_and_stock_lab_parity(self):
        grade = scan.ScanFinish(
            exposure=0.12, midtones=8.0, contrast=10.0,
            warmth=-0.10, tint=0.06, saturation=115.0,
            shadows_warmth=0.14, highlights_warmth=-0.08,
        )
        for stock in NEW_SLIDES:
            for view in ('lab_scan', 'lightbox'):
                with self.subTest(stock=stock, view=view):
                    cfg = darkroom.Settings(
                        material='reversal', slide_stock=stock, slide_view=view,
                        assist=False,
                        manual=Controls(0.18, 0.0, 0.05, -0.02),
                        lens_filter='85B' if stock == 't64' else '81B',
                        finish=darkroom.Finish(0.8, 0.6, 0.9, 36.0, 137),
                        scan=grade if view == 'lab_scan' else None,
                    )
                    recipe = self.room.resolve(cfg)
                    data = recipe.as_dict()
                    parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(data)))
                    self.assertEqual(parsed, recipe)

                    ref = recipe.render(self.photo, accelerated=False)
                    acc = recipe.render(self.photo, accelerated=True)
                    np.testing.assert_allclose(acc, ref, atol=0.006, rtol=0)
                    self.assertLess(float(np.percentile(np.abs(acc - ref), 99)), 0.004)

                    if view == 'lightbox':
                        # Lightbox is darker than Lab Scan on the same positive.
                        scan_cfg = replace(cfg, slide_view='lab_scan', scan=None)
                        scan_ref = self.room.resolve(scan_cfg).render(self.photo, accelerated=False)
                        self.assertLess(float(ref.mean()), float(scan_ref.mean()))
                    else:
                        # Scan finish matches Metal when available.
                        if metal.available():
                            gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
                            self.assertEqual(backend, 'metal')
                            np.testing.assert_allclose(gpu, acc, atol=3e-4)

                    # Native crop matches full frame identically when scan is off.
                    plain_cfg = replace(cfg, scan=None)
                    plain_rec = self.room.resolve(plain_cfg)
                    full = plain_rec.render(self.photo, accelerated=False)
                    crop = native_crop(self.photo, plain_rec, 14, 10, 64, 48)
                    np.testing.assert_allclose(crop, full[10:58, 14:78], atol=2e-6)

                    # Stock Lab virtual stock works on every archival slide.
                    draft = stock_lab.VirtualStock.draft(stock, {'r.shift': 0.08, 'g.contrast': 6.0})
                    vrec = self.room.resolve(replace(plain_cfg, virtual=draft))
                    vref = vrec.render(self.photo, accelerated=False)
                    vacc = vrec.render(self.photo, accelerated=True)
                    np.testing.assert_allclose(vacc, vref, atol=0.006, rtol=0)


if __name__ == '__main__':
    unittest.main()
