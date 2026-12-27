"""Milestone 0 regression guard: preserve stock identities, hashes, and legacy recipes."""
from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import catalog, darkroom, fast, material, stock_lab, variants
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings, freeze
from filmcomputer.photo import load, write_image
from filmcomputer.types import Controls, SLIDES
from research import stock_versions


class BaselineCompatibilityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(20261227)
        ramp = np.linspace(0.005, 0.94, 96, dtype=np.float32)
        img = np.broadcast_to(ramp[None, :, None], (64, 96, 3)).copy()
        img[32:, :, 0] *= 0.88
        img[32:, :, 2] = np.clip(img[32:, :, 2] * 1.12, 0.0, 0.98)
        img += rng.uniform(-0.002, 0.002, img.shape).astype(np.float32)
        img = np.clip(img, 0.001, 0.99)
        cls.src = cls.folder / 'baseline.png'
        write_image(cls.src, img)
        cls.photo = load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_stock_register_and_installed_hashes_intact(self):
        profiles = stock_versions.check()
        self.assertGreaterEqual(len(profiles), 6)
        installed = list(stock_versions.installed_revisions())
        self.assertEqual(len(installed), 51)

    def test_legacy_v1_recipes_keep_schema_and_omitted_defaults(self):
        cases = [
            Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan'),
            Settings('reversal', False, slide_stock='ektachrome100', slide_view='lightbox'),
            Settings('reversal', False, slide_stock='provia100f', slide_view='lab_scan'),
            Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                     filter_81c=True, area_grain=False),
            Settings('negative', False, negative_stock='portra400'),
            Settings('negative', False, negative_stock='portra400', paper='crystal_archive'),
            Settings('negative', False, negative_stock='portra400', paper='kodak_2383'),
            Settings('negative', False, negative_stock='portra400', paper='lab_scan_m'),
            Settings('negative', False, negative_stock='aerocolor125'),
            Settings('reversal', False, slide_stock='velvia50', slide_view='lightbox'),
            Settings('reversal', False, slide_stock='astia100f', slide_view='lightbox'),
            Settings('reversal', False, slide_stock='t64', slide_view='lab_scan'),
            Settings('negative', False, negative_stock='gold200'),
            Settings('original', False),
            Settings('instant', False),
            Settings('neutral', False),
            Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                     virtual=stock_lab.VirtualStock.draft('reversal', {'g.contrast': 10.0})),
        ]
        for cfg in cases:
            with self.subTest(stock=cfg.stock, view=cfg.slide_view, paper=cfg.paper, virt=bool(cfg.virtual)):
                rec = self.room.resolve(cfg)
                data = rec.as_dict()
                self.assertEqual(data['schema'], 'filmcomputer.photo.1')
                self.assertNotIn('scan', data)
                parsed = Recipe.parse(json.loads(freeze(data)))
                self.assertEqual(parsed, rec)
                ref = rec.render(self.photo, accelerated=False)
                self.assertEqual(ref.shape, self.photo.rgb.shape)
                self.assertTrue(np.all(np.isfinite(ref)))

    def test_omitted_slide_view_defaults_to_lab_scan_on_parse(self):
        cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan')
        rec = self.room.resolve(cfg)
        data = rec.as_dict()
        self.assertNotIn('slide_view', data['settings'])
        parsed = Recipe.parse(data)
        self.assertEqual(parsed.settings.slide_view, 'lab_scan')

    def test_private_baseline_corpus_replays_identically_if_present(self):
        report_path = Path(__file__).resolve().parents[1] / '.work/baseline/report.json'
        if not report_path.is_file():
            self.skipTest('Private baseline report not present')
        report = json.loads(report_path.read_text())
        for rev, hashes in report['stock_revisions'].items():
            matched = next((r for r in stock_versions.installed_revisions() if r['revision'] == rev), None)
            self.assertIsNotNone(matched, rev)
            self.assertEqual(matched['reference_sha256'], hashes['ref'], rev)
            self.assertEqual(matched['accelerated_sha256'], hashes['acc'], rev)
        for rev, model_sha in report.get('variant_packs', {}).items():
            pack = variants.PACKS / f'{rev}.fcv'
            if pack.is_file():
                _, resolved_sha = variants.resolve(rev)
                self.assertEqual(resolved_sha, model_sha, rev)


if __name__ == '__main__':
    unittest.main()
