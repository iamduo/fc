import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np
from filmcomputer import catalog, emulsions, photo
from filmcomputer.darkroom import Recipe
from filmcomputer.types import SLIDES, STOCKS
from filmcomputer.versions import history
from research import stock_versions
from research import visual_log as log


class VisualLogTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.root = self.base / 'log'
        self.source = self.base / 'input.png'
        photo.write_image(self.source, np.random.default_rng(31).uniform(.03,.7,(62,74,3)).astype('f'))
        log.pin(self.root, self.source, [('Center', 14, 8, 36, 28)])

    def test_lightbox_changes_only_the_slide_views_and_keeps_lab_scan_replay(self):
        log.record(self.root, 'Lab Scan', 'Clear film is white')
        log.record(self.root, 'Lightbox', 'D50 lamp is white', slide_view='lightbox')
        _, (base, trial) = log.catalog(self.root, verify=True)
        for stock, item in trial['stocks'].items():
            previous = base['stocks'][stock]
            slide = stock in SLIDES.values()
            for name in item['views'].values():
                self.assertEqual(base['files'][name] != trial['files'][name], slide)
            if not slide:
                self.assertEqual(item, previous)
                continue
            expected_base = '-v1' if catalog.is_custom(stock) else '-v2'
            expected_box = '-v2-lightbox' if catalog.is_custom(stock) else '-v3-lightbox'
            self.assertTrue(previous['revision'].endswith(expected_base), (stock, previous['revision']))
            self.assertTrue(item['revision'].endswith(expected_box), (stock, item['revision']))
            self.assertEqual(item['profiles'], previous['profiles'])
            for mode, data in item['recipes'].items():
                old = previous['recipes'][mode]
                self.assertNotIn('slide_view', old['settings'])
                self.assertEqual(Recipe.parse(old).settings.slide_view, 'lab_scan')
                self.assertEqual(data['settings'], dict(old['settings'], slide_view='lightbox'))
                self.assertEqual(Recipe.parse(data).model, item['register']['reference_sha256'])

    def test_lightbox_requires_matching_profile_and_both_renderers(self):
        records = history()['reversal']
        entry = stock_versions.lightbox_entry('reversal', records)
        for key in ('reference_sha256', 'accelerated_sha256', 'profiles'):
            changed = dict(entry, **{key: {} if key == 'profiles' else 'f' * 64})
            revisions = [changed if r == entry else r for r in records]
            with self.subTest(key=key), patch.object(stock_versions, 'history',
                                                    return_value=dict(history(), reversal=revisions)):
                with self.assertRaisesRegex(ValueError, 'Lightbox'):
                    stock_versions.check()

    def test_stock_grain_experiment(self):
        log.record(self.root, 'Baseline', 'v1')
        log.record(self.root, 'Stock grain', 'Same slider', stock_grain=True)
        _, (original, trial) = log.catalog(self.root, verify=True)
        self.assertTrue(trial['experiment'] and trial['stock_grain'])
        for stock, item in trial['stocks'].items():
            for mode, data in item['recipes'].items():
                recipe = Recipe.parse(data)
                previous = Recipe.parse(original['stocks'][stock]['recipes'][mode])
                self.assertEqual(recipe.settings.finish, previous.settings.finish)
                self.assertEqual(recipe.settings.use_stock_grain,
                                 stock != 'neutral' and not catalog.is_custom(stock))
            for key, file in item['views'].items():
                self.assertEqual(original['files'][file] == trial['files'][file],
                                 stock not in ('negative', 'reversal', 'provia100f', 'velvia100', 'kodachrome64')
                                 or (stock != 'negative' and key in ('frame', '0-plain')))

    def test_repeatable_captures_and_offline_index(self):
        with self.assertRaises(FileExistsError):
            log.pin(self.root, self.source, [])
        self.source.unlink()  # The log no longer depends on the import location.
        page = log.record(self.root, 'Baseline', 'A </script> & <script>alert(1)</script>')
        first = self.root / 'runs/000001/manifest.json'
        original = first.read_bytes()
        log.record(self.root, 'Replay', 'Repeat without changing the renderer')
        self.assertEqual(first.read_bytes(), original)
        plan, runs = log.catalog(self.root, verify=True)
        self.assertEqual([r['id'] for r in runs], ['000001', '000002'])
        self.assertEqual(set(runs[0]['stocks']), STOCKS)
        self.assertEqual(runs[0]['files'], runs[1]['files'])
        self.assertEqual(plan['crops'][0]['box'], [14,8,36,28])
        for stock, item in runs[0]['stocks'].items():
            for mode, data in item['recipes'].items():
                recipe = Recipe.parse(data)
                self.assertFalse(recipe.settings.assist or recipe.settings.filtered)
                self.assertEqual(recipe.source, plan['source']['sha256'])
                self.assertEqual(recipe.settings.stock, stock)
                self.assertIn('0-'+mode, item['views'])
                if mode != 'plain':
                    self.assertEqual(recipe.settings.finish.gate_mm, int(mode))
            self.assertEqual(len(item['views']), 2 if stock=='neutral' else 4)
        html = page.read_text()
        self.assertNotIn('<script>alert', html)
        self.assertNotIn(str(self.base), html)
        data = html.split('id="data">',1)[1].split('</script>',1)[0]
        self.assertEqual(json.loads(data)['runs'], runs)
        self.assertEqual(log.rebuild(self.root, verify=True).read_text(), html)
        proof = self.root / 'runs/000001/neutral-frame.png'
        proof.chmod(0o600)
        proof.write_bytes(b'damaged')
        with self.assertRaisesRegex(ValueError, 'Changed proof'):
            log.rebuild(self.root, verify=True)

    def test_changed_input_or_failed_render_cannot_replace_history(self):
        with patch.object(log, 'capture', side_effect=RuntimeError('aborted')):
            with self.assertRaisesRegex(RuntimeError, 'aborted'):
                log.record(self.root, 'First', 'Interrupted run')
        self.assertEqual(log.catalog(self.root)[1], [])
        with patch.object(log, 'pixels', return_value='changed'):
            with self.assertRaisesRegex(ValueError, 'Decoded input changed'):
                log.record(self.root, 'Retry', 'Decoder changed')
        pinned = self.root / 'anchor/source.png'
        pinned.chmod(0o600)
        pinned.write_bytes(b'wrong photo')
        with self.assertRaisesRegex(ValueError, 'different source'):
            log.record(self.root, 'Retry', 'Original changed')
        self.assertFalse((self.root / 'index.html').exists())

    def test_exposure_experiment_keeps_the_original_and_copies_only_the_pin(self):
        from research import slide_character as study
        log.record(self.root, 'Replay', 'Hold revision 1', legacy=True)
        path = self.root / 'runs/000001/manifest.json'
        before = path.read_bytes()
        plan, _ = log.catalog(self.root)
        pinned = photo.load(self.root / 'anchor/source.png', edge=plan['edge'])
        folder = self.base / 'study'
        folder.mkdir()
        row = dict(id='pin', **study.sweep(folder, 1, pinned))
        data = dict(rows=[dict(id='unrelated'), row], edge=study.EDGE, stocks=study.reference())
        record = folder / 'measurements.json'
        log.save(record, data)
        for key in ('source', 'pixels', 'anchor'):
            with patch.dict(row, {key: 'changed'}):
                log.save(record, data)
                with self.assertRaisesRegex(ValueError, 'different pinned input'):
                    log.attach_sweep(self.root, '000001', folder)
        with patch.dict(data['stocks']['ektachrome100'], {'revision': 'unregistered'}):
            log.save(record, data)
            with self.assertRaisesRegex(ValueError, 'stock revision'):
                log.attach_sweep(self.root, '000001', folder)
        log.save(record, data)
        page = log.attach_sweep(self.root, '000001', folder)
        self.assertEqual(before, path.read_bytes())
        with self.assertRaises(FileExistsError):
            log.attach_sweep(self.root, '000001', folder)
        runs = log.catalog(self.root, verify=True)[1]
        self.assertTrue(runs[0]['experiment'])
        self.assertEqual(len(runs[0]['sweep']['frames']), 10)
        saved = list((self.root / 'experiments/000001').glob('*.png'))
        self.assertEqual(len(saved), 20)
        self.assertNotIn('unrelated', page.read_text())
        saved[0].chmod(0o600)
        saved[0].write_bytes(b'changed')
        with self.assertRaisesRegex(ValueError, 'experiment proof'):
            log.rebuild(self.root, verify=True)

    def test_isolation_keeps_the_standard_proofs_and_recipe_settings(self):
        log.record(self.root, 'Baseline', 'Before')
        log.record(self.root, 'Effects', 'One at a time', isolate=True)
        plan, (before, run) = log.catalog(self.root, verify=True)
        self.assertTrue(run['experiment'] and run['isolated'])
        self.assertTrue(before['files'].items() <= run['files'].items())
        self.assertEqual(run['stocks']['neutral'], before['stocks']['neutral'])
        for name in STOCKS - {'neutral'}:
            item = run['stocks'][name]
            for gate in ('56', '90'):
                original = plan['finishes'][gate]
                for effect in ('grain', 'diffusion', 'halation'):
                    mode = gate + '-' + effect
                    recipe = Recipe.parse(item['recipes'][mode])
                    self.assertIn('0-' + mode, item['views'])
                    self.assertEqual(recipe.settings.finish.seed, original['seed'])
                    self.assertEqual(recipe.settings.finish.gate_mm, int(gate))
                    for k in ('grain', 'diffusion', 'halation'):
                        self.assertEqual(getattr(recipe.settings.finish, k),
                                         original[k] if k == effect else 0.)

    def test_grain_trial_changes_only_the_slider_and_keeps_every_baseline_view(self):
        from research.stock_texture import GRAIN_TRIAL
        log.record(self.root, 'Reference', 'Unchanged', legacy=True)
        log.record(self.root, 'Trial', 'Separate crop recipes', grain_trial=GRAIN_TRIAL)
        _, (base, trial) = log.catalog(self.root, verify=True)
        self.assertTrue(trial['experiment'])
        self.assertTrue(base['files'].items() <= trial['files'].items())
        self.assertEqual(len(trial['files']) - len(base['files']), 8)
        for stock, item in trial['stocks'].items():
            if stock not in GRAIN_TRIAL:
                self.assertEqual(item, base['stocks'][stock])
                continue
            for gate in ('56', '90'):
                data = item['recipes'][gate + '-trial']
                settings = Recipe.parse(data).settings.finish
                self.assertEqual(settings.grain, GRAIN_TRIAL[stock])
                expected = base['stocks'][stock]['recipes'][gate]
                expected['settings']['finish']['grain'] = GRAIN_TRIAL[stock]
                self.assertEqual(data, expected)
