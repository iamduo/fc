"""Verification tests for alternate RA-4 print papers (Fuji Crystal Archive Type II)."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import balance, darkroom, fast, material, metal, papers, preview, stock_lab, stocks
from filmcomputer.detail import native_crop
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls, MATERIALS, SLIDES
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
        for stock in (*MATERIALS, *SLIDES.values()):
            v1 = reg[stock][0]
            self.assertEqual(material.fingerprint(stock), v1['reference_sha256'], stock)
            self.assertEqual(fast.fingerprint(stock), v1['accelerated_sha256'], stock)
        # Settings default omits 'paper' and matches base renderer hash
        for neg in ('portra400', 'cinestill800t'):
            s_def = darkroom.Settings(material='negative', negative_stock=neg, assist=False)
            self.assertIsNone(s_def.paper)
            self.assertIsNone(s_def.active_paper)
            r = self.room.resolve(s_def)
            self.assertNotIn('paper', r.as_dict()['settings'])

    def test_crystal_archive_neutral_midpoint_and_distinct_look(self):
        for neg in ('portra400', 'cinestill800t'):
            s_end = darkroom.Settings(material='negative', negative_stock=neg, assist=False, finish=darkroom.PLAIN)
            s_ca = replace(s_end, paper='crystal_archive')
            self.assertNotEqual(s_end.renderer, s_ca.renderer)
            r_end = self.room.resolve(s_end)
            r_ca = self.room.resolve(s_ca)
            img_end = r_end.full_frame(self.photo)
            img_ca = r_ca.full_frame(self.photo)
            self.assertGreater(float(np.max(np.abs(img_ca - img_end))), 0.02)

    def test_reference_accelerated_crop_metal_stock_lab_and_replay(self):
        for neg in ('portra400', 'cinestill800t'):
            with self.subTest(negative_stock=neg):
                cfg = darkroom.Settings(
                    material='negative', negative_stock=neg, assist=True,
                    manual=Controls(0.15, -0.1, 0.12, -0.04),
                    finish=darkroom.Finish(0.7, 0.7, 1.0, 36.0, 137),
                    paper='crystal_archive',
                )
                recipe = self.room.resolve(cfg)
                data = recipe.as_dict()
                self.assertEqual(data['settings']['paper'], 'crystal_archive')
                restored = darkroom.Recipe.parse(json.loads(darkroom.freeze(data)))
                self.assertEqual(restored, recipe)

                ref = recipe.render(self.photo)
                acc = recipe.render(self.photo, accelerated=True)
                crop = native_crop(self.photo, recipe, 24, 16, 80, 60)
                np.testing.assert_allclose(crop, ref[16:76, 24:104], atol=2e-6)
                np.testing.assert_allclose(acc, ref, atol=0.005, rtol=0)

                if metal.available():
                    gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    np.testing.assert_allclose(gpu, acc, atol=2e-4)

                # Stock Lab variation on alternate paper
                draft = stock_lab.VirtualStock.draft(cfg.stock, {'r.peak': -5., 'g.contrast': 10.})
                vcfg = replace(cfg, assist=False, virtual=draft)
                vrec = self.room.resolve(vcfg)
                vref = vrec.render(self.photo)
                vacc = vrec.render(self.photo, accelerated=True)
                np.testing.assert_allclose(vacc, vref, atol=0.005, rtol=0)

    def test_cinestill800t_crystal_archive_one_light_and_lab_timing(self):
        gray = np.full((16, 16, 3), 0.18, dtype=np.float32)
        wb = [1.22, 0.96, 0.47]
        p_raw = Photo(Path('raw.dng'), 'a' * 64, gray,
                      {'latitude': 'raw', 'daylight_gate': True, 'scene_wb': wb}, 0.0)
        for one_light, flt in [(False, None), (True, None), (True, '85B')]:
            cfg = darkroom.Settings(
                material='negative', negative_stock='cinestill800t', assist=False,
                one_light=one_light, lens_filter=flt, paper='crystal_archive',
                finish=darkroom.PLAIN,
            )
            rec = darkroom.Darkroom(p_raw).resolve(cfg)
            ref = rec.full_frame(p_raw)
            acc = rec.full_frame(p_raw, accelerated=True)
            np.testing.assert_allclose(acc, ref, atol=1e-3, rtol=0)
            parsed = darkroom.Recipe.parse(json.loads(darkroom.freeze(rec.as_dict())))
            self.assertEqual(parsed, rec)

    def test_paper_ignored_on_non_negative_and_cli_round_trip(self):
        s_slide = darkroom.Settings(material='reversal', slide_stock='ektachrome100', paper='crystal_archive')
        self.assertIsNone(s_slide.active_paper)
        self.assertEqual(s_slide.renderer, darkroom.Settings(material='reversal', slide_stock='ektachrome100').renderer)

        with self.assertRaises(ValueError):
            darkroom.Settings(paper='unknown_paper')

        out = self.folder / 'cli-ca.png'
        subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(out),
                        '--material', 'negative', '--negative-stock', 'cinestill800t',
                        '--paper', 'crystal_archive', '--plain'],
                       check=True, capture_output=True)
        sidecar = json.loads(Path(str(out) + '.film.json').read_text())
        self.assertEqual(sidecar['settings']['paper'], 'crystal_archive')
