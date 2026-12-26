"""Exposure belongs to the RAW decode. Lab Tech and manual offsets remain independent."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

from filmcomputer import photo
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
