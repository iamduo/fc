"""Check the preview backend independently from exports, including without a GPU."""
from dataclasses import replace
from importlib.util import find_spec
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch

import colour
import numpy as np

from filmcomputer import metal, preview, spectra
from filmcomputer.darkroom import Darkroom, Finish, Settings, PLAIN
from filmcomputer.photo import Photo
from filmcomputer.types import Controls, SLIDES


def cases():
    yield Settings(material='negative', assist=False)
    yield Settings(material='original', assist=False)
    for stock in SLIDES:
        yield Settings(material='reversal', slide_stock=stock, slide_view='lightbox', assist=False)
        for filtered in (False, True):
            yield Settings(material='reversal', slide_stock=stock, filter_81c=filtered, assist=False)


class RendererChecks(TestCase):
    @classmethod
    def setUpClass(cls):
        x = np.random.default_rng(77).random((13, 827, 3), dtype='f')**3
        x[0, :3] = np.eye(3, dtype='f')
        x[1, 100:110] = 4.
        cls.photo = Photo(Path('chart'), 'chart', x, {}, 0.)
        cls.room = Darkroom(cls.photo)

    def compare(self, lib):
        for cfg in cases():
            for f in (PLAIN, Finish(grain=1.4, halation=.8, diffusion=1., gate_mm=8., seed=2**32-1)):
                with self.subTest(stock=cfg.stock, filtered=cfg.filtered, finish=f):
                    edit = replace(cfg, manual=Controls(.3, -.2, .05, -.07), finish=f)
                    recipe = self.room.resolve(edit)
                    t = preview.prepare(recipe)
                    expected = recipe.render(self.photo, accelerated=True)
                    cpu = preview.cpu(self.photo.rgb, edit, t, lambda: None)
                    np.testing.assert_array_equal(cpu, expected)
                    result = metal._run(lib, self.photo.rgb, edit, t)
                    np.testing.assert_allclose(result, expected, atol=2.e-4, rtol=0)

    @patch('filmcomputer.metal.available', lambda: False)
    def test_settled_exposure_cache(self):
        cache = preview.ExposureCache()
        cache.limit = self.photo.rgb.nbytes
        base = Settings(material='reversal', assist=False)
        def check(cfg, photo=self.photo):
            recipe = self.room.resolve(cfg)
            result, _ = preview.render(recipe, photo, True, lambda: None, cache)
            np.testing.assert_array_equal(result, recipe.render(photo, accelerated=True))
        check(base)
        first = cache.entry
        self.assertFalse(first[2].flags.writeable)
        check(replace(base, manual=Controls(.35)))
        self.assertIs(cache.entry, first)
        check(replace(base, slide_view='lightbox'))
        self.assertIs(cache.entry, first)
        for cfg in (replace(base, filter_81c=True), replace(base, finish=Finish(gate_mm=90)),
                    replace(base, finish=Finish(halation=.1)), replace(base, finish=Finish(diffusion=.2)),
                    Settings(assist=False)):
            previous = cache.entry
            check(cfg)
            self.assertIsNot(cache.entry, previous)
        check(cfg, replace(self.photo, rgb=self.photo.rgb.copy()))
        self.assertIsNot(cache.entry[0], self.photo.rgb)
        cache.limit = 0
        check(base)
        self.assertIsNone(cache.entry)

    def test_shader_arithmetic(self):
        self.assertEqual(metal.C.sizeof(metal.Params), 128)
        self.assertEqual(metal.C.sizeof(metal.Pass), 128)
        with TemporaryDirectory() as tmp:
            path = Path(tmp)/'kernel.dylib'
            subprocess.run(['clang++', '-std=c++17', '-O2', '-fPIC',
                            '-dynamiclib' if sys.platform == 'darwin' else '-shared',
                            str(Path(__file__).with_name('PreviewKernel.cpp')), '-o', str(path)], check=True)
            self.compare(metal._bind(path))

    def test_on_device(self):
        if not metal.available():
            self.assertIsNone(metal.startup_error)
            self.skipTest('No active Metal renderer')
        self.compare(metal._device())

    def test_metal_stage_cache_and_gpu_resize_parity(self):
        if not metal.available():
            self.skipTest('No active Metal renderer')
        from filmcomputer.photo import resize
        from filmcomputer.framing import frame as framed
        photo = Photo(Path('chart2'), 'chart2',
                      np.random.default_rng(19).random((220, 340, 3), dtype='f')**2.4, {}, 0.)
        room = Darkroom(photo)
        sequence = [
            Settings(material='negative', assist=False, manual=Controls(0.0, 0.0, 0.0, 0.0)),
            Settings(material='negative', assist=False, manual=Controls(0.0, 0.5, 0.0, 0.0)),
            Settings(material='negative', assist=False, manual=Controls(0.0, 0.5, 0.08, -0.04)),
            Settings(material='negative', assist=False, manual=Controls(0.4, 0.5, 0.08, -0.04)),
            Settings(material='negative', assist=False, manual=Controls(0.4, 0.5, 0.08, -0.04),
                     finish=Finish(grain=1.3, halation=0.7, diffusion=1.0)),
            Settings(material='negative', assist=False, manual=Controls(0.4, 0.5, 0.08, -0.04),
                     finish=Finish(grain=1.3, halation=1.4, diffusion=0.4)),
            Settings(material='reversal', slide_stock='velvia100', assist=False, manual=Controls(-0.2, 0.0, 0.05, 0.02)),
            Settings(material='reversal', slide_stock='velvia100', assist=False, manual=Controls(-0.2, 0.0, -0.05, 0.04)),
        ]
        for cfg in sequence:
            recipe = room.resolve(cfg)
            expected = recipe.render(photo, accelerated=True)
            got, backend = preview.render(recipe, photo, False, lambda: None)
            self.assertEqual(backend, 'metal')
            np.testing.assert_allclose(got, expected, atol=2.e-4, rtol=0)
        crop = (0.1, 0.15, 0.75, 0.7)
        recipe = room.resolve(replace(sequence[3], crop=crop))
        got_resized, backend = preview.render(recipe, photo, True, lambda: None, crop=crop, target_edge=160)
        self.assertEqual(backend, 'metal')
        expected_resized = resize(framed(recipe.full_frame(photo, accelerated=True), crop), 160)
        self.assertEqual(got_resized.shape, expected_resized.shape)
        np.testing.assert_allclose(got_resized, expected_resized, atol=2.5e-4, rtol=0)

    def test_device_mismatch_disables_acceleration_and_keeps_cpu(self):
        recipe = self.room.resolve(Settings(assist=False))
        with patch.object(metal, '_device', return_value=object()), patch.object(metal, '_checked', set()), \
             patch.object(metal, '_disabled', False), \
             patch.object(metal, '_run', side_effect=lambda _, rgb, *args: np.zeros_like(rgb)) as run:
            for _ in range(2):
                image, name = preview.render(recipe, self.photo, False, lambda: None)
                self.assertEqual(name, 'cpu')
                np.testing.assert_array_equal(image, recipe.render(self.photo, accelerated=True))
            self.assertEqual(run.call_count, 1)
            self.assertFalse(metal.available())

    def test_neutral_and_reference_bypass_device(self):
        with patch.object(metal, '_device', side_effect=AssertionError('Unexpected Metal call')):
            recipe = self.room.resolve(Settings(material='neutral', assist=False))
            image, name = preview.render(recipe, self.photo, True, lambda: None)
            self.assertEqual(name, 'cpu')
            np.testing.assert_array_equal(image, recipe.render(self.photo, accelerated=True))
            for cfg in cases():
                self.room.resolve(cfg).render(self.photo)

    @skipUnless(find_spec('filmcomputer.stock_lab'), 'Optional Stock Lab')
    def test_custom_curves_dyes_and_sensitivity(self):
        from filmcomputer.stock_lab import VirtualStock

        def lab(image):
            return colour.XYZ_to_Lab(image @ spectra.SRGB_TO_XYZ.T)

        for cfg in cases():
            with self.subTest(stock=cfg.stock, filtered=cfg.filtered):
                changes = {'g.peak': 15., 'r.contrast': -5., 'b.strength': -10.,
                           'interaction': -.1, 'g.maximum': 10., 'b.spread': 15.}
                draft = VirtualStock.draft(cfg.stock, changes)
                recipe = self.room.resolve(replace(cfg, virtual=draft))
                image, backend = preview.render(recipe, self.photo, False, lambda: None)
                self.assertIn(backend, ('cpu', 'metal'))
                delta = colour.delta_E(lab(image), lab(recipe.render(self.photo)))
                self.assertLess(float(np.percentile(delta, 95)), .15)
                self.assertLess(float(np.max(delta)), 1.)

    def test_metal_detail_region_parity(self):
        if not metal.available():
            self.skipTest('Metal unavailable')
        from filmcomputer.detail import native_crop
        img = np.random.default_rng(19).random((180, 240, 3), dtype='f')**2.2
        sample = Photo(Path('detail_chart'), 'detail_chart', img, {}, 0.)
        room = Darkroom(sample)
        for cfg in (
            Settings('negative', False, manual=Controls(.35, -.05, .08, -.04),
                     finish=Finish(.9, .8, 1., 18., 42)),
            Settings('reversal', False, manual=Controls(-.2, 0., -.04, .06),
                     finish=Finish(1.1, .9, 1.1, 24., 17), area_grain=False),
            Settings('reversal', False, slide_stock='velvia100',
                     finish=Finish(1., 1., 1., 36., 7)),
            Settings('reversal', False, slide_stock='velvia100', slide_view='lightbox',
                     finish=Finish(1., 1., 1., 36., 7)),
        ):
            recipe = room.resolve(cfg)
            for x, y, cw, ch in ((0, 0, 51, 39), (33, 21, 57, 41), (180, 120, 60, 60)):
                expected = native_crop(sample, recipe, x, y, cw, ch)
                got = preview.detail(recipe, sample, x, y, cw, ch, lambda: None)
                self.assertIsNotNone(got)
                self.assertEqual(got.shape, expected.shape)
                np.testing.assert_allclose(np.rint(got*65535), np.rint(expected*65535), atol=1, rtol=0)
