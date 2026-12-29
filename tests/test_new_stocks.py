"""Regression tests for Pro 400H, Ektar 100, Vision3 250D, Aerocolor IV 125, and FP-100C."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import darkroom, derivatives, emulsions, fast, material, metal, papers, preview, stock_lab, stocks
from filmcomputer.detail import native_crop
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls, FAMILIES, INSTANTS, MATERIALS, NEGATIVES, RELEASED_SLIDES, SLIDES, STOCKS
from filmcomputer.versions import history, stock_revision
from filmcomputer.worker import Workspace


NEW_CONFIGS = [
    dict(material='negative', negative_stock='pro400h'),
    dict(material='negative', negative_stock='ektar100'),
    dict(material='negative', negative_stock='vision3_250d'),
    dict(material='negative', negative_stock='aerocolor125'),
    dict(material='instant', instant_stock='fp100c'),
]


class NewStocksTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(7711)
        img = rng.uniform(0.02, 0.85, (112, 160, 3)).astype('f')
        img[:20, :20] = 0.01
        img[8:12, 8:12] = 6.0
        # Distinct saturated color patches so every stock renders uniquely.
        img[24:48, 20:52] = [0.65, 0.14, 0.12]
        img[24:48, 56:88] = [0.14, 0.55, 0.22]
        img[24:48, 92:124] = [0.16, 0.24, 0.68]
        img[52:76, 20:52] = [0.58, 0.36, 0.26]
        cls.src = cls.folder / 'scene.png'
        write_image(cls.src, np.clip(img, 0., 1.))
        cls.photo = load(cls.src)
        cls.room = darkroom.Darkroom(cls.photo)

    def test_existing_eight_stock_hashes_and_materials_unchanged(self):
        self.assertEqual(MATERIALS, ('neutral', 'negative', 'reversal', 'original'))
        self.assertIn('instant', FAMILIES)
        self.assertEqual(INSTANTS, {'fp100c': 'fp100c'})
        reg = history()
        existing = (*MATERIALS, *RELEASED_SLIDES.values(), 'cinestill800t')
        for stock in existing:
            self.assertIn(stock, STOCKS)
            rec = reg[stock][-1]
            if stock == 'cinestill800t':
                v5 = next(r for r in reg[stock] if r['revision'] == 'cinestill800t-v5')
                v6 = next(r for r in reg[stock] if r['revision'] == 'cinestill800t-v6')
                v7 = next(r for r in reg[stock] if r['revision'] == 'cinestill800t-v7')
                self.assertEqual(stocks.fingerprint(stock), v5['reference_sha256'])
                self.assertEqual(stocks.fingerprint(stock, accelerated=True), v5['accelerated_sha256'])
                self.assertTrue(v6['reference_sha256'])
                from filmcomputer import negative_fidelity
                self.assertEqual(
                    negative_fidelity.model(stocks.fingerprint(stock), asymmetric_dir=True, two_pop_grain=True,
                                            highlight_recovery=True, bayer_chroma_clean=True),
                    v7['reference_sha256'],
                )
                self.assertEqual(
                    negative_fidelity.model(stocks.fingerprint(stock, accelerated=True), asymmetric_dir=True,
                                            two_pop_grain=True, highlight_recovery=True, bayer_chroma_clean=True,
                                            accelerated=True),
                    v7['accelerated_sha256'],
                )
            else:
                v1 = reg[stock][0]
                self.assertEqual(material.fingerprint(stock), v1['reference_sha256'], stock)
                self.assertEqual(fast.fingerprint(stock), v1['accelerated_sha256'], stock)
            self.assertEqual(emulsions.fingerprint(stock),
                             stocks.fingerprint(stock) if stock == 'cinestill800t' else material.fingerprint(stock))

    def test_new_stocks_registered_anchored_and_distinct(self):
        gray = np.full((1, 1, 3), 0.18, dtype=np.float32)
        renders = {}
        for params in NEW_CONFIGS:
            cfg = darkroom.Settings(**params, assist=False, finish=darkroom.PLAIN)
            stock = cfg.stock
            with self.subTest(stock=stock):
                self.assertIn(stock, STOCKS)
                self.assertTrue(emulsions.is_custom(stock))
                expected_suffix = '-v2' if params['material'] == 'negative' else '-v1'
                self.assertTrue(stock_revision(stock, cfg.base_renderer).endswith(expected_suffix))
                out_gray = emulsions.forward(gray, stock, Controls())
                np.testing.assert_allclose(out_gray[0, 0], np.full(3, 0.18), atol=1e-5)
                # Exposure sweep is monotone in luminance.
                evs = [float(emulsions.forward(gray, stock, Controls(film_ev=ev))[0, 0].mean())
                       for ev in (-2.0, -1.0, 0.0, 1.0, 2.0)]
                self.assertEqual(evs, sorted(evs))
                self.assertGreater(evs[-1] - evs[0], 0.45)
                # Analytic Jacobian matches finite difference.
                base_rgb = np.array([[0.38, 0.24, 0.15], [0.12, 0.45, 0.22]])
                c0 = Controls(0.15, -0.08 if params['material'] == 'negative' else 0.0, 0.05, -0.03)
                j_ref = derivatives.linearize(base_rgb, stock, c0)
                eps = 1e-4
                y0 = emulsions.forward(base_rgb, stock, c0)
                np.testing.assert_allclose(j_ref[0], y0, atol=1e-5)
                for idx, field in enumerate(('film_ev', 'print_ev', 'warmth', 'tint')):
                    if field == 'print_ev' and params['material'] != 'negative':
                        continue
                    c_plus = replace(c0, **{field: getattr(c0, field) + eps})
                    c_minus = replace(c0, **{field: getattr(c0, field) - eps})
                    fd = (emulsions.forward(base_rgb, stock, c_plus) - emulsions.forward(base_rgb, stock, c_minus)) / (2 * eps)
                    np.testing.assert_allclose(j_ref[1][:, :, idx], fd, atol=2e-4)
                renders[stock] = self.room.resolve(cfg).full_frame(self.photo)

        # Every new stock renders distinctly from every other new stock and from Portra 400.
        renders['negative'] = self.room.resolve(
            darkroom.Settings(material='negative', assist=False, finish=darkroom.PLAIN)
        ).full_frame(self.photo)
        names = list(renders)
        for i, a in enumerate(names):
            for b in names[i + 1:]:
                diff = float(np.max(np.abs(renders[a] - renders[b])))
                self.assertGreater(diff, 0.03, (a, b))

    def test_native_default_outputs(self):
        expected = {
            'negative': 'endura',
            'cinestill800t': 'endura',
            'pro400h': 'crystal_archive',
            'ektar100': 'endura',
            'vision3_250d': 'kodak_2383',
            'aerocolor125': 'lab_scan_m',
        }
        for stock, pcode in expected.items():
            self.assertEqual(papers.default_paper(stock), pcode)
            self.assertEqual(len(papers.alt_codes(stock)), 3)
            self.assertNotIn(pcode, papers.alt_codes(stock))
        self.assertTrue(papers.uses_scanner('aerocolor125', None))
        self.assertFalse(papers.uses_scanner('aerocolor125', 'endura'))
        self.assertFalse(papers.uses_scanner('vision3_250d', None))
        self.assertTrue(papers.uses_scanner('vision3_250d', 'lab_scan_m'))
        self.assertIsNone(papers.default_paper('fp100c'))

    def test_reference_accelerated_crop_metal_lab_tech_and_stock_lab(self):
        for params in NEW_CONFIGS:
            with self.subTest(**params):
                cfg = darkroom.Settings(
                    **params, assist=True,
                    manual=Controls(0.18, -0.05 if params['material'] == 'negative' else 0.0, 0.08, -0.03),
                    lens_filter='81B',
                    finish=darkroom.Finish(0.8, 0.7, 1.0, 36.0, 137),
                )
                recipe = self.room.resolve(cfg)
                data = recipe.as_dict()
                self.assertNotIn('paper', data['settings'])
                if params['material'] == 'instant':
                    self.assertNotIn('instant_stock', data['settings'])
                restored = darkroom.Recipe.parse(json.loads(darkroom.freeze(data)))
                self.assertEqual(restored, recipe)

                ref = recipe.render(self.photo)
                acc = recipe.render(self.photo, accelerated=True)
                crop = native_crop(self.photo, recipe, 20, 14, 72, 54)
                np.testing.assert_allclose(crop, ref[14:68, 20:92], atol=2e-6)
                tol = 0.02 if papers.uses_scanner(cfg.stock, cfg.active_paper) else 0.005
                np.testing.assert_allclose(acc, ref, atol=tol, rtol=0)
                self.assertLess(float(np.percentile(np.abs(acc - ref), 99)), 0.004)

                if metal.available():
                    gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    np.testing.assert_allclose(gpu, acc, atol=2e-4)

                # Stock Lab variation
                draft = stock_lab.VirtualStock.draft(cfg.stock, {'r.peak': -6.0, 'g.contrast': 12.0})
                vcfg = replace(cfg, assist=False, virtual=draft)
                vrec = self.room.resolve(vcfg)
                vref = vrec.render(self.photo)
                vacc = vrec.render(self.photo, accelerated=True)
                np.testing.assert_allclose(vacc, vref, atol=tol, rtol=0)
                self.assertLess(float(np.percentile(np.abs(vacc - vref), 99)), 0.004)
                vdata = vrec.as_dict()
                self.assertEqual(darkroom.Recipe.parse(json.loads(darkroom.freeze(vdata))), vrec)

    def test_worker_films_mode_resets_paper_and_supports_instant(self):
        with TemporaryDirectory() as root:
            ws = Workspace(root)
            # Active edit is Portra 400 with Kodak 2383 override; film sheet should
            # preview each candidate in its own native default output.
            stocks_req = [
                {'material': 'negative', 'negative_stock': 'pro400h'},
                {'material': 'negative', 'negative_stock': 'ektar100'},
                {'material': 'negative', 'negative_stock': 'vision3_250d'},
                {'material': 'negative', 'negative_stock': 'aerocolor125'},
                {'material': 'instant', 'instant_stock': 'fp100c'},
            ]
            reply = ws.execute({
                'mode': 'films',
                'source': str(self.src),
                'settings': {
                    'material': 'negative', 'negative_stock': 'portra400',
                    'paper': 'kodak_2383', 'assist': False,
                },
                'stocks': stocks_req,
            })
            self.assertTrue(reply['ok'])
            self.assertEqual(len(reply['paths']), len(stocks_req))
            for p in reply['paths']:
                self.assertTrue(Path(p).is_file())

            # Stock Lab request on Instant FP-100C
            lab_reply = ws.execute({
                'mode': 'lab',
                'source': str(self.src),
                'settings': {'material': 'instant', 'instant_stock': 'fp100c', 'assist': False},
                'changes': {'r.peak': -4.0},
                'axis': 'r.peak',
            })
            self.assertTrue(lab_reply['ok'])
            self.assertEqual(len(lab_reply['paths']), len(lab_reply['values']))

    def test_cli_round_trip_for_new_stocks_and_instant(self):
        cases = [
            (['--material', 'negative', '--negative-stock', 'pro400h'], 'negative', 'pro400h', None),
            (['--material', 'negative', '--negative-stock', 'ektar100', '--paper', 'kodak_2383'], 'negative', 'ektar100', 'kodak_2383'),
            (['--material', 'negative', '--negative-stock', 'vision3_250d'], 'negative', 'vision3_250d', None),
            (['--material', 'negative', '--negative-stock', 'aerocolor125', '--paper', 'endura'], 'negative', 'aerocolor125', 'endura'),
            (['--material', 'instant', '--instant-stock', 'fp100c'], 'instant', None, None),
        ]
        for idx, (flags, mat, neg, paper) in enumerate(cases):
            out = self.folder / f'new-cli-{idx}.png'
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
            # Replay sidecar cleanly.
            darkroom.Recipe.parse(sidecar)
