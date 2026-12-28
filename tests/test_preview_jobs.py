from contextlib import closing
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
import time
from unittest import TestCase
from unittest.mock import patch

import numpy as np

from filmcomputer.photo import write_image
from filmcomputer.preview_jobs import PreviewJobs
from filmcomputer.worker import Workspace


class PreviewJobsTest(TestCase):
    def setUp(self):
        root = Path(self.enterContext(TemporaryDirectory()))
        photo = root/'photo.png'
        write_image(photo, np.random.default_rng(8).random((258, 392, 3), dtype='f'))
        self.request = dict(mode='current', source=str(photo), settings=dict(assist=False),
                            edge=240, linear_surface=True)
        self.desk = Workspace(root)
        self.jobs = self.enterContext(closing(PreviewJobs(self.desk)))
        self.jobs.execute(self.request)

    def wait(self, key):
        for _ in range(2000):
            result = self.jobs.execute(dict(mode='poll', job=key))
            if not result.get('pending'):
                return result
            time.sleep(.005)
        self.fail('Preview did not finish')

    def test_edit_during_refinement_preserves_newer_decision_and_pixels(self):
        entered, resume = Event(), Event()
        from filmcomputer import preview
        render = preview.cpu

        def blocked(rgb, *args, **kwargs):
            if rgb.shape[1] == 392:
                entered.set()
                self.assertTrue(resume.wait(5))
            return render(rgb, *args, **kwargs)

        with patch.object(preview, 'cpu', blocked), patch('filmcomputer.metal.available', return_value=False):
            try:
                self.jobs.execute(dict(self.request, job='full', settled=True))
                self.assertTrue(entered.wait(5))
                edit = self.jobs.execute(dict(self.request, settings=dict(assist=False, manual={'film_ev': .4})))
                path = Path(edit['paths'][0])
                pixels = path.read_bytes()
                self.assertTrue(self.jobs.execute(dict(mode='poll', job='full'))['pending'])
            finally:
                resume.set()
            full = self.wait('full')
        self.assertEqual(full['resolved']['film_ev'], 0.)
        self.assertEqual(self.desk.last.final.film_ev, .4)
        self.assertNotEqual(full['paths'], edit['paths'])
        self.assertEqual(path.read_bytes(), pixels)

    def test_replacement_and_late_cancel_do_not_disturb_other_lanes(self):
        self.jobs.execute(dict(self.request, job='old', settled=True))
        self.jobs.execute(dict(self.request, job='latest', settled=True))
        self.jobs.execute(dict(mode='cancel', job='old'))
        self.jobs.execute(dict(self.request, job='strip', mode='scale', axis='film_ev'))
        with self.assertRaises(ValueError):
            self.wait('old')
        full, strip = self.wait('latest'), self.wait('strip')
        self.assertTrue(full['settled'])
        self.assertEqual(len(strip['paths']), 5)
        self.assertTrue(set(full['paths']).isdisjoint(strip['paths']))
        with self.assertRaises(ValueError):
            self.jobs.execute(dict(self.request, job='bad', mode='export'))

    def test_export_cancels_running_preview_lanes(self):
        entered, release = Event(), Event()
        from filmcomputer import preview
        render = preview.cpu

        def slow_preview(rgb, *args, **kwargs):
            entered.set()
            release.wait(2)
            return render(rgb, *args, **kwargs)

        out = Path(self.desk.root)/'exported.jpg'
        with patch.object(preview, 'cpu', slow_preview), patch('filmcomputer.metal.available', return_value=False):
            self.jobs.execute(dict(self.request, job='bg-full', settled=True))
            self.assertTrue(entered.wait(5))
            reply = self.jobs.execute(dict(self.request, mode='export', target=str(out), accelerated=True))
            release.set()
        self.assertTrue(reply['ok'])
        self.assertTrue(out.exists())
        with self.assertRaises(ValueError):
            self.jobs.execute(dict(mode='poll', job='bg-full'))

    def test_scan_components_only_supersede_their_own_previews(self):
        requests = {
            'draft': dict(scan_preview=True),
            'original': dict(scan_preview=True, scan_role='baseline', bypass_scan=True),
            'pinned': dict(scan_preview=True, scan_role='pinned'),
            'strip': dict(mode='scan_scale', axis='midtones', stops=[-40,-20,0,20,40]),
            'grid': dict(mode='scan_outputs'),
            'sample': dict(mode='scan_sample_neutral'),
            'balance': dict(mode='scan_suggest_balance'),
            'detail': dict(mode='detail', split=True, viewport=[96,64]),
            'loupe': dict(mode='detail', split=True, scan_role='loupe', viewport=[64,64]),
        }
        with patch('filmcomputer.metal.available', return_value=False):
            self.jobs.execute(dict(self.request, job='old', scan_preview=True))
            for key, request in requests.items():
                self.jobs.execute(dict(self.request, job=key, **request))
            with self.assertRaisesRegex(ValueError, 'superseded'):
                self.wait('old')
            paths = set()
            for key in requests:
                reply = self.wait(key)
                self.assertTrue(reply['ok'])
                current = set(reply.get('paths', []))
                self.assertTrue(paths.isdisjoint(current))
                paths.update(current)
