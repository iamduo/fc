"""Regression tests for the opt-in pixel-area stock grain experiment."""
from dataclasses import replace
import json
from pathlib import Path
import unittest

import colour
import numpy as np

from filmcomputer import catalog, emulsions, fast, grain_preview, grain_v2, material, optics, spectra, stocks
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.detail import native_crop
from filmcomputer.photo import Photo
from filmcomputer.types import RELEASED_SLIDES, SLIDES
from filmcomputer.versions import stock_revision
from research.visual_log import materials
from research.grain_resolution import GRANULARITY, compare_preview, measure


class GrainResolution(unittest.TestCase):
    def setUp(self):
        rgb = np.random.default_rng(83).uniform(.025, .7, (18, 1456, 3)).astype('f')
        self.photo = Photo(Path('synthetic.png'), 'synthetic', rgb, {}, 0.)
        self.room = Darkroom(self.photo)

    def test_average_matches_direct_sampling(self):
        # Variance of a b-pixel average is the energy of the combined filter.
        # This detects missing neighbor covariance even when one-pixel RMS is exact.
        for sigma in {o.grain_um for o in optics.PROPERTIES.values()}:
            for pitch in (1., 2., 3., 6., 12., 24., 48.):
                taps = grain_v2.kernel(sigma, pitch)
                for b in (1, 2, 3, 4, 8, 12):
                    averaged = np.convolve(taps, np.ones(b)/b)
                    direct = optics._integrated_rms(sigma, b*pitch)
                    self.assertAlmostEqual(averaged @ averaged / direct, 1., delta=2e-6)

    def test_noise_strip_and_crop(self):
        shape = (191, 1600)
        def noise(y, x, h, w):
            field = np.full((h, w, 3), .5, dtype='f')
            grain_v2.add_noise(field, (y, x), shape, 'reversal', 137, .7, 5., np.ones(3))
            return field
        full = noise(0, 0, *shape)
        np.testing.assert_array_equal(noise(153, 313, 38, 1287), full[153:, 313:])
        np.testing.assert_array_equal(noise(0, 0, 17, 36), full[:17, :36])

    def test_held_out_apertures(self):
        self.assertEqual(set(grain_v2.SCALE), set(RELEASED_SLIDES.values()))
        for stock, target in GRANULARITY.items():
            # A fourth seed, separate from fitting and the three-seed sweep.
            result = measure(stock, 6, 144, .7, count=64)
            self.assertLess(abs(result['rms']/(.7*target)-1), .05)
            self.assertLess(abs(result['drift']), .004)
            self.assertEqual(result['clipped'], 0.)

    def test_replay_crops_and_compiled_rendering(self):
        for params in materials():
            if catalog.is_custom(Settings(**params).stock):
                continue
            base = Settings(**params, assist=False, finish=Finish(gate_mm=8.), area_grain=False)
            legacy = self.room.resolve(base)
            self.assertNotIn('stock_grain', legacy.as_dict()['settings'])
            self.assertEqual(legacy.model, material.fingerprint(base.stock))
            self.assertEqual(base.implementation, fast.fingerprint(base.stock))
            cfg = replace(base, area_grain=True, stock_grain=True, filter_81c=base.material=='reversal')
            recipe = self.room.resolve(cfg)
            saved = recipe.as_dict()
            self.assertEqual(Recipe.parse(json.loads(json.dumps(saved))), recipe)
            if base.stock == 'neutral':
                np.testing.assert_array_equal(legacy.render(self.photo), recipe.render(self.photo))
                continue
            self.assertTrue(stock_revision(base.stock, recipe.model).endswith('-v2-grain-experiment-1'))
            self.assertNotEqual(cfg.implementation, base.implementation)
            saved['settings'].pop('stock_grain')
            with self.assertRaises(ValueError):
                Recipe.parse(saved)
            ref = recipe.render(self.photo)
            crop = native_crop(self.photo, recipe, 191, 2, 314, 14)
            np.testing.assert_allclose(crop, ref[2:16, 191:505], atol=2e-6)
            compiled = recipe.render(self.photo, accelerated=True)
            np.testing.assert_array_equal(compiled, recipe.render(self.photo, accelerated=True))
            def lab(a):
                return colour.XYZ_to_Lab(a @ spectra.SRGB_TO_XYZ.T)
            de = colour.delta_E(lab(ref), lab(compiled), method='CIE 2000')
            self.assertLess(float(np.percentile(de, 95)), .15)
            self.assertLess(float(np.max(de)), 1.)

    def test_default_separates_sampling_from_calibration(self):
        for params in materials():
            cfg = Settings(**params, assist=False, finish=Finish(gate_mm=8.))
            default = self.room.resolve(cfg)
            self.assertEqual(default.settings.finish.grain, 1.)
            self.assertEqual(default.settings.finish.halation, 1.)
            self.assertFalse(cfg.use_stock_grain)
            self.assertEqual(Recipe.parse(default.as_dict()), default)
            if catalog.is_custom(cfg.stock):
                self.assertEqual(default.as_dict()['stock_revision'], stock_revision(cfg.stock, cfg.base_renderer))
                reference = default.render(self.photo)
                crop = native_crop(self.photo, default, 50, 0, 180, 10)
                np.testing.assert_allclose(crop, reference[:10, 50:230], atol=2e-6)
                tol = .02 if catalog.uses_scanner(cfg.stock, cfg.active_paper) else .005
                np.testing.assert_allclose(default.render(self.photo, accelerated=True), reference, atol=tol)
                continue
            legacy = self.room.resolve(replace(cfg, area_grain=False))
            experiment = self.room.resolve(replace(cfg, stock_grain=True))
            for old in (legacy, experiment):
                saved = old.as_dict()
                saved['settings'].pop('area_grain')
                self.assertEqual(Recipe.parse(saved), old)
            if cfg.stock == 'neutral':
                self.assertEqual(default.model, legacy.model)
                continue
            expected_suffix = '-v3' if cfg.stock == 'negative' else '-v2'
            self.assertTrue(default.as_dict()['stock_revision'].endswith(expected_suffix))
            self.assertNotEqual(default.model, legacy.model)
            self.assertNotEqual(cfg.implementation, legacy.settings.implementation)
            incomplete = default.as_dict()
            incomplete['settings'].pop('area_grain')
            with self.assertRaises(ValueError):
                Recipe.parse(incomplete)
            # With negative fidelity disabled on Portra 400 (v2) and the experimental
            # multiplier cancelled, only grain sampling changes.
            v2_cfg = replace(cfg, asymmetric_dir=False, two_pop_grain=False,
                             highlight_recovery=False, bayer_chroma_clean=False) if cfg.stock == 'negative' else cfg
            v2_recipe = self.room.resolve(v2_cfg)
            factor = grain_v2.SCALE.get(cfg.stock, 1.)
            unscaled = self.room.resolve(replace(v2_cfg, stock_grain=True,
                finish=replace(cfg.finish, grain=cfg.finish.grain / factor)))
            for compiled in (False, True):
                frame = v2_recipe.render(self.photo, accelerated=compiled)
                np.testing.assert_allclose(frame, unscaled.render(self.photo, accelerated=compiled),
                                           atol=2.e-6, rtol=0.)
                self.assertFalse(np.array_equal(frame, legacy.render(self.photo, accelerated=compiled)))
                changed = not np.array_equal(frame, experiment.render(self.photo, accelerated=compiled))
                self.assertEqual(changed, cfg.stock in SLIDES.values())
            reference = default.render(self.photo)
            crop = native_crop(self.photo, default, 50, 0, 180, 10)
            np.testing.assert_allclose(crop, reference[:10, 50:230], atol=2e-6)
            np.testing.assert_allclose(default.render(self.photo, accelerated=True), reference, atol=.003)

    def test_interactive_preview_and_frozen_settings(self):
        for gate, edge in ((12, 2000), (56, 1440)):
            result = compare_preview(dict(material='reversal'), gate, edge)
            self.assertLess(abs(result['change']), .05)
        small = replace(self.photo, info=dict(native_width=6000, native_height=180))
        cfg = Settings(material='reversal', stock_grain=True, assist=False)
        recipe = self.room.resolve(cfg)
        native = replace(self.photo, info=dict(native_width=1456, native_height=18))
        self.assertIs(grain_preview.for_display(recipe, native), recipe)
        self.assertNotEqual(grain_preview.for_display(recipe, small).settings.finish.grain, 1.)
        self.assertEqual(recipe.settings.finish.grain, 1.)
        legacy = self.room.resolve(replace(cfg, stock_grain=False, area_grain=False))
        self.assertIs(grain_preview.for_display(legacy, small), legacy)

    def test_preview_at_different_film_exposures(self):
        params = dict(material='reversal', slide_stock='kodachrome64')
        low, high = [compare_preview(params, 36, 2000, ev=ev, seed=913) for ev in (-2, 2)]
        self.assertNotAlmostEqual(low['proof_rms'], high['proof_rms'])
        for result in (low, high):
            self.assertLess(abs(result['change']), .05)
        legacy = compare_preview(params, 36, 2000, ev=2, seed=913, area_grain=False)
        self.assertLess(abs(high['change']), abs(legacy['change']))

    def test_register_includes_opt_in_path(self):
        from unittest.mock import patch
        from filmcomputer.versions import history
        from research.stock_versions import check
        records = [r for r in history()['reversal'] if not r['revision'].endswith('-experiment-1')]
        with patch('research.stock_versions.history', return_value=dict(history(), reversal=records)):
            with self.assertRaisesRegex(ValueError, 'stock grain'):
                check()

    def test_grain_zero_leaves_other_effects_unchanged(self):
        for params in materials():
            base = Settings(**params, assist=False, finish=Finish(grain=0.),
                            asymmetric_dir=False, two_pop_grain=False,
                            highlight_recovery=False, bayer_chroma_clean=False)
            for accelerated in (False, True):
                def frame(enabled):
                    r = self.room.resolve(replace(base, stock_grain=enabled))
                    return r.render(self.photo, edge=180, accelerated=accelerated)
                np.testing.assert_array_equal(frame(False), frame(True))
        with self.assertRaises(ValueError):
            Settings(stock_grain='false')
