"""Regression tests for the 19 Under Review negatives and 7 promoted core reversal stocks."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import balance, catalog, darkroom, derivatives, emulsions, fast, filters, material, metal, papers, preview, review, slide_stocks, stock_lab, stocks
from filmcomputer.detail import native_crop
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls, INSTANTS, LEGACY_SLIDES, MATERIALS, NEGATIVES, RELEASED_NEGATIVES, RELEASED_SLIDES, REVIEW_NEGATIVES, REVIEW_SLIDES, SLIDES, STOCKS, UNDER_REVIEW, UNDER_REVIEW_SET
from filmcomputer.versions import history, stock_revision
from filmcomputer.worker import Workspace


PROMOTED_SLIDES = ('velvia50', 'astia100f', 'provia400x', 't64', 'e100vs', 'kodachrome25', 'kodachrome200')


def _review_configs():
    configs = [dict(material='negative', negative_stock=stock) for stock in UNDER_REVIEW]
    configs.extend(dict(material='reversal', slide_stock=stock) for stock in PROMOTED_SLIDES)
    return configs


class UnderReviewStocksTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(202612)
        img = rng.uniform(0.02, 0.85, (96, 128, 3)).astype('f')
        img[:16, :16] = 0.01
        img[6:10, 6:10] = 6.0
        img[20:42, 16:42] = [0.68, 0.14, 0.11]
        img[20:42, 46:72] = [0.14, 0.56, 0.21]
        img[20:42, 76:102] = [0.16, 0.24, 0.70]
        img[48:70, 16:42] = [0.60, 0.36, 0.25]
        img[48:70, 46:72] = [0.54, 0.52, 0.16]
        img[48:70, 76:102] = [0.48, 0.19, 0.52]
        cls.src = cls.folder / 'scene.png'
        write_image(cls.src, np.clip(img, 0., 1.))
        cls.photo = load(cls.src)
        cls.room = darkroom.Darkroom(cls.photo)

    def test_all_20_released_stocks_and_19_under_review_fingerprints_unchanged(self):
        self.assertEqual(len(UNDER_REVIEW), 19)
        self.assertEqual(REVIEW_SLIDES, {})
        self.assertEqual(len(RELEASED_SLIDES), 11)
        self.assertEqual(len(STOCKS), 39)
        reg = history()
        released = (*MATERIALS, *RELEASED_SLIDES.values(), 'cinestill800t',
                    'pro400h', 'ektar100', 'vision3_250d', 'aerocolor125', 'fp100c')
        self.assertEqual(len(set(released)), 20)
        for stock in released:
            self.assertNotIn(stock, UNDER_REVIEW_SET)
            self.assertFalse(catalog.is_review(stock), stock)
            for rec in reg[stock]:
                self.assertNotEqual(rec.get('status'), 'under_review', stock)
            if catalog.is_custom(stock):
                if stock == 'cinestill800t':
                    v5 = next(r for r in reg[stock] if r['revision'] == 'cinestill800t-v5')
                    self.assertEqual(catalog.fingerprint(stock), v5['reference_sha256'], stock)
                    self.assertEqual(catalog.fingerprint(stock, accelerated=True), v5['accelerated_sha256'], stock)
                else:
                    rec = reg[stock][0]
                    self.assertEqual(catalog.fingerprint(stock), rec['reference_sha256'], stock)
                    self.assertEqual(catalog.fingerprint(stock, accelerated=True), rec['accelerated_sha256'], stock)
                    if stock in SLIDES.values():
                        box = reg[stock][-1]
                        self.assertEqual(catalog.slide_view_fingerprint(stock), box['reference_sha256'], stock)
                        self.assertEqual(catalog.slide_view_fingerprint(stock, accelerated=True), box['accelerated_sha256'], stock)
            else:
                v1 = reg[stock][0]
                self.assertEqual(material.fingerprint(stock), v1['reference_sha256'], stock)
                self.assertEqual(fast.fingerprint(stock), v1['accelerated_sha256'], stock)
        for stock in UNDER_REVIEW:
            rec = reg[stock][0]
            self.assertEqual(rec.get('status'), 'under_review', stock)
            self.assertTrue(catalog.is_review(stock), stock)
            self.assertEqual(catalog.fingerprint(stock), rec['reference_sha256'], stock)
            self.assertEqual(catalog.fingerprint(stock, accelerated=True), rec['accelerated_sha256'], stock)

    def test_all_20_anchored_monotone_jacobian_and_distinct(self):
        gray = np.full((1, 1, 3), 0.18, dtype=np.float32)
        renders = {}
        for params in _review_configs():
            cfg = darkroom.Settings(**params, assist=False, finish=darkroom.PLAIN)
            stock = cfg.stock
            with self.subTest(stock=stock):
                self.assertEqual(catalog.is_review(stock), stock not in PROMOTED_SLIDES)
                self.assertTrue(catalog.is_custom(stock))
                self.assertTrue(stock_revision(stock, cfg.base_renderer).endswith('-v1'))
                out_gray = catalog.forward(gray, stock, Controls())
                if stock in review.TUNGSTEN or slide_stocks.is_tungsten(stock):
                    # Tungsten-balanced stocks (4050 K fallback lab-balanced negative or 3200 K slide) are cool under D55 (B > G > R).
                    self.assertTrue(out_gray[0, 0, 2] > out_gray[0, 0, 1] > out_gray[0, 0, 0], (stock, out_gray[0, 0]))
                else:
                    np.testing.assert_allclose(out_gray[0, 0], np.full(3, 0.18), atol=1e-5)
                # Exposure sweep is strictly monotone in luminance.
                evs = [float(catalog.forward(gray, stock, Controls(film_ev=ev))[0, 0].mean())
                       for ev in (-2.0, -1.0, 0.0, 1.0, 2.0)]
                self.assertEqual(evs, sorted(evs), (stock, evs))
                self.assertGreater(evs[-1] - evs[0], 0.40, (stock, evs))
                # Analytic Jacobian matches finite difference.
                base_rgb = np.array([[0.38, 0.24, 0.15], [0.12, 0.45, 0.22]])
                is_neg = params['material'] == 'negative'
                c0 = Controls(0.15, -0.08 if is_neg else 0.0, 0.05, -0.03)
                j_ref = derivatives.linearize(base_rgb, stock, c0)
                eps = 1e-4
                y0 = catalog.forward(base_rgb, stock, c0)
                np.testing.assert_allclose(j_ref[0], y0, atol=1e-5)
                for idx, field in enumerate(('film_ev', 'print_ev', 'warmth', 'tint')):
                    if field == 'print_ev' and not is_neg:
                        continue
                    c_plus = replace(c0, **{field: getattr(c0, field) + eps})
                    c_minus = replace(c0, **{field: getattr(c0, field) - eps})
                    fd = (catalog.forward(base_rgb, stock, c_plus) - catalog.forward(base_rgb, stock, c_minus)) / (2 * eps)
                    np.testing.assert_allclose(j_ref[1][:, :, idx], fd, atol=2.5e-4)
                renders[stock] = self.room.resolve(cfg).full_frame(self.photo)

        # Every Under Review stock renders distinctly from every other one.
        names = list(renders)
        for i, a in enumerate(names):
            for b in names[i + 1:]:
                diff = float(np.max(np.abs(renders[a] - renders[b])))
                self.assertGreater(diff, 0.01, (a, b))

    def test_tungsten_one_light_85b_and_lab_timing(self):
        gray = np.full((16, 16, 3), 0.18, dtype=np.float32)
        wb = [1.22, 0.96, 0.47]
        p_raw = Photo(Path('raw.dng'), 'b' * 64, gray,
                      {'latitude': 'raw', 'daylight_gate': True, 'scene_wb': wb}, 0.0)
        for stock in sorted(review.TUNGSTEN):
            with self.subTest(stock=stock):
                self.assertTrue(catalog.uses_lab_timing(stock))
                self.assertTrue(catalog.has_one_light_enlarger(stock))
                self.assertEqual(catalog.default_paper(stock), 'kodak_2383')
                s_bal = darkroom.Settings(material='negative', negative_stock=stock, assist=False, finish=darkroom.PLAIN)
                s_ol = replace(s_bal, one_light=True)
                s_85b = replace(s_ol, lens_filter='85B')
                r_bal = darkroom.Darkroom(p_raw).resolve(s_bal)
                r_ol = darkroom.Darkroom(p_raw).resolve(s_ol)
                r_85b = darkroom.Darkroom(p_raw).resolve(s_85b)
                img_bal = r_bal.full_frame(p_raw)
                img_ol = r_ol.full_frame(p_raw)
                img_85b = r_85b.full_frame(p_raw)
                # Under daylight RAW, One-light is cool (B > R) and 85B warms it strongly toward neutral.
                self.assertGreater(float(img_ol[8, 8, 2]), float(img_ol[8, 8, 0]))
                self.assertGreater(float(img_85b[8, 8, 0] / img_85b[8, 8, 2]),
                                   float(img_ol[8, 8, 0] / img_ol[8, 8, 2]) * 1.8)
                # Lab Timing (40%) sits between full camera WB and One-light.
                self.assertGreater(float(img_bal[8, 8, 0] / img_bal[8, 8, 2]),
                                   float(img_ol[8, 8, 0] / img_ol[8, 8, 2]))
                # Reference vs accelerated and recipe round-trip.
                for rec in (r_bal, r_ol, r_85b):
                    acc = rec.full_frame(p_raw, accelerated=True)
                    ref = rec.full_frame(p_raw)
                    np.testing.assert_allclose(acc, ref, atol=3e-3, rtol=0)
                    parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(rec.as_dict())))
                    self.assertEqual(parsed, rec)

    def test_reference_accelerated_crop_metal_lab_tech_and_stock_lab(self):
        for params in _review_configs():
            with self.subTest(**params):
                is_neg = params['material'] == 'negative'
                cfg = darkroom.Settings(
                    **params, assist=True,
                    manual=Controls(0.15, -0.06 if is_neg else 0.0, 0.06, -0.03),
                    lens_filter='81B',
                    finish=darkroom.Finish(0.8, 0.7, 1.0, 36.0, 137),
                )
                recipe = self.room.resolve(cfg)
                data = recipe.as_dict()
                self.assertNotIn('paper', data['settings'])
                restored = darkroom.Recipe.parse(json.loads(darkroom.freeze(data)))
                self.assertEqual(restored, recipe)

                ref = recipe.render(self.photo)
                acc = recipe.render(self.photo, accelerated=True)
                crop = native_crop(self.photo, recipe, 18, 12, 64, 48)
                np.testing.assert_allclose(crop, ref[12:60, 18:82], atol=2e-6)
                np.testing.assert_allclose(acc, ref, atol=0.006, rtol=0)
                self.assertLess(float(np.percentile(np.abs(acc - ref), 99)), 0.004)

                if metal.available():
                    gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    np.testing.assert_allclose(gpu, acc, atol=2e-4)

                draft = stock_lab.VirtualStock.draft(cfg.stock, {'r.peak': -5.0, 'g.contrast': 10.0})
                vcfg = replace(cfg, assist=False, virtual=draft)
                vrec = self.room.resolve(vcfg)
                vref = vrec.render(self.photo)
                vacc = vrec.render(self.photo, accelerated=True)
                np.testing.assert_allclose(vacc, vref, atol=0.006, rtol=0)
                self.assertLess(float(np.percentile(np.abs(vacc - vref), 99)), 0.004)
                self.assertEqual(darkroom.Recipe.parse(json.loads(darkroom.freeze(vrec.as_dict()))), vrec)

    def test_worker_films_mode_and_cli_round_trip(self):
        with TemporaryDirectory() as root:
            ws = Workspace(root)
            stocks_req = [
                {'material': 'negative', 'negative_stock': 'gold200'},
                {'material': 'negative', 'negative_stock': 'superia400'},
                {'material': 'negative', 'negative_stock': 'vision3_500t'},
                {'material': 'reversal', 'slide_stock': 'velvia50'},
                {'material': 'reversal', 'slide_stock': 'astia100f'},
                {'material': 'reversal', 'slide_stock': 't64'},
                {'material': 'reversal', 'slide_stock': 'kodachrome25'},
                {'material': 'negative', 'negative_stock': 'eastman_5247'},
            ]
            reply = ws.execute({
                'mode': 'films',
                'source': str(self.src),
                'settings': {'material': 'negative', 'negative_stock': 'portra400', 'assist': False},
                'stocks': stocks_req,
            })
            self.assertTrue(reply['ok'])
            self.assertEqual(len(reply['paths']), len(stocks_req))

        cases = [
            (['--material', 'negative', '--negative-stock', 'gold200'], 'negative', 'gold200', None),
            (['--material', 'negative', '--negative-stock', 'superia400', '--paper', 'endura'], 'negative', 'superia400', 'endura'),
            (['--material', 'negative', '--negative-stock', 'vision3_500t'], 'negative', 'vision3_500t', None),
            (['--material', 'reversal', '--slide-stock', 'velvia50', '--filter-81c'], 'reversal', None, None),
            (['--material', 'reversal', '--slide-stock', 'astia100f'], 'reversal', None, None),
            (['--material', 'reversal', '--slide-stock', 't64', '--filter', '85B'], 'reversal', None, None),
            (['--material', 'reversal', '--slide-stock', 'e100vs', '--slide-view', 'lightbox'], 'reversal', None, None),
            (['--material', 'negative', '--negative-stock', 'eastman_5247', '--paper', 'lab_scan_m'], 'negative', 'eastman_5247', 'lab_scan_m'),
        ]
        for idx, (flags, mat, neg, paper) in enumerate(cases):
            out = self.folder / f'review-cli-{idx}.png'
            subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(out), *flags, '--plain'],
                           check=True, capture_output=True)
            sidecar = json.loads(Path(str(out) + '.film.json').read_text())
            self.assertEqual(sidecar['settings']['material'], mat)
            if neg is not None:
                self.assertEqual(sidecar['settings']['negative_stock'], neg)
            if paper is not None:
                self.assertEqual(sidecar['settings']['paper'], paper)
            else:
                self.assertNotIn('paper', sidecar['settings'])
            darkroom.Recipe.parse(sidecar)
