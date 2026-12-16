"""Revision 1 display response and the controls of the comparison itself."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np
from filmcomputer import photo, spectra
from research import slide_character as study


class SlideCharacterTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = study.chart()

    def patch(self, name, light='D55'):
        return [r for r in self.rows if r['patch'] == name and r['light'] == light]

    def test_fixed_anchor_and_reference_luminance(self):
        self.assertEqual(len(self.rows), 3 * 5 * 29)
        self.assertEqual(len({(r['light'], r['ev'], r['patch']) for r in self.rows}), len(self.rows))
        for light in study.LIGHTS:
            steps = self.patch('18% gray', light)
            self.assertEqual([r['ev'] for r in steps], list(study.STEPS))
            rgb = np.asarray([r['rgb'] for r in steps])
            np.testing.assert_allclose(rgb[2], .18, atol=1e-9)
            np.testing.assert_allclose(rgb @ spectra.SRGB_TO_XYZ[1] * 100, [
                [1.6301, 1.8585], [6.4089, 6.4738], [18., 18.],
                [39.4873, 42.6816], [68.3853, 75.8429]], atol=.0001)

    def test_color_and_detail_sentinels(self):
        red = [self.patch('red', source)[2]['de'] for source in study.LIGHTS]
        np.testing.assert_allclose(red, [7.7058, 7.3716, 8.5174], atol=.001)
        for name, expected in [('light skin', .4734), ('dark skin', -3.2861)]:
            e100, provia = self.patch(name)[2]['lab']
            self.assertAlmostEqual(provia[2] - e100[2], expected, places=3)
        for a, b, expected in [('2.25% gray', '4.5% gray', [10.1876, 10.4924]),
                               ('72% gray', '90% gray', [3.8272, 3.5231])]:
            lo, hi = (np.asarray(self.patch(k)[2]['lab']) for k in (a, b))
            np.testing.assert_allclose((hi-lo)[:, 0], expected, atol=.001)

    def test_direction_and_symmetry(self):
        a, b = np.full((2, 3), .18), np.full((2, 3), .36)
        np.testing.assert_allclose(study.lab(np.array([[0.,0.,0.],[1.,1.,1.]])),
                                   [[0,0,0],[100,0,0]], atol=1e-9)
        ab, ba = study.differences(a, b), study.differences(b, a)
        self.assertGreater(ab['dL'], 0)
        self.assertAlmostEqual(ab['dL'], -ba['dL'])
        self.assertAlmostEqual(ab['median'], ba['median'])
        self.assertEqual(study.differences(a, a)['p95'], 0)

    def test_sweep_replay_and_pin_exclusion(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            path = folder / 'source.png'
            photo.write_image(path, np.random.default_rng(11).uniform(.02, .5, (64, 80, 3)))
            source = photo.load(path)
            result = study.sweep(folder, 1, source)
            self.assertEqual(result['anchor'], source.anchor)
            self.assertEqual(result['source'], source.digest)
            files = set()
            for mode in ('manual', 'assisted'):
                for step, ev in zip(result[mode], study.STEPS, strict=True):
                    self.assertEqual(step['ev'], ev)
                    for side, image in enumerate(step['images']):
                        files.add(image['file'])
                        self.assertEqual(photo.sha256(folder / image['file']), image['sha256'])
                        controls = image['controls']
                        base = result[mode][2]['images'][side]['controls']
                        self.assertAlmostEqual(controls['film_ev'], ev + base['film_ev'])
                        if mode == 'manual':
                            self.assertEqual(image['status'], 'manual')
                            self.assertEqual(controls['film_ev'], ev)
                            self.assertEqual((controls['tint'], controls['warmth']), (0, 0))
            self.assertEqual(len(files), 20)
            rows = [dict(id='a', **result)]
            self.assertEqual(study.overview(rows), study.overview(rows + [dict(id='pin')]))

    def test_embedded_titles_are_inert(self):
        payload = dict(name='</script><script>unexpected()</script>')
        page = study.document(payload)
        self.assertNotIn(payload['name'], page)
        self.assertEqual(json.loads(page.split('id="data">')[1].split('</script>')[0]), payload)
