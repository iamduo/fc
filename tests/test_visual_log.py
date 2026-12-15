import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np
from filmcomputer import photo
from filmcomputer.darkroom import Recipe
from filmcomputer.types import STOCKS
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
