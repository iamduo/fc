import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np
import tifffile

from filmcomputer.photo import load
from filmcomputer.darkroom import Darkroom, Settings, Recipe
from filmcomputer.worker import Workspace


class TIFF(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name)/'chart.tiff'
        self.p3 = Path('/System/Library/ColorSync/Profiles/Display P3.icc').read_bytes()

    def test_precision_and_recipe(self):
        ramp = np.arange(65536, dtype=np.uint16).reshape(256, 256, 1)
        tifffile.imwrite(self.path, np.repeat(ramp, 3, axis=2), iccprofile=self.p3)
        photo = load(self.path)
        self.assertTrue(np.all(np.diff(photo.rgb[:,:,0].ravel()) > 0))
        old = load(self.path, wide_tiff=False)
        self.assertEqual(len(np.unique(old.rgb[:,:,0])), 256)
        recipe = Darkroom(photo).resolve(Settings(material='neutral', assist=False)).as_dict()
        self.assertTrue(Recipe.parse(recipe).settings.wide_tiff)
        file = self.path.with_suffix('.json')
        worker = Workspace(self.path.parent)
        for wide in (True, False, True):
            saved = json.loads(json.dumps(recipe))
            if not wide:
                saved['settings'].pop('wide_tiff')
            file.write_text(json.dumps(saved))
            worker.execute(dict(mode='load', source=str(self.path), recipe=str(file)))
            np.testing.assert_array_equal(worker.full.rgb, (photo if wide else old).rgb)

    def test_scaled_scan_preview_uses_native_float_buffer(self):
        chart = np.full((96, 144, 3), 32768, dtype=np.uint16)
        tifffile.imwrite(self.path, chart, iccprofile=self.p3)
        preview, native = load(self.path, edge=72, with_native=True)
        self.assertEqual(preview.rgb.shape, (48, 72, 3))
        self.assertEqual(native.rgb.shape, (96, 144, 3))
        np.testing.assert_allclose(preview.rgb, native.rgb[::2, ::2], atol=1e-6)

    def test_color_orientation_and_transparency(self):
        pixels = np.array([[[65535,0,0,65535],[0,0,0,0]]], dtype=np.uint16)
        tifffile.imwrite(self.path, pixels, iccprofile=self.p3, photometric='rgb',
                         extrasamples='unassalpha', extratags=[(274,'H',1,6,False)])
        rgb = load(self.path).rgb
        self.assertEqual(rgb.shape,(2,1,3))
        np.testing.assert_allclose(rgb[0,0], [.7641,.04637,0], atol=.001)
        self.assertTrue(np.all(rgb[1,0] > 4))

    def test_untagged_multistrip(self):
        chart = np.zeros((1100,1024,3), dtype=np.uint16)
        chart[1023:1025] = 32768
        tifffile.imwrite(self.path, chart, rowsperstrip=64)
        rgb = load(self.path).rgb
        np.testing.assert_allclose(rgb, load(self.path, wide_tiff=False).rgb, atol=.0001)

    def test_all_orientations(self):
        image = np.arange(18, dtype=np.uint16).reshape(2,3,3)*3000
        tifffile.imwrite(self.path, image, photometric='rgb')
        a = load(self.path).rgb
        transposed = a.transpose(1,0,2)
        for tag, expected in enumerate((a, a[:,::-1], a[::-1,::-1], a[::-1],
                                        transposed, transposed[:,::-1],
                                        transposed[::-1,::-1], transposed[::-1]), 1):
            tifffile.imwrite(self.path, image, photometric='rgb', extratags=[(274,'H',1,tag,False)])
            np.testing.assert_array_equal(load(self.path).rgb, expected)
