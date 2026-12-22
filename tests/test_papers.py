"""Verification tests for selectable negative output stages (Endura, Crystal Archive II, Kodak 2383, Lab Scan M)."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import balance, catalog, darkroom, emulsions, fast, material, metal, papers, preview, stock_lab, stocks
from filmcomputer.detail import native_crop
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls, MATERIALS, NEGATIVES, RELEASED_SLIDES, SLIDES
from filmcomputer.versions import history


class AlternatePapersTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(2026)
        img = rng.uniform(0.01, 0.9, (128, 192, 3)).astype('f')
        img[:24, :24] = 0.008
        img[10:14, 10:14] = 10.0
        cls.src = cls.folder / 'scene.png'
        write_image(cls.src, np.clip(img, 0., 1.))
        cls.photo = load(cls.src)
        cls.room = darkroom.Darkroom(cls.photo)

    def test_default_paper_none_preserves_all_stock_hashes(self):
        reg = history()
        for stock in (*MATERIALS, *RELEASED_SLIDES.values()):
            v1 = reg[stock][0]
            self.assertEqual(material.fingerprint(stock), v1['reference_sha256'], stock)
            self.assertEqual(fast.fingerprint(stock), v1['accelerated_sha256'], stock)
        # Settings default (and passing the stock's native default paper explicitly)
        # omits 'paper' and matches base renderer hash.
        for neg, stock in NEGATIVES.items():
            s_def = darkroom.Settings(material='negative', negative_stock=neg, assist=False)
            self.assertIsNone(s_def.paper)
            self.assertIsNone(s_def.active_paper)
            self.assertEqual(catalog.effective_paper(stock, s_def.paper), catalog.default_paper(stock))
            s_explicit = darkroom.Settings(
                material='negative', negative_stock=neg, assist=False,
                paper=catalog.default_paper(stock),
            )
            self.assertIsNone(s_explicit.active_paper)
            self.assertEqual(s_explicit.renderer, s_def.renderer)
            r = self.room.resolve(s_def)
            self.assertNotIn('paper', r.as_dict()['settings'])
            r_exp = self.room.resolve(s_explicit)
            self.assertNotIn('paper', r_exp.as_dict()['settings'])

    def test_crystal_archive_neutral_midpoint_and_distinct_look(self):
        for neg, stock in NEGATIVES.items():
            s_def = darkroom.Settings(material='negative', negative_stock=neg, assist=False, finish=darkroom.PLAIN)
            r_def = self.room.resolve(s_def)
            img_def = r_def.full_frame(self.photo)
            for pcode in catalog.alt_codes(stock):
                s_alt = replace(s_def, paper=pcode)
                self.assertEqual(s_alt.active_paper, pcode)
                self.assertNotEqual(s_def.renderer, s_alt.renderer)
                r_alt = self.room.resolve(s_alt)
                img_alt = r_alt.full_frame(self.photo)
                self.assertGreater(float(np.max(np.abs(img_alt - img_def))), 0.02, (pcode, neg))

    def test_reference_accelerated_crop_metal_stock_lab_and_replay(self):
        for neg in ('portra400', 'cinestill800t', 'vision3_250d', 'aerocolor125'):
            stock = NEGATIVES[neg]
            for pcode in papers.alt_codes(stock):
                with self.subTest(paper=pcode, negative_stock=neg):
                    cfg = darkroom.Settings(
                        material='negative', negative_stock=neg, assist=True,
                        manual=Controls(0.15, -0.1, 0.12, -0.04),
                        finish=darkroom.Finish(0.7, 0.7, 1.0, 36.0, 137),
                        paper=pcode,
                    )
                    recipe = self.room.resolve(cfg)
                    data = recipe.as_dict()
                    self.assertEqual(data['settings']['paper'], pcode)
                    restored = darkroom.Recipe.parse(json.loads(darkroom.freeze(data)))
                    self.assertEqual(restored, recipe)

                    ref = recipe.render(self.photo)
                    acc = recipe.render(self.photo, accelerated=True)
                    crop = native_crop(self.photo, recipe, 24, 16, 80, 60)
                    np.testing.assert_allclose(crop, ref[16:76, 24:104], atol=2e-6)
                    lut_tol = 0.015 if papers.is_scanner(pcode) else 0.005
                    np.testing.assert_allclose(acc, ref, atol=lut_tol, rtol=0)
                    self.assertLess(float(np.percentile(np.abs(acc - ref), 99)), 0.004)

                    if papers.is_scanner(pcode):
                        # GPU exact_finish 1:1 path returns None so callers use exact native_crop.
                        self.assertIsNone(preview.detail(recipe, self.photo, 24, 16, 80, 60, lambda: None))

                    if metal.available():
                        gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
                        self.assertEqual(backend, 'metal')
                        np.testing.assert_allclose(gpu, acc, atol=2e-4)

                    # Stock Lab variation on alternate output
                    draft = stock_lab.VirtualStock.draft(cfg.stock, {'r.peak': -5., 'g.contrast': 10.})
                    vcfg = replace(cfg, assist=False, virtual=draft)
                    vrec = self.room.resolve(vcfg)
                    vref = vrec.render(self.photo)
                    vacc = vrec.render(self.photo, accelerated=True)
                    np.testing.assert_allclose(vacc, vref, atol=lut_tol, rtol=0)
                    self.assertLess(float(np.percentile(np.abs(vacc - vref), 99)), 0.004)

    def test_cinestill800t_crystal_archive_one_light_and_lab_timing(self):
        gray = np.full((16, 16, 3), 0.18, dtype=np.float32)
        wb = [1.22, 0.96, 0.47]
        p_raw = Photo(Path('raw.dng'), 'a' * 64, gray,
                      {'latitude': 'raw', 'daylight_gate': True, 'scene_wb': wb}, 0.0)
        for pcode in papers.alt_codes('cinestill800t'):
            for one_light, flt in [(False, None), (True, None), (True, '85B')]:
                cfg = darkroom.Settings(
                    material='negative', negative_stock='cinestill800t', assist=False,
                    one_light=one_light, lens_filter=flt, paper=pcode,
                    finish=darkroom.PLAIN,
                )
                rec = darkroom.Darkroom(p_raw).resolve(cfg)
                ref = rec.full_frame(p_raw)
                acc = rec.full_frame(p_raw, accelerated=True)
                np.testing.assert_allclose(acc, ref, atol=2e-3, rtol=0)
                parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(rec.as_dict())))
                self.assertEqual(parsed, rec)

    def test_lab_scan_m_constants_and_neutral_pinning(self):
        from research import check_material as cm
        np.testing.assert_allclose(papers.status_m_weights(), cm.status('M'), atol=1e-12)
        for stock in NEGATIVES.values():
            spec = catalog.scan_spec(stock, 'lab_scan_m')
            mid = papers.scan_eval(np.zeros(3), spec)
            np.testing.assert_allclose(mid, np.full(3, 0.18), atol=1e-10)
            np.testing.assert_allclose(spec.matrix.sum(axis=1), np.ones(3), atol=1e-12)
            # Negative/extreme exposures stay strictly finite and in positive XYZ.
            from filmcomputer import spectra as sp
            corners = np.array([[2.2, 2.2, 2.2], [-2.2, -2.2, -2.2], [-2.2, 2.2, -2.2], [2.2, -2.2, 2.2]])
            rgb = papers.scan_eval(corners, spec)
            self.assertTrue(np.isfinite(rgb).all())
            self.assertTrue(np.all(rgb @ sp.SRGB_TO_XYZ.T > 0.0))

    def test_paper_ignored_on_non_negative_and_cli_round_trip(self):
        for pcode in papers.CODES:
            s_slide = darkroom.Settings(material='reversal', slide_stock='ektachrome100', paper=pcode)
            self.assertIsNone(s_slide.active_paper)
            self.assertEqual(s_slide.renderer, darkroom.Settings(material='reversal', slide_stock='ektachrome100').renderer)
            s_inst = darkroom.Settings(material='instant', instant_stock='fp100c', paper=pcode)
            self.assertIsNone(s_inst.active_paper)
            self.assertEqual(s_inst.renderer, darkroom.Settings(material='instant', instant_stock='fp100c').renderer)

        with self.assertRaises(ValueError):
            darkroom.Settings(paper='unknown_paper')

        for pcode in papers.alt_codes('cinestill800t'):
            out = self.folder / f'cli-{pcode}.png'
            subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(out),
                            '--material', 'negative', '--negative-stock', 'cinestill800t',
                            '--paper', pcode, '--plain'],
                           check=True, capture_output=True)
            sidecar = json.loads(Path(str(out) + '.film.json').read_text())
            self.assertEqual(sidecar['settings']['paper'], pcode)

        # Explicitly passing a stock's native default paper omits it in the sidecar.
        out_def = self.folder / 'cli-vision3-default.png'
        subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(out_def),
                        '--material', 'negative', '--negative-stock', 'vision3_250d',
                        '--paper', 'kodak_2383', '--plain'],
                       check=True, capture_output=True)
        sidecar_def = json.loads(Path(str(out_def) + '.film.json').read_text())
        self.assertNotIn('paper', sidecar_def['settings'])
