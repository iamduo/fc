"""Exposure belongs to the RAW decode. Lab Tech and manual offsets remain independent."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image, TiffImagePlugin

from filmcomputer import camera_exposure, photo
from filmcomputer.__main__ import main
from filmcomputer.darkroom import Darkroom, Recipe, Settings, freeze
from filmcomputer.worker import Workspace


class RawExposure(unittest.TestCase):
    def setUp(self):
        folder = self.enterContext(tempfile.TemporaryDirectory())
        self.source = Path(folder) / 'scene.3FR'
        self.source.write_bytes(b'synthetic RAW')
        raw = self.enterContext(patch.object(photo.rawpy, 'imread')).return_value.__enter__.return_value
        raw.rgb_xyz_matrix = np.eye(3)
        raw.camera_whitebalance = raw.daylight_whitebalance = [1., 1., 1., 1.]
        raw.white_level = 65535
        self.pixels = np.full((48, 64, 3), 96, dtype='uint16')
        self.pixels[24, 32] = 60000
        raw.postprocess.return_value = self.pixels

    def test_no_meter_unless_requested_and_replay_wins(self):
        with patch.object(photo, 'meter_ev', side_effect=AssertionError('unexpected RAW meter')):
            preview, native = photo.load(self.source, edge=32, with_native=True)
            self.assertEqual((preview.anchor, native.anchor), (0, 0))
            self.assertFalse(Darkroom(preview).resolve().settings.assist)
            np.testing.assert_array_equal(native.rgb, self.pixels * np.float32(1 / 65535))
            replay = photo.load(self.source, anchor=1.25, auto_exposure=True)
            self.assertEqual(replay.anchor, 1.25)
        auto, full = photo.load(self.source, edge=32, with_native=True, auto_exposure=True)
        self.assertEqual((auto.anchor, full.anchor), (6, 6))
        np.testing.assert_array_equal(auto.rgb, preview.rgb * 64)
        np.testing.assert_array_equal(full.rgb, native.rgb * 64)
        for bad in (1, None, 'false'):
            with self.assertRaises(ValueError):
                Settings.parse(dict(auto_exposure=bad))
        for bad in ('auto', 'other', True, None):
            with self.assertRaises(ValueError):
                Settings.parse(dict(raw_exposure=bad))

    def test_fixed_baseline_depends_on_camera_and_format_only(self):
        for model in ('X2D 100C', 'X2D 100C-100c'):
            self.assertEqual(camera_exposure.profile('3FR', 'Hasselblad', model), 2)
        for ext, make, model in [('3fr', 'Hasselblad', 'CFV 100C'), ('3fr', 'Other', 'X2D 100C'),
                                 ('fff', 'Hasselblad', 'X2D 100C')]:
            self.assertEqual(camera_exposure.profile(ext, make, model), 0)
        with patch.object(camera_exposure, '_identify', return_value=('Hasselblad','X2D 100C-100c')):
            for value in (90, 3000, 20000):
                self.pixels.fill(value)
                preview, full = photo.load(self.source, edge=32, with_native=True)
                self.assertEqual((preview.anchor, full.anchor), (2, 2))
                self.assertAlmostEqual(float(full.rgb[0,0,0]), 4*value/65535, places=6)
                recipe = Darkroom(preview).resolve()
                self.assertFalse(recipe.settings.auto_exposure)
                self.assertEqual(recipe.settings.raw_exposure, 'camera')
                self.assertEqual(Recipe.parse(recipe.as_dict()).anchor, 2)
                linear = photo.load(self.source, raw_exposure='linear')
                self.assertEqual(Darkroom(linear).resolve().settings.raw_exposure, 'linear')
                np.testing.assert_array_equal(full.rgb, linear.rgb*4)

    def test_dng_signed_baseline_ignores_capture_compensation(self):
        source = self.source.with_suffix('.dng')
        rational = TiffImagePlugin.IFDRational
        tags = {50706: bytes([1, 4, 0, 0]), 37380: rational(-7, 10)}
        for fields, expected in [({}, 0), ({50730: rational(-1, 3)}, np.float32(-1/3)),
                                 ({50730: rational(1, 2)}, .5), ({50730: rational(10, 1)}, 0)]:
            Image.new('L', (4, 4)).save(source, format='TIFF', tiffinfo={**tags, **fields})
            self.assertEqual(photo.load(source).anchor, float(expected))
            self.assertEqual(photo.load(source, raw_exposure='linear').anchor, 0)

    @patch('filmcomputer.metal.available', return_value=False)
    @patch('filmcomputer.camera_exposure.baseline', return_value=2.)
    def test_profile_switch_replay_cache_and_auto_override(self, baseline, _):
        desk = Workspace(self.source.parent)
        cfg = dict(material='reversal', slide_view='lightbox', manual=dict(film_ev=-.7),
                   finish=dict(grain=0))
        def render(mode='current', **changes):
            result = desk.execute(dict(source=str(self.source), mode=mode, settings={**cfg, **changes},
                                       linear_surface=True))
            self.assertEqual(result['resolved']['film_ev'], -.7)
            return result, Path(result['paths'][0]).read_bytes()
        camera, cam = render()
        self.assertEqual(camera['photo']['anchor_ev'], 2)
        self.assertFalse(camera['settings']['auto_exposure'])
        linear, plain = render(raw_exposure='linear')
        self.assertNotEqual(plain, cam)
        self.assertEqual(linear['photo']['anchor_ev'], 0)
        auto, bright = render(auto_exposure=True)
        self.assertEqual(auto['photo']['anchor_ev'], 6)
        self.assertEqual(render(raw_exposure='linear', auto_exposure=True)[1], bright)
        self.assertEqual(baseline.call_count, 1)
        self.assertEqual(render()[1], cam)
        self.assertEqual(render('detail')[0]['photo']['anchor_ev'], 2)
        self.assertEqual(desk.full.anchor, 2)
        legacy = linear['frozen']
        del legacy['settings']['raw_exposure']
        side = self.source.with_suffix('.film.json')
        for saved, mode, expected in [(legacy, 'linear', plain), (camera['frozen'], 'camera', cam)]:
            side.write_text(freeze(saved))
            replay = desk.execute(dict(source=str(self.source), mode='load', recipe=str(side), linear_surface=True))
            self.assertEqual(replay['settings']['raw_exposure'], mode)
            self.assertEqual(Path(replay['paths'][0]).read_bytes(), expected)

    @patch('filmcomputer.metal.available', return_value=False)
    def test_toggle_and_legacy_replay_use_the_right_preview_and_native_pixels(self, _):
        desk = Workspace(self.source.parent)
        cfg = dict(material='reversal', slide_view='lightbox', manual=dict(film_ev=.25),
                   finish=dict(grain=0))
        def render(settings, mode='current', **extra):
            result = desk.execute(dict(source=str(self.source), mode=mode, settings=settings,
                                       linear_surface=True, **extra))
            self.assertEqual(result['resolved']['film_ev'], .25)
            return result, Path(result['paths'][0]).read_bytes()

        base, original = render(cfg, contact=True)
        self.assertFalse(base['settings']['assist'])
        self.assertFalse(base['settings']['auto_exposure'])
        self.assertEqual(base['photo']['anchor_ev'], 0)
        with self.assertRaisesRegex(ValueError, 'anchor'):
            Recipe.parse(dict(base['frozen'], anchor_ev=1))
        enabled, bright = render(dict(cfg, auto_exposure=True))
        self.assertNotEqual(bright, original)
        self.assertEqual(enabled['photo']['anchor_ev'], 6)
        self.assertEqual(render(cfg, mode='detail')[0]['photo']['anchor_ev'], 0)
        self.assertEqual(desk.full.anchor, 0)
        self.assertEqual(render(cfg, frozen=base['frozen'])[1], original)

        legacy = enabled['frozen']
        del legacy['settings']['auto_exposure']
        side = self.source.with_suffix('.film.json')
        side.write_text(freeze(legacy))
        loaded, replay = render(cfg, 'load', recipe=str(side))
        self.assertEqual(replay, bright)
        self.assertTrue(loaded['frozen']['settings']['auto_exposure'])
        self.assertEqual(render(legacy['settings'], frozen=legacy)[1], bright)
        self.assertEqual(render(base['settings'])[1], original)
        self.assertEqual(render(dict(cfg, one_light=True))[0]['photo']['anchor_ev'], 0)

    @patch('filmcomputer.metal.available', return_value=False)
    def test_metered_sample_cache_keeps_the_selected_raw_mode(self, _):
        home = self.source.parent
        sample = home / 'FilmComputerPublicRAWs' / 'p02.raf'
        sample.parent.mkdir()
        sample.write_bytes(self.source.read_bytes())
        cache = home / '.work' / 'cache'
        cache.mkdir(parents=True)
        cached = photo.load(sample, auto_exposure=True)
        (cache / 'sources.json').write_text(json.dumps(
            {'p02': {'path': str(sample), 'sha256': cached.digest}}))
        with patch('research.library.HOME', home), patch('research.library.cached', return_value=cached):
            desk = Workspace(home)
            for mode in ('linear', 'camera'):
                request = dict(source=str(sample), mode='current', linear_surface=True,
                               settings=dict(material='reversal', auto_exposure=True, raw_exposure=mode, assist=False))
                result = desk.execute(request)
                self.assertEqual(result['settings']['raw_exposure'], mode)
                self.assertTrue(result['settings']['auto_exposure'])
                replay = desk.execute(dict(request, frozen=result['frozen']))
                self.assertEqual(replay['settings'], result['settings'])
        self.assertEqual(cached.info['raw_exposure'], 'camera')

    def test_cli_exports_and_replays_both_modes(self):
        for auto in (False, True):
            target = self.source.with_name(f'{auto}.png')
            args = ['film', str(self.source), str(target), '--plain']
            with patch.object(sys, 'argv', args + (['--auto-exposure'] if auto else [])):
                main()
            side = Path(str(target) + '.film.json')
            recipe = Recipe.parse(json.loads(side.read_text()))
            self.assertEqual(recipe.anchor, 6 if auto else 0)
            self.assertEqual(recipe.settings.auto_exposure, auto)
            self.assertFalse(recipe.settings.assist)
            replay = self.source.with_name(f'replay-{auto}.png')
            with patch.object(sys, 'argv', ['film', str(self.source), str(replay), '--replay', str(side)]):
                main()
            self.assertEqual(target.read_bytes(), replay.read_bytes())
