"""RAW cleanup belongs to the captured frame, independent of film and grain."""
from dataclasses import replace
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
import tifffile

from filmcomputer import bw_stocks, photo
from filmcomputer.__main__ import main
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings, export
from filmcomputer.types import NEGATIVES, SLIDES
from filmcomputer.worker import Workspace


def write_bayer_dng(path):
    """Synthetic noisy neutral ramp with enough tonal bins for the variance fit."""
    signal = np.geomspace(128, 32000, 512)
    raw = np.random.default_rng(8).normal(512 + signal, np.sqrt(14 * signal + 64), (320, len(signal)))
    identity = tuple(v for x in np.eye(3, dtype=int).flat for v in (int(x), 1))
    tags = [
        (271, 's', 0, 'Film Computer', False), (272, 's', 0, 'Test', False),
        (33421, 'H', 2, (2, 2), False), (33422, 'B', 4, (0, 1, 1, 2), False),
        (50706, 'B', 4, (1, 4, 0, 0), False), (50707, 'B', 4, (1, 1, 0, 0), False),
        (50708, 's', 0, 'Film Computer Test', False), (50714, 'H', 1, 512, False),
        (50717, 'I', 1, 65535, False), (50721, '2i', 9, identity, False),
        (50728, '2I', 3, (1, 1, 1, 1, 1, 1), False), (50778, 'H', 1, 21, False),
    ]
    tifffile.imwrite(path, raw.clip(0, 65535).astype(np.uint16), photometric=32803,
                     metadata=None, extratags=tags)


class RawChromaTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.path = self.folder / 'ramp.dng'
        write_bayer_dng(self.path)

    def test_all_profiles_and_grain_modes_keep_the_stock_revision(self):
        families = [dict(material='negative', negative_stock=key) for key in NEGATIVES]
        families += [dict(material='reversal', slide_stock=key) for key in SLIDES]
        families += [dict(material='bw', bw_stock=key) for key in bw_stocks.BW_CODES]
        families += [dict(material=key) for key in ('neutral', 'natural', 'original', 'instant')]
        for family in families:
            for opts in ({}, {'area_grain': False}, {'stock_grain': True}):
                with self.subTest(**family, **opts):
                    cfg = Settings(**family, **opts)
                    self.assertTrue(cfg.use_raw_chroma_clean)
                    self.assertTrue(replace(cfg, finish=Finish(grain=0)).use_raw_chroma_clean)
                    legacy = replace(cfg, raw_chroma_clean=False)
                    self.assertEqual(legacy.use_raw_chroma_clean, cfg.use_bayer_chroma_clean)
                    self.assertEqual(legacy.renderer, cfg.renderer)
        with self.assertRaises(ValueError):
            Settings.parse(dict(raw_chroma_clean='false'))

    def test_decode_mismatch_reloads_and_replays_both_directions(self):
        fresh = photo.load(self.path)
        old = photo.load(self.path, bayer_chroma_clean_enabled=False)
        def chroma(image):
            return np.std(image.rgb[..., 0] - image.rgb[..., 1])
        self.assertLess(chroma(fresh), 0.4 * chroma(old))
        for enabled, source, stale in [(True, fresh, old), (False, old, fresh)]:
            settings = Settings(material='original', assist=False, finish=Finish(grain=0))
            recipe = Darkroom(source).resolve(settings)
            data = recipe.as_dict()
            self.assertEqual('raw_chroma_clean' in data['settings'], enabled)
            self.assertNotIn('bayer_chroma_clean', data['settings'])
            replay = Recipe.parse(data)
            self.assertTrue(replay.matches_profile(source))
            self.assertFalse(replay.matches_profile(stale))
            dest = self.folder / f'{enabled}.png'
            export(replay, stale, dest, edge=0)
            expected = self.folder / f'expected-{enabled}.png'
            export(recipe, source, expected, edge=0)
            self.assertEqual(expected.read_bytes(), dest.read_bytes())
        self.assertNotEqual((self.folder / 'True.png').read_bytes(), (self.folder / 'False.png').read_bytes())

    def test_fidelity_replays_once_and_dormant_legacy_flags_stay_off(self):
        raw = photo.load(self.path, highlight_recovery=True)
        rec = Darkroom(raw).resolve(Settings(assist=False))
        before = rec.as_dict()
        self.assertTrue(before['settings'].pop('raw_chroma_clean'))
        self.assertTrue(before['settings']['bayer_chroma_clean'])
        old = Recipe.parse(before)
        self.assertTrue(old.matches_profile(raw))
        self.assertEqual(old.as_dict(), before)
        self.assertEqual(old.model, rec.model)
        self.assertFalse(replace(old.settings, material='reversal').use_raw_chroma_clean)
        self.assertTrue(replace(rec.settings, material='reversal').use_raw_chroma_clean)

    def test_worker_frozen_compare_and_cache(self):
        desk = Workspace(self.folder)
        cfg = dict(material='original', assist=False, finish=dict(grain=0))
        def render(settings, **kwargs):
            reply = desk.execute(dict(source=str(self.path), settings=settings, linear_surface=True,
                                      freeze_decision=True, **kwargs))
            return reply, Path(reply['paths'][0]).read_bytes()
        new, proof = render(cfg)
        self.assertTrue(new['settings']['raw_chroma_clean'])
        legacy, old_proof = render(dict(cfg, raw_chroma_clean=False))
        self.assertNotEqual(proof, old_proof)
        self.assertNotIn('raw_chroma_clean', legacy['settings'])
        self.assertEqual(render(cfg, frozen=legacy['frozen'])[1], old_proof)
        self.assertEqual(render(cfg, frozen=new['frozen'])[1], proof)
        self.assertEqual(render(cfg, mode='compare')[1], render(dict(cfg, material='neutral'))[1])
        self.assertEqual(render(dict(cfg, material='negative'), mode='compare')[1],
                         render(dict(cfg, material='neutral'))[1])

    def test_legacy_sample_cache_uses_uncleaned_pixels_on_miss_and_hit(self):
        from research import library
        sample = self.folder.resolve() / 'FilmComputerPublicRAWs' / 'p02.raf'
        sample.parent.mkdir()
        sample.write_bytes(self.path.read_bytes())
        cache = self.folder / '.work' / 'cache'
        cache.mkdir(parents=True)
        raw = photo.load(sample, auto_exposure=True, bayer_chroma_clean_enabled=False)
        old = Darkroom(raw).resolve(Settings(material='reversal', assist=False))
        (cache / 'sources.json').write_text(json.dumps({'p02': {'path': str(sample), 'sha256': raw.digest}}))
        with patch.object(library, 'HOME', self.folder), patch.object(library, 'CACHE', cache):
            with patch.object(library, 'load', wraps=photo.load) as load:
                for _ in range(2):
                    cached, _ = Workspace._sample_or_decode(sample, True, auto_exposure=True)
                    self.assertTrue(old.matches_profile(cached))
                    np.testing.assert_array_equal(cached.rgb, raw.rgb)
                self.assertEqual(load.call_count, 1)

    def test_cli_standard_negative_keeps_new_raw_default(self):
        for enabled in (True, False):
            target = self.folder / f'standard-{enabled}.png'
            args = ['film', str(self.path), str(target), '--legacy-negative', '--plain', '--edge', '160']
            with patch.object(sys, 'argv', args if enabled else args + ['--no-bayer-chroma-clean']):
                main()
            recipe = Recipe.parse(json.loads(Path(str(target) + '.film.json').read_text()))
            self.assertFalse(recipe.settings.use_bayer_chroma_clean)
            self.assertEqual(recipe.settings.use_raw_chroma_clean, enabled)

    def test_cli_new_raw_opt_out_and_historical_replay(self):
        outputs = []
        for label, extra in [('new', []), ('old', ['--no-bayer-chroma-clean'])]:
            target = self.folder / f'{label}.png'
            args = ['film', str(self.path), str(target), '--material', 'reversal', '--plain', '--edge', '160']
            with patch.object(sys, 'argv', args + extra):
                main()
            sidecar = Path(str(target) + '.film.json')
            self.assertEqual('raw_chroma_clean' in json.loads(sidecar.read_text())['settings'], label == 'new')
            replay = self.folder / f'{label}-replay.png'
            with patch.object(sys, 'argv', ['film', str(self.path), str(replay), '--replay', str(sidecar)]):
                main()
            outputs.append(target.read_bytes())
            self.assertEqual(outputs[-1], replay.read_bytes())
        self.assertNotEqual(*outputs)
        sdr = photo.load(target)
        self.assertNotIn('raw_chroma_clean', Darkroom(sdr).resolve(Settings(assist=False)).as_dict()['settings'])
