"""Verification for One-light darkroom balance and universal spectral lens filters."""
from pathlib import Path
import json
import tempfile
import unittest
import numpy as np

from filmcomputer import balance, darkroom, detail, filters, preview, stocks
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls, NEGATIVES, SLIDES


def _raw_photo(rgb, digest='a' * 64, anchor=0.0):
    return Photo(Path('synthetic.dng'), digest, np.asarray(rgb, dtype=np.float32),
                 {'latitude': 'raw', 'profile': 'daylight WB to linear Rec.2020', 'one_light': True,
                  'highlight_recovery': True, 'bayer_chroma_clean': True}, anchor)


class OneLightAndUniversalFiltersTests(unittest.TestCase):

    def test_universal_filters_on_negative_and_positive_stocks(self):
        rng = np.random.default_rng(77)
        rgb = np.clip(rng.lognormal(-2.0, 1.0, (24, 24, 3)), 0.0, 4.0).astype(np.float32)
        photo = Photo(Path('s.png'), 'b' * 64, rgb, {'latitude': 'display-limited'}, 0.0)
        room = darkroom.Darkroom(photo)
        cases = [
            ('negative', 'portra400', '80A'),
            ('negative', 'portra400', '81C'),
            ('negative', 'cinestill800t', '85B'),
            ('negative', 'cinestill800t', '81C'),
            ('original', 'portra400', '82B'),
            ('original', 'portra400', '81C'),
        ]
        for material_name, neg_stock, code in cases:
            with self.subTest(material=material_name, neg_stock=neg_stock, filter=code):
                s_bare = darkroom.Settings(
                    material=material_name, negative_stock=neg_stock,
                    assist=False, finish=darkroom.PLAIN,
                )
                s_filt = darkroom.Settings(
                    material=material_name, negative_stock=neg_stock,
                    assist=False, finish=darkroom.PLAIN,
                    filter_81c=(code == '81C'),
                    lens_filter=None if code == '81C' else code,
                )
                r_bare = room.resolve(s_bare)
                r_filt = room.resolve(s_filt)
                self.assertEqual(s_filt.active_filter, code)
                self.assertEqual(s_filt.extra_filter, code)
                self.assertNotEqual(r_bare.model, r_filt.model)
                ref = r_filt.full_frame(photo, accelerated=False)
                acc = r_filt.full_frame(photo, accelerated=True)
                bare = r_bare.full_frame(photo, accelerated=False)
                self.assertGreater(float(np.max(np.abs(ref - bare))), 1e-2)
                np.testing.assert_allclose(acc, ref, atol=2e-3, rtol=0)
                parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(r_filt.as_dict())))
                self.assertEqual(parsed.settings.active_filter, code)
                self.assertEqual(parsed.model, r_filt.model)

    def test_reversal_81c_keeps_legacy_identity(self):
        s_rev_81c = darkroom.Settings(material='reversal', slide_stock='ektachrome100', filter_81c=True)
        self.assertIsNone(s_rev_81c.extra_filter)
        self.assertTrue(s_rev_81c.filtered)
        self.assertEqual(s_rev_81c.renderer, s_rev_81c.base_renderer)
        s_rev_85b = darkroom.Settings(material='reversal', slide_stock='ektachrome100', lens_filter='85B')
        self.assertEqual(s_rev_85b.extra_filter, '85B')
        self.assertEqual(s_rev_85b.renderer, filters.model(s_rev_85b.base_renderer, '85B'))

    def test_cinestill800t_one_light_tungsten_and_85b_physics(self):
        # 1. Under direct 3200 K tungsten exposure, strict One-light enlarger prints 0.18 neutral gray!
        p_ol = balance.process('cinestill800t', one_light=True)
        d_zero = p_ol.film.develop(np.zeros((1, 3)))[0]
        seen = darkroom.material._finish(d_zero[None, :], p_ol, Controls(), np.zeros(2))[0]
        np.testing.assert_allclose(seen, [0.18, 0.18, 0.18], atol=1e-6)

        # 2. Under 5500 K D55 daylight gray: One-light unfiltered is strongly cool (B >> R),
        #    while mounting the 85B warming filter pulls it back toward warm-neutral!
        gray = np.full((12, 12, 3), 0.18, dtype=np.float32)
        photo = _raw_photo(gray)
        room = darkroom.Darkroom(photo)
        s_bal = darkroom.Settings(material='negative', negative_stock='cinestill800t', assist=False, finish=darkroom.PLAIN)
        s_ol = darkroom.Settings(material='negative', negative_stock='cinestill800t', assist=False, finish=darkroom.PLAIN, one_light=True)
        s_ol_85b = darkroom.Settings(material='negative', negative_stock='cinestill800t', assist=False, finish=darkroom.PLAIN, one_light=True, lens_filter='85B')

        r_bal = room.resolve(s_bal)
        r_ol = room.resolve(s_ol)
        r_ol_85b = room.resolve(s_ol_85b)

        img_bal = r_bal.full_frame(photo)[0, 0]
        img_ol = r_ol.full_frame(photo)[0, 0]
        img_ol_85b = r_ol_85b.full_frame(photo)[0, 0]

        # Strict one-light on D55 daylight is much cooler than 4050 K fallback lab-balanced
        self.assertGreater(img_ol[2] / max(img_ol[0], 1e-6), 8.0)
        bal_ratio = img_bal[2] / max(img_bal[0], 1e-6)
        self.assertGreater(bal_ratio, 2.0)
        self.assertLess(bal_ratio, 3.5)
        # 85B dramatically warms unfiltered D55 daylight on 800T
        self.assertGreater(img_ol_85b[0], img_ol[0] * 3.5)
        self.assertLess(img_ol_85b[2], img_ol[2] * 0.3)

        # Accelerated vs reference parity
        acc_ol = r_ol.full_frame(photo, accelerated=True)
        acc_85b = r_ol_85b.full_frame(photo, accelerated=True)
        np.testing.assert_allclose(acc_ol, r_ol.full_frame(photo), atol=1e-3, rtol=0)
        np.testing.assert_allclose(acc_85b, r_ol_85b.full_frame(photo), atol=1e-3, rtol=0)

        # Recipe round-trip omits one_light when False and preserves it when True
        self.assertNotIn('one_light', r_bal.as_dict()['settings'])
        d_ol = r_ol_85b.as_dict()
        self.assertTrue(d_ol['settings']['one_light'])
        self.assertEqual(d_ol['stock_revision'], 'cinestill800t-v7')
        parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(d_ol)))
        self.assertTrue(parsed.settings.one_light)
        self.assertEqual(parsed.settings.lens_filter, '85B')
        self.assertEqual(parsed.model, r_ol_85b.model)

    def test_one_light_requires_raw(self):
        with tempfile.TemporaryDirectory() as tmp:
            png = Path(tmp) / 'test.png'
            write_image(png, np.full((16, 16, 3), 0.18, dtype=np.float32))
            with self.assertRaises(ValueError):
                load(png, one_light=True)
            photo = load(png)
            room = darkroom.Darkroom(photo)
            with self.assertRaises(ValueError):
                room.resolve(darkroom.Settings(one_light=True))

    def test_one_light_raw_decode_differs_from_camera_wb_when_sample_available(self):
        try:
            from research.library import HOME
            sources = json.loads((HOME / '.work/cache/sources.json').read_text())
            sample = Path(sources['p02']['path'])
        except Exception:
            self.skipTest('No cached local RAW sample available')
        if not sample.is_file():
            self.skipTest('Local RAW sample file missing')
        p_cam = load(sample, edge=256, one_light=False)
        p_day = load(sample, edge=256, one_light=True)
        self.assertEqual(p_cam.digest, p_day.digest)
        self.assertFalse(p_cam.info.get('one_light', False))
        self.assertTrue(p_day.info.get('one_light', False))
        self.assertGreater(float(np.max(np.abs(p_cam.rgb - p_day.rgb))), 1e-3)

    def test_cinestill800t_lab_timing_raw_and_recipe_round_trip(self):
        # Synthetic daylight-gate RAW with a D55 scene_wb (~[1.0, 1.0, 1.0]) and tungsten scene_wb
        gray = np.full((12, 12, 3), 0.18, dtype=np.float32)
        wb_day = [0.99, 1.01, 0.92]
        wb_tung = [1.22, 0.96, 0.47]
        p_day = Photo(Path('day.dng'), 'c' * 64, gray,
                      {'latitude': 'raw', 'daylight_gate': True, 'scene_wb': wb_day,
                       'highlight_recovery': True, 'bayer_chroma_clean': True}, 0.0)
        p_tung = Photo(Path('tung.dng'), 'd' * 64, gray,
                       {'latitude': 'raw', 'daylight_gate': True, 'scene_wb': wb_tung,
                        'highlight_recovery': True, 'bayer_chroma_clean': True}, 0.0)
        s_bal = darkroom.Settings(material='negative', negative_stock='cinestill800t', assist=False, finish=darkroom.PLAIN)
        s_ol = darkroom.Settings(material='negative', negative_stock='cinestill800t', assist=False, finish=darkroom.PLAIN, one_light=True)
        r_day = darkroom.Darkroom(p_day).resolve(s_bal)
        r_ol = darkroom.Darkroom(p_day).resolve(s_ol)
        r_tung = darkroom.Darkroom(p_tung).resolve(s_bal)
        self.assertEqual(r_day.scene_wb, balance.canonical_wb(wb_day))
        self.assertIsNone(r_ol.scene_wb)
        self.assertNotEqual(r_day.model, r_ol.model)
        self.assertNotEqual(r_day.model, r_tung.model)
        # Lab Timing 40% removes 40% of the shift, so daylight balanced lies strictly between neutral and strict 3200 K One-light
        img_day = r_day.full_frame(p_day)[0, 0]
        img_ol = r_ol.full_frame(p_day)[0, 0]
        self.assertGreater(img_ol[2] / max(img_ol[0], 1e-6), img_day[2] / max(img_day[0], 1e-6))
        self.assertGreater(img_day[2] / max(img_day[0], 1e-6), 1.5)
        # Accelerated parity + recipe JSON round-trip preserves scene_wb
        np.testing.assert_allclose(r_day.full_frame(p_day, accelerated=True), r_day.full_frame(p_day), atol=1e-3, rtol=0)
        d = r_day.as_dict()
        self.assertEqual(d['scene_wb'], list(balance.canonical_wb(wb_day)))
        self.assertEqual(d['stock_revision'], 'cinestill800t-v7')
        parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(d)))
        self.assertEqual(parsed, r_day)
        # Non-RAW (no daylight_gate/scene_wb) omits scene_wb and falls back to 4050 K
        p_sdr = Photo(Path('s.png'), 'e' * 64, gray, {'latitude': 'display-limited'}, 0.0)
        r_sdr = darkroom.Darkroom(p_sdr).resolve(s_bal)
        self.assertIsNone(r_sdr.scene_wb)
        self.assertNotIn('scene_wb', r_sdr.as_dict())
        # preview.render and preview.detail accept timed recipes without raising Material changed
        frame, _ = preview.render(r_day, p_day, False, lambda: None)
        self.assertEqual(frame.shape, gray.shape)
        tile = preview.detail(r_day, p_day, 0, 0, 8, 8, lambda: None)
        if tile is not None:
            self.assertEqual(tile.shape, (8, 8, 3))
        # _scene_wb_ratio is invariant to arbitrary cam_mul/pre_mul overall scaling
        from types import SimpleNamespace
        from filmcomputer.photo import _scene_wb_ratio
        mat = np.array([[1.3426, -0.6334, -0.1177], [-0.4244, 1.2136, 0.2371], [-0.0580, 0.1303, 0.5980]])
        raw_a = SimpleNamespace(rgb_xyz_matrix=mat, camera_whitebalance=[571.0, 302.0, 586.0, 0.0],
                                daylight_whitebalance=[1.9435, 0.9360, 1.3769, 0.0])
        raw_b = SimpleNamespace(rgb_xyz_matrix=mat, camera_whitebalance=[5.71, 3.02, 5.86, 0.0],
                                daylight_whitebalance=[194.35, 93.60, 137.69, 0.0])
        wb_a, wb_b = _scene_wb_ratio(raw_a), _scene_wb_ratio(raw_b)
        self.assertEqual(wb_a, wb_b)
        self.assertNotEqual(wb_a, [1.0, 1.0, 1.0])


if __name__ == '__main__':
    unittest.main()
