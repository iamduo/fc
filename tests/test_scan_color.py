"""Milestone 3 tests: Slide Color — global warmth/tint, neutral sampler, suggested balance,
3-way tonal color, saturation, 4 color treatments, and full reversal stock/version/variant coverage."""
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import colour
import numpy as np

from filmcomputer import metal, preview, scan, scan_render, scan_tools, spectra, stock_lab, variants
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls, SLIDES
from filmcomputer.worker import Workspace


class ScanMilestone3ColorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        # Rich test chart: cyan-cast shade, warm golden sunset highlight, neutral steps, skin, red fabric, foliage, sky
        img = np.zeros((96, 128, 3), dtype=np.float32)
        ramp = np.linspace(0.02, 0.90, 128, dtype=np.float32)
        img[:24, :] = ramp[None, :, None]                           # Neutral ramp
        img[24:48, :64] = np.array([0.055, 0.088, 0.115], 'f')      # Cyan shadow cast
        img[24:48, 64:] = np.array([0.82, 0.46, 0.18], 'f')         # Warm sunset highlight
        img[48:72, :32] = np.array([0.45, 0.27, 0.19], 'f')         # Skin tone
        img[48:72, 32:64] = np.array([0.55, 0.07, 0.06], 'f')       # Red fabric
        img[48:72, 64:96] = np.array([0.11, 0.30, 0.09], 'f')       # Foliage
        img[48:72, 96:] = np.array([0.14, 0.32, 0.65], 'f')         # Blue sky
        img[72:, :64] = np.array([0.24, 0.27, 0.31], 'f')           # Cool-tinted gray patch for neutral sampling
        img[72:, 64:] = np.array([0.99, 0.99, 0.99], 'f')           # Clipped white patch
        cls.src = cls.folder / 'color_scene.png'
        write_image(cls.src, img)
        cls.photo = load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_tonal_weights_sum_to_one_continuous_and_order_independent(self):
        ts = np.linspace(0.0, 1.0, 257, dtype=np.float64)
        ys = ts * ts
        for sh_end, hi_start, feather in ((0.30, 0.70, 0.15), (0.20, 0.50, 0.25), (0.45, 0.55, 0.30)):
            f = scan.ScanFinish(shadow_end=sh_end, highlight_start=hi_start, feather=feather)
            w_sh, w_mid, w_hi = scan.tonal_weights_array(ys, f)
            np.testing.assert_allclose(w_sh + w_mid + w_hi, 1.0, atol=1e-12)
            self.assertTrue(np.all((w_sh >= 0) & (w_mid >= 0) & (w_hi >= 0)))
            # Continuous in perceptual lightness space
            self.assertLess(float(np.max(np.abs(np.diff(w_sh)))), 0.03)
            self.assertLess(float(np.max(np.abs(np.diff(w_hi)))), 0.03)

        # Correct cyan cast in shadows while protecting warm sunset highlights
        shade = np.array([[[0.032, 0.052, 0.072], [0.80, 0.45, 0.18]]], dtype=np.float32)
        base = scan.apply_scan_reference(shade, scan.IDENTITY)
        fixed = scan.apply_scan_reference(shade, scan.ScanFinish(shadows_warmth=0.45, shadows_tint=0.10))
        # Shade moved strongly warmer (R/B ratio increased >25%)
        self.assertGreater(float(fixed[0, 0, 0] / fixed[0, 0, 2]), float(base[0, 0, 0] / base[0, 0, 2]) * 1.25)
        # Sunset highlight barely changed (< 0.005 max channel shift)
        self.assertLess(float(np.max(np.abs(fixed[0, 1] - base[0, 1]))), 0.005)

        # Order independence: identical ScanFinish values yield bit-identical pixels
        f_a = scan.ScanFinish(shadows_warmth=0.25, midtones_tint=-0.12, highlights_warmth=-0.18)
        f_b = replace(replace(replace(scan.IDENTITY, highlights_warmth=-0.18), midtones_tint=-0.12), shadows_warmth=0.25)
        np.testing.assert_array_equal(
            scan.apply_scan_reference(self.photo.rgb, f_a),
            scan.apply_scan_reference(self.photo.rgb, f_b),
        )

    def test_saturation_grayscale_neutral_ramp_and_color_treatments(self):
        ramp = np.linspace(0.01, 0.95, 65, dtype=np.float32)
        gray = np.broadcast_to(ramp[None, :, None], (4, 65, 3)).copy()
        # Neutral ramp stays neutral at high saturation when balance is zero
        sat_gray = scan.apply_scan_reference(gray, scan.ScanFinish(saturation=180.0))
        np.testing.assert_allclose(sat_gray[..., 0], sat_gray[..., 1], atol=1e-6)
        np.testing.assert_allclose(sat_gray[..., 1], sat_gray[..., 2], atol=1e-6)

        # 0% saturation yields exact grayscale on colored input
        desat = scan.apply_scan_reference(self.photo.rgb, scan.ScanFinish(saturation=0.0))
        np.testing.assert_allclose(desat[..., 0], desat[..., 1], atol=1e-6)
        np.testing.assert_allclose(desat[..., 1], desat[..., 2], atol=1e-6)

        # All 4 Color Treatments: 0% restores entry exactly; tone remains untouched
        entry = scan.ScanFinish(exposure=0.25, contrast=18.0, warmth=0.04)
        self.assertEqual(set(scan.COLOR_TREATMENTS), {'original', 'clean_neutrals', 'warm_portrait', 'vivid_color'})
        for tid in scan.COLOR_TREATMENTS:
            self.assertEqual(scan.apply_color_treatment(entry, tid, 0.0), entry)
            full = scan.apply_color_treatment(entry, tid, 1.0)
            self.assertEqual(full.exposure, entry.exposure)
            self.assertEqual(full.contrast, entry.contrast)
            half = scan.apply_color_treatment(entry, tid, 0.5)
            self.assertAlmostEqual(half.saturation, 0.5 * (entry.saturation + full.saturation), places=6)

    def test_neutral_sampler_convergence_rejection_and_limits(self):
        # Cool-cast gray patch -> Full neutralizes near gray
        cool = np.full((64, 64, 3), [0.22, 0.25, 0.31], dtype=np.float32)
        res = scan_tools.sample_neutral(cool, 0.5, 0.5)
        self.assertTrue(res['ok'])
        self.assertFalse(res['limited'])
        balanced = scan.apply_scan_reference(
            cool, scan.ScanFinish(warmth=res['full']['warmth'], tint=res['full']['tint'])
        )
        mean_after = balanced.mean(axis=(0, 1))
        self.assertLess(float(np.max(mean_after) - np.min(mean_after)), 0.008)

        # Already neutral patch stays neutral (~0 correction)
        neutral = np.full((64, 64, 3), 0.25, dtype=np.float32)
        res_n = scan_tools.sample_neutral(neutral, 0.5, 0.5)
        self.assertTrue(res_n['ok'])
        self.assertAlmostEqual(res_n['full']['warmth'], 0.0, places=2)
        self.assertAlmostEqual(res_n['full']['tint'], 0.0, places=2)

        # Extreme cast flags limited=True and clamps safely
        extreme = np.full((64, 64, 3), [0.10, 0.25, 0.55], dtype=np.float32)
        res_ext = scan_tools.sample_neutral(extreme, 0.5, 0.5)
        self.assertTrue(res_ext['ok'])
        self.assertTrue(res_ext['limited'])
        self.assertEqual(res_ext['full']['warmth'], 0.60)

        # Reject dark, clipped, and tiny patches with explicit reasons
        dark = np.full((64, 64, 3), 0.004, dtype=np.float32)
        self.assertFalse(scan_tools.sample_neutral(dark, 0.5, 0.5)['ok'])
        clipped = np.full((64, 64, 3), 0.99, dtype=np.float32)
        self.assertFalse(scan_tools.sample_neutral(clipped, 0.5, 0.5)['ok'])
        tiny = np.full((2, 2, 3), 0.25, dtype=np.float32)
        self.assertFalse(scan_tools.sample_neutral(tiny, 0.5, 0.5)['ok'])

    def test_suggested_balance_on_cast_mixed_and_sunset(self):
        # Uniform moderate cool cast -> suggests warming neutral
        cool = np.full((96, 96, 3), [0.22, 0.25, 0.29], dtype=np.float32)
        s_cool = scan_tools.suggest_balance(cool)
        self.assertFalse(s_cool['withheld'])
        neut = next(c for c in s_cool['candidates'] if c['id'] == 'neutral')
        self.assertTrue(neut['available'])
        self.assertGreater(neut['warmth'], 0.15)

        # Mixed illumination (warm left half, cool right half) -> withheld!
        mixed = np.empty((96, 96, 3), dtype=np.float32)
        mixed[:, :48] = [0.34, 0.26, 0.20]
        mixed[:, 48:] = [0.20, 0.26, 0.34]
        s_mixed = scan_tools.suggest_balance(mixed)
        self.assertTrue(s_mixed['withheld'])
        self.assertTrue(len(s_mixed['reason']) > 0)
        orig = next(c for c in s_mixed['candidates'] if c['id'] == 'original')
        self.assertTrue(orig['available'])

        # Dominant sunset/neon (no neutral pixels) -> withheld!
        sunset = np.full((96, 96, 3), [0.75, 0.24, 0.08], dtype=np.float32)
        s_sun = scan_tools.suggest_balance(sunset)
        self.assertTrue(s_sun['withheld'])

    def test_all_reversal_stocks_versions_virtual_and_independent_e100_variants(self):
        color_scan = scan.ScanFinish(
            midtones=18.0, contrast=12.0,
            warmth=0.06, tint=-0.04, saturation=115.0,
            shadows_warmth=0.22, shadows_tint=0.08,
            midtones_warmth=-0.05, highlights_warmth=-0.10, highlights_tint=0.04,
            shadow_end=0.28, highlight_start=0.68, feather=0.14,
        )
        # All 5 reversal stocks (released + Under Review Velvia 50)
        for slide_key in SLIDES:
            with self.subTest(slide=slide_key):
                cfg = Settings('reversal', False, slide_stock=slide_key, slide_view='lab_scan',
                               finish=Finish(0.7, 0.6, 0.8, 36.0, 21), scan=color_scan)
                rec = self.room.resolve(cfg)
                self.assertEqual(rec.as_dict()['schema'], 'filmcomputer.photo.2')
                ref = rec.render(self.photo, accelerated=False)
                acc = rec.render(self.photo, accelerated=True)
                def lab(im): return colour.XYZ_to_Lab(im @ spectra.SRGB_TO_XYZ.T)
                self.assertLess(float(np.percentile(colour.delta_E(lab(acc), lab(ref)), 95)), 0.18)
                if metal.available():
                    gpu, backend = preview.render(rec, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    np.testing.assert_allclose(gpu, acc, atol=2.5e-4, rtol=0)

        # Stock Lab virtual slide + point grain + stock grain versions
        virt = stock_lab.VirtualStock.draft('reversal', {'g.contrast': 10.0, 'b.dye': -5.0})
        for extra in (
            dict(virtual=virt),
            dict(area_grain=False),
            dict(stock_grain=True),
        ):
            cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                           scan=color_scan, **extra)
            rec = self.room.resolve(cfg)
            out = rec.render(self.photo, accelerated=True)
            self.assertTrue(np.all(np.isfinite(out)))

        # All installed Independent E100 v2 variants
        for entry in variants.available():
            with self.subTest(variant=entry['id']):
                cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                               stock_variant=entry['id'], scan=color_scan)
                rec = self.room.resolve(cfg)
                base_rec = self.room.resolve(replace(cfg, scan=None))
                out = rec.render(self.photo, accelerated=True)
                base_out = base_rec.render(self.photo, accelerated=True)
                self.assertTrue(np.all(np.isfinite(out)))
                self.assertGreater(float(np.max(np.abs(out - base_out))), 0.02)
                # 1:1 native detail crop matches full frame
                crop = scan_render.render_native_crop(self.photo, rec, 12, 10, 48, 36)
                np.testing.assert_allclose(crop, out[10:46, 12:60], atol=2e-4, rtol=0)

    def test_worker_sample_neutral_suggest_balance_and_tonal_mask(self):
        desk = Workspace(self.folder)
        cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan')
        saved = self.room.resolve(cfg).as_dict()
        # Sample cool-gray patch at bottom-left (0.25, 0.85)
        r_samp = desk.execute(dict(source=str(self.src), mode='scan_sample_neutral',
                                   point=[0.25, 0.85], settings=saved['settings']))
        self.assertTrue(r_samp['sample']['ok'])
        self.assertGreater(r_samp['sample']['full']['warmth'], 0.05)

        # Suggested balance returns 4 candidate proof images
        r_sug = desk.execute(dict(source=str(self.src), mode='scan_suggest_balance',
                                  settings=saved['settings'], linear_surface=True))
        self.assertEqual(len(r_sug['paths']), 4)
        self.assertEqual([c['id'] for c in r_sug['suggestion']['candidates']],
                         ['original', 'neutral', 'warmer', 'cooler'])

        # Tonal mask overlay renders cleanly without modifying recipe
        r_mask = desk.execute(dict(source=str(self.src), mode='current', edge=128,
                                   settings=saved['settings'], tonal_mask='shadows', linear_surface=True))
        self.assertEqual(len(r_mask['paths']), 1)


if __name__ == '__main__':
    unittest.main()
