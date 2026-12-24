"""A viewing choice must never change the developed positive or a saved decision."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np

from filmcomputer import catalog, material, preview, slide_view, spectra, stock_lab
from filmcomputer.darkroom import Darkroom, PLAIN, Recipe, Settings
from filmcomputer.detail import native_crop
from filmcomputer.photo import load, write_image
from filmcomputer.types import Controls, SLIDES
from filmcomputer.worker import Workspace


class SlideViewing(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.folder = Path(tmp.name)
        cls.path = cls.folder / 'input.png'
        write_image(cls.path, np.random.default_rng(117).uniform(.005, .87, (92, 128, 3)).astype('f'))
        cls.photo = load(cls.path)
        cls.room = Darkroom(cls.photo)

    def test_d50_relative_to_uncovered_lamp(self):
        cmf, _, lamp = spectra._cie()
        y = lamp * cmf[:, 1]
        for key, stock in SLIDES.items():
            with self.subTest(stock=key):
                scan = catalog.process(stock)
                box = slide_view.for_view(scan, 'lightbox')
                self.assertIs(slide_view.for_view(scan, 'lab_scan'), scan)
                for attr in ('film', 'offsets', 'correction', 'strength'):
                    self.assertIs(getattr(scan, attr), getattr(box, attr))
                transmission = 10.**(-scan.film.base)
                bare_y = transmission @ y / y.sum()
                self.assertLess(bare_y, .9)
                np.testing.assert_allclose(scan.view.sum(0), 1., atol=1e-12)
                # Check the adapted display Y separately from the lamp transmission.
                rgb_observer = spectra.observer(lamp, spectra.SRGB_TO_XYZ)
                np.testing.assert_allclose(box.view, rgb_observer * transmission[:, None], atol=1e-14)
                np.testing.assert_allclose(box.view.sum(0) @ spectra.SRGB_TO_XYZ[1], bare_y, atol=.001)
                xyz = scan.view @ spectra.SRGB_TO_XYZ.T
                np.testing.assert_allclose(xyz @ slide_view.matrix(scan), box.view, atol=1e-14)

    def test_replay_projection_and_inspection(self):
        for key in SLIDES:
            cfg = Settings('reversal', False, slide_stock=key, slide_view='lightbox',
                           manual=Controls(.43, 0, .08, -.02))
            for edit in (replace(cfg, finish=PLAIN), replace(cfg, filter_81c=True),
                         replace(cfg, area_grain=False), replace(cfg, stock_grain=True),
                         replace(cfg, lens_filter='82A', virtual=stock_lab.VirtualStock.draft(
                             cfg.stock, {'g.maximum': 10., 'b.dye': -8.}))):
                with self.subTest(stock=key, edit=edit):
                    box = self.room.resolve(edit)
                    scan = self.room.resolve(replace(edit, slide_view='lab_scan'))
                    self.assertNotEqual(scan.model, box.model)
                    self.assertNotIn('slide_view', scan.as_dict()['settings'])
                    self.assertEqual(Recipe.parse(scan.as_dict()), scan)
                    self.assertEqual(Recipe.parse(box.as_dict()), box)
                    if not edit.virtual:
                        expected_rev = '-v2-lightbox' if catalog.is_custom(cfg.stock) else '-v3-lightbox'
                        self.assertTrue(box.as_dict()['stock_revision'].endswith(expected_rev))
                    a, b = preview.prepare(scan), preview.prepare(box)
                    for field in ('exposure', 'film', 'shift', 'inverse', 'view'):
                        np.testing.assert_array_equal(getattr(a, field), getattr(b, field))
                    expected = box.render(self.photo)
                    self.assertLess(expected.mean(), scan.render(self.photo).mean())
                    np.testing.assert_allclose(expected, box.render(self.photo, accelerated=True), atol=.003)
                    np.testing.assert_array_equal(expected[16:52, 11:51], native_crop(self.photo, box, 11, 16, 40, 36))
                    bad = box.as_dict()
                    bad['settings'].pop('slide_view')
                    with self.assertRaises(ValueError):
                        Recipe.parse(bad)

    def test_frozen_and_live_viewer_switches_keep_the_decision(self):
        saved = self.room.resolve(Settings('reversal', True, manual=Controls(.6), locks=('film_ev',)))
        desk = Workspace(self.folder)
        req = dict(source=str(self.path), mode='current', edge=96)
        before = saved.as_dict()
        with patch.object(Darkroom, 'resolve', side_effect=AssertionError('Unexpected remeter')):
            changed = desk.execute(dict(req, settings=dict(before['settings'], slide_view='lightbox'), frozen=before))
            self.assertEqual(changed['frozen']['evidence'], before['evidence'])
            self.assertEqual(changed['resolved'], saved.final.as_dict())
            restored = desk.execute(dict(req, settings=before['settings']))
            self.assertEqual(restored['frozen'], before)
        with self.assertRaises(ValueError):
            Settings.parse(dict(before['settings'], slide_view='unknown'))

    def test_earlier_stock_lab_transforms_replay(self):
        for stock in ('reversal', 'negative', 'original'):
            current = stock_lab.VirtualStock.draft(stock, {'g.maximum': 10.})
            cfg = Settings(stock, False, virtual=current)
            expected = self.room.resolve(cfg).render(self.photo)
            for old in stock_lab.LAB_REPLAY:
                earlier = replace(current, transform=old)
                saved = self.room.resolve(replace(cfg, virtual=earlier)).as_dict()
                np.testing.assert_array_equal(Recipe.parse(saved).render(self.photo), expected)

    def test_cli_defaults_and_opt_in(self):
        for suffix, args, view, assist in (
                ('new', [], 'lightbox', False),
                ('scan', ['--slide-view', 'lab_scan'], 'lab_scan', False),
                ('assisted', ['--assist'], 'lightbox', True)):
            dest = self.folder / (suffix + '.png')
            subprocess.run([sys.executable, '-m', 'filmcomputer', self.path, dest,
                            '--material', 'reversal', '--accelerated', *args], check=True, capture_output=True)
            data = json.loads(Path(str(dest) + '.film.json').read_text())
            recipe = Recipe.parse(data)
            self.assertEqual((recipe.settings.slide_view, recipe.settings.assist), (view, assist))
            self.assertEqual(data['export']['implementation_sha256'], recipe.settings.implementation)
