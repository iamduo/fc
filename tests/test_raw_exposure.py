"""Exposure belongs to the RAW decode. Lab Tech and manual offsets remain independent."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image, TiffImagePlugin

from filmcomputer import camera_exposure, camera_profile, photo
from filmcomputer.__main__ import main
from filmcomputer.darkroom import Darkroom, Recipe, Settings, freeze
from filmcomputer.worker import Workspace


class RawExposure(unittest.TestCase):
    def setUp(self):
        folder = self.enterContext(tempfile.TemporaryDirectory())
        self.source = Path(folder) / 'scene.3FR'
        self.source.write_bytes(b'synthetic RAW')
        raw = self.enterContext(patch.object(photo.rawpy, 'imread')).return_value.__enter__.return_value
        self.raw = raw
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
        for bad in (0, 3, True, 2., None):
            with self.assertRaisesRegex(ValueError, 'profile version'):
                Settings.parse(dict(raw_profile_version=bad))

    def test_legacy_fixed_baseline_depends_on_camera_and_format_only(self):
        for model in ('X2D 100C', 'X2D 100C-100c'):
            self.assertEqual(camera_exposure.profile('3FR', 'Hasselblad', model), 0)
            self.assertEqual(camera_exposure.profile('3FR', 'Hasselblad', model, version=1), 2)
        for ext, make, model in [('3fr', 'Hasselblad', 'CFV 100C'), ('3fr', 'Other', 'X2D 100C'),
                                 ('fff', 'Hasselblad', 'X2D 100C')]:
            self.assertEqual(camera_exposure.profile(ext, make, model), 0)
        with patch.object(camera_exposure, '_identify', return_value=('Hasselblad','X2D 100C-100c')):
            for value in (90, 3000, 20000):
                self.pixels.fill(value)
                preview, full = photo.load(self.source, edge=32, with_native=True, raw_profile_version=1)
                self.assertEqual((preview.anchor, full.anchor), (2, 2))
                self.assertAlmostEqual(float(full.rgb[0,0,0]), 4*value/65535, places=6)
                recipe = Darkroom(preview).resolve()
                self.assertFalse(recipe.settings.auto_exposure)
                self.assertEqual(recipe.settings.raw_exposure, 'camera')
                self.assertEqual(recipe.settings.raw_profile_version, 1)
                self.assertEqual(Recipe.parse(recipe.as_dict()).anchor, 2)
                linear = photo.load(self.source, raw_exposure='linear')
                self.assertEqual(Darkroom(linear).resolve().settings.raw_exposure, 'linear')
                np.testing.assert_array_equal(full.rgb, linear.rgb*4)

    def test_x2d_profile_preserves_black_highlight_order_and_channel_ratios(self):
        ramp = np.linspace(0, 1, 65536, dtype='f')
        pixels = np.repeat(ramp[:, None], 3, axis=1).reshape(256, 256, 3)
        camera_profile.apply_inplace(pixels)
        result = pixels[..., 0].ravel()
        self.assertEqual(result[0], 0)
        self.assertTrue(np.all(np.diff(result) > 0))
        # Independent v2 reference levels for dark, medium and bright patches.
        levels = np.array([.001, .008, .032, .09, .5], dtype='f')
        neutral = np.repeat(levels[:, None], 3, axis=1)[None, ...]
        camera_profile.apply_inplace(neutral)
        np.testing.assert_allclose(neutral[0, :, 0] / levels,
                                   [1.122, 1.853, 3.372, 4.844, 6.344], atol=.001)
        rgb = np.array([[[.02, .01, .04], [.6, .8, .3]]], dtype='f')
        ratio = rgb / rgb[..., 1:2]
        camera_profile.apply_inplace(rgb)
        np.testing.assert_allclose(rgb / rgb[..., 1:2], ratio, rtol=2e-6)

    def test_camera_curve_precedes_resizing_and_never_stacks_with_auto(self):
        self.pixels[:, ::2] = [1000, 3000, 1500]
        self.pixels[:, 1::2] = [12000, 28000, 60000]
        for model in ('X2D 100C', 'X2D 100C-100c'):
            with patch.object(camera_exposure, '_identify', return_value=('Hasselblad', model)):
                self.assertEqual(camera_exposure.baseline(self.source), 0)
                self.assertEqual(camera_exposure.baseline(self.source, version=1), 2)
                preview, full = photo.load(self.source, edge=32, with_native=True)
                self.assertEqual((preview.anchor, full.anchor), (0, 0))
                self.assertTrue(preview.info['camera_curve'])
                linear = photo.load(self.source, raw_exposure='linear')
                expected = self.pixels * np.float32(1 / 65535)
                np.testing.assert_array_equal(linear.rgb, expected)
                amount, pivot = camera_profile.CURVE
                luminance = expected @ np.array([.2627, .678, .0593], dtype='f')
                expected *= (1 + amount * luminance / (pivot + luminance))[..., None]
                np.testing.assert_allclose(full.rgb, expected, rtol=2e-6)
                self.assertFalse(full.rgb.flags.writeable)
                np.testing.assert_allclose(preview.rgb, np.maximum(photo.resize(expected, 32), 0), rtol=2e-6)
                self.assertFalse(np.array_equal(full.rgb, linear.rgb))
                auto = photo.load(self.source, auto_exposure=True)
                metered = photo.load(self.source, auto_exposure=True, raw_profile_version=1)
                np.testing.assert_array_equal(auto.rgb, metered.rgb)
                with self.assertRaisesRegex(ValueError, 'profile'):
                    Darkroom(preview).resolve().render(linear)
        with patch.object(camera_exposure, '_identify', return_value=('Hasselblad', 'CFV 100C')):
            np.testing.assert_array_equal(photo.load(self.source).rgb, linear.rgb)

    @patch('filmcomputer.metal.available', return_value=False)
    @patch('filmcomputer.camera_exposure._identify', return_value=('Hasselblad', 'X2D 100C'))
    def test_camera_profile_version_keeps_old_recipe_and_new_native_pixels_separate(self, *_):
        self.raw.postprocess.return_value = np.full((48, 1500, 3), 4200, dtype='uint16')
        desk = Workspace(self.source.parent)
        cfg = dict(material='reversal', slide_view='lightbox', manual=dict(film_ev=.25), finish=dict(grain=0))
        def render(settings, mode='current', **more):
            reply = desk.execute(dict(source=str(self.source), mode=mode, settings=settings, linear_surface=True, **more))
            self.assertEqual(reply['resolved']['film_ev'], .25)
            return reply, Path(reply['paths'][0]).read_bytes()
        current, image = render(cfg, contact=True)
        self.assertEqual(current['settings']['raw_profile_version'], 2)
        self.assertEqual(current['photo']['anchor_ev'], 0)
        self.assertIsNone(desk.full)
        render(cfg, 'detail')
        expected = photo.load(self.source, edge=0)
        np.testing.assert_array_equal(desk.full.rgb, expected.rgb)
        old, old_image = render(dict(cfg, raw_profile_version=1))
        self.assertEqual(old['photo']['anchor_ev'], 2)
        self.assertNotEqual(image, old_image)
        legacy = old['frozen']
        del legacy['settings']['raw_profile_version']
        del legacy['evidence']['input']['raw_profile_version']
        side = self.source.with_suffix('.film.json')
        for recipe, version, wanted in [(legacy, 1, old_image), (current['frozen'], 2, image)]:
            side.write_text(freeze(recipe))
            loaded, result = render(cfg, 'load', recipe=str(side))
            self.assertEqual(loaded['settings']['raw_profile_version'], version)
            self.assertEqual(result, wanted)
            self.assertEqual(render(loaded['settings'], frozen=loaded['frozen'])[1], wanted)
        self.assertEqual(render(cfg)[1], image)

    @patch('filmcomputer.camera_exposure._identify', return_value=('Hasselblad', 'X2D 100C'))
    def test_camera_cli_replays_v1_and_v2_after_output_resize(self, _):
        from filmcomputer.darkroom import export
        self.pixels[:, ::2] = [1000, 3000, 1500]
        self.pixels[:, 1::2] = [12000, 28000, 60000]
        for version in (1, 2):
            native = photo.load(self.source, raw_profile_version=version)
            recipe = Darkroom(native).resolve(Settings(material='reversal', assist=False))
            target = self.source.with_name(f'camera-{version}.png')
            export(recipe, native, target, edge=32)
            side = Path(str(target) + '.film.json')
            if version == 1:
                legacy = json.loads(side.read_text())
                del legacy['settings']['raw_profile_version']
                del legacy['evidence']['input']['raw_profile_version']
                side.write_text(freeze(legacy))
            replay = self.source.with_name(f'replay-camera-{version}.png')
            with patch.object(sys, 'argv', ['film', str(self.source), str(replay), '--replay', str(side)]):
                main()
            self.assertEqual(replay.read_bytes(), target.read_bytes())

    def test_dng_signed_baseline_ignores_capture_compensation(self):
        source = self.source.with_suffix('.dng')
        rational = TiffImagePlugin.IFDRational
        tags = {50706: bytes([1, 4, 0, 0]), 37380: rational(-7, 10)}
        for fields, expected in [({}, 0), ({50730: rational(-1, 3)}, np.float32(-1/3)),
                                 ({50730: rational(1, 2)}, .5), ({50730: rational(10, 1)}, 0)]:
            Image.new('L', (4, 4)).save(source, format='TIFF', tiffinfo={**tags, **fields})
            self.assertEqual(photo.load(source).anchor, float(expected))
            self.assertEqual(photo.load(source, raw_exposure='linear').anchor, 0)
        # Galaxy S24 Ultra Camera2 DNG profile combines with DNG BaselineExposure.
        s24_models = ('SM-S928B', 'SM-S928N', 'SM-S928U', 'SM-S928U1', 'SM-S928W', 'SM-S9280', 'SM-S928Q')
        for model in s24_models:
            key = f'dng/samsung/{model.lower()}'
            self.assertEqual(camera_exposure.PROFILES.get(key), 1.75)
        s24_tags = {**tags, 271: 'samsung', 272: 'SM-S928N', 50730: rational(0, 100)}
        Image.new('L', (4, 4)).save(source, format='TIFF', tiffinfo=s24_tags)
        self.assertEqual(photo.load(source).anchor, 1.75)
        self.assertEqual(photo.load(source, raw_exposure='linear').anchor, 0)
        s24_boost = {**s24_tags, 50730: rational(50, 100)}
        Image.new('L', (4, 4)).save(source, format='TIFF', tiffinfo=s24_boost)
        self.assertEqual(photo.load(source).anchor, 2.25)

    def test_spectral_filter_81b_is_exposure_compensated(self):
        # Spectral filters include Kodak exposure compensation inside their transmission table;
        # raw exposure must not add a second filter gain.
        from filmcomputer import filters, spectra
        cmf, d55, _ = spectra._cie()
        trans = filters.transmission('81B')
        lum = cmf[:, 1]
        ratio = float(np.sum(d55 * trans * lum) / np.sum(d55 * lum))
        self.assertLess(abs(np.log2(ratio)), 0.1)

    @patch('filmcomputer.metal.available', return_value=False)
    @patch('filmcomputer.camera_exposure.resolve', return_value=(2., False))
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
