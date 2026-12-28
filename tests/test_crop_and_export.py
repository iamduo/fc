"""Tests for CropGeometry (straighten/rotate/flip), EXIF metadata preservation, output resize, and JPEG quality."""
import json
from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image

from filmcomputer.darkroom import Darkroom, Recipe, Settings, export, PLAIN
from filmcomputer.framing import CropGeometry, bounds, frame, source_bounds_for_region, transform_region
from filmcomputer.photo import load, write_image, sha256
from filmcomputer.worker import Workspace


class CropAndExportTests(unittest.TestCase):
    def _make_exif_jpeg(self, folder: Path, w: int = 120, h: int = 80) -> Path:
        path = folder / 'sample_exif.jpg'
        y, x = np.mgrid[0:h, 0:w]
        rgb = np.stack([
            np.clip((x / max(1, w - 1)) * 255, 0, 255),
            np.clip((y / max(1, h - 1)) * 255, 0, 255),
            np.full((h, w), 110),
        ], axis=-1).astype(np.uint8)
        im = Image.fromarray(rgb)
        exif = Image.Exif()
        exif[271] = 'Hasselblad'
        exif[272] = 'X2D 100C'
        exif[306] = '2026:07:14 18:22:10'
        exif[36867] = '2026:07:14 18:22:10'  # DateTimeOriginal
        exif[274] = 1
        exif[315] = 'Test Photographer'
        im.save(path, quality=95, exif=exif.tobytes())
        return path

    def test_discrete_rotate_and_flip_lossless_and_reproducible(self):
        h, w = 24, 36
        y, x = np.mgrid[0:h, 0:w]
        img = np.stack([x / float(w), y / float(h), (x + y) / float(w + h)], axis=-1).astype(np.float32)

        # 90 CW swaps dimensions and moves top-left (0,0) to top-right (0, h-1)
        g90 = CropGeometry(rotate=90)
        r90 = frame(img, None, g90)
        self.assertEqual(r90.shape, (w, h, 3))
        np.testing.assert_allclose(r90[0, h - 1], img[0, 0], atol=0.0)
        np.testing.assert_allclose(r90[w - 1, 0], img[h - 1, w - 1], atol=0.0)

        # 4×90 CW returns bit-identical image
        cur = img
        for _ in range(4):
            cur = frame(cur, None, g90)
        np.testing.assert_array_equal(cur, img)

        # Flip H and Flip V are exact involutions
        fh = CropGeometry(flip_h=True)
        fv = CropGeometry(flip_v=True)
        np.testing.assert_array_equal(frame(frame(img, None, fh), None, fh), img)
        np.testing.assert_array_equal(frame(frame(img, None, fv), None, fv), img)

        # Combined rotate + flip + crop matches region sampling identically
        g = CropGeometry(rotate=270, flip_h=True, flip_v=False, angle=0.0)
        crop = (0.1, 0.2, 0.6, 0.5)
        full = frame(img, crop, g)
        _, _, ow, oh = bounds(crop, w, h, g)
        self.assertEqual(full.shape[:2], (oh, ow))
        sx, sy, sw, sh = source_bounds_for_region(w, h, crop, g, 2, 3, ow - 4, oh - 5)
        sub = transform_region(img[sy:sy + sh, sx:sx + sw], sx, sy, w, h, crop, g, 2, 3, ow - 4, oh - 5)
        np.testing.assert_array_equal(sub, full[3:oh - 2, 2:ow - 2])

    def test_straighten_region_matches_full_transform(self):
        h, w = 80, 120
        y, x = np.mgrid[0:h, 0:w]
        img = np.stack([
            0.2 + 0.6 * np.sin(x / 10.0) ** 2,
            0.2 + 0.6 * np.cos(y / 9.0) ** 2,
            0.15 + 0.5 * ((x + y) / float(w + h)),
        ], axis=-1).astype(np.float32)

        g = CropGeometry(rotate=90, flip_h=True, angle=6.5)
        crop = (0.15, 0.15, 0.70, 0.70)
        full = frame(img, crop, g)
        _, _, ow, oh = bounds(crop, w, h, g)
        self.assertEqual(full.shape[:2], (oh, ow))
        self.assertTrue(np.isfinite(full).all())
        self.assertGreaterEqual(float(full.min()), 0.0)

        rx, ry, rw, rh = 10, 12, 30, 26
        sx, sy, sw, sh = source_bounds_for_region(w, h, crop, g, rx, ry, rw, rh)
        sub = transform_region(img[sy:sy + sh, sx:sx + sw], sx, sy, w, h, crop, g, rx, ry, rw, rh)
        np.testing.assert_allclose(sub, full[ry:ry + rh, rx:rx + rw], atol=1e-5)

    def test_exif_preserved_and_strippable_plus_resize_and_quality(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            src = self._make_exif_jpeg(folder, w=180, h=120)
            ph = load(src, edge=0)
            geom = CropGeometry(rotate=90, flip_h=False, flip_v=False, angle=3.0)
            cfg = Settings(material='neutral', assist=False, finish=PLAIN,
                           crop=(0.1, 0.1, 0.8, 0.8), geometry=geom)
            rec = Darkroom(ph).resolve(cfg)

            # Export JPEG with EXIF preserved + output_edge resize + quality=82
            out_jpg = folder / 'out.jpg'
            info = export(rec, ph, out_jpg, output_edge=90, jpeg_quality=82, preserve_metadata=True)
            self.assertEqual(max(info['width'], info['height']), 90)
            self.assertEqual(info['output_edge'], 90)
            self.assertEqual(info['jpeg_quality'], 82)
            # Rotated 90° -> portrait (height > width)
            self.assertGreater(info['height'], info['width'])

            with Image.open(out_jpg) as im:
                self.assertEqual(im.size, (info['width'], info['height']))
                ex = im.getexif()
                self.assertEqual(ex.get(271), 'Hasselblad')
                self.assertEqual(ex.get(272), 'X2D 100C')
                self.assertEqual(ex.get(274), 1)
                self.assertEqual(ex.get(305), 'Film Computer')
                self.assertEqual(ex.get(306), '2026:07:14 18:22:10')

            # Export JPEG with quality=98 is strictly larger than quality=65 at same size
            q_low = folder / 'q65.jpg'
            q_high = folder / 'q98.jpg'
            export(rec, ph, q_low, jpeg_quality=65, preserve_metadata=False, sidecar=False)
            export(rec, ph, q_high, jpeg_quality=98, preserve_metadata=False, sidecar=False)
            self.assertLess(q_low.stat().st_size, q_high.stat().st_size)
            with Image.open(q_low) as im:
                ex = im.getexif()
                self.assertIsNone(ex.get(271))
                self.assertIsNone(ex.get(272))

            # Export 16-bit PNG & TIFF preserve EXIF and never upscale when output_edge > cropped size
            out_png = folder / 'out.png'
            info_png = export(rec, ph, out_png, output_edge=5000, preserve_metadata=True)
            # 180x120 rotated 90 -> 120x180, cropped 0.8 -> 96x144 (never upscaled to 5000!)
            self.assertEqual((info_png['width'], info_png['height']), (96, 144))

            out_tif = folder / 'out.tif'
            export(rec, ph, out_tif, preserve_metadata=True, sidecar=False)
            with Image.open(out_tif) as im:
                ex = im.getexif()
                self.assertEqual(ex.get(271), 'Hasselblad')
                self.assertEqual(ex.get(272), 'X2D 100C')

            # Recipe round-trip preserves geometry and omits geometry when identity
            saved = json.loads((folder / 'out.jpg.film.json').read_text())
            self.assertEqual(saved['settings']['geometry']['rotate'], 90)
            self.assertAlmostEqual(saved['settings']['geometry']['angle'], 3.0, places=4)
            replayed = Recipe.parse(saved)
            self.assertEqual(replayed.settings.geometry, geom)

            plain_rec = Darkroom(ph).resolve(Settings(material='neutral', assist=False, finish=PLAIN))
            self.assertNotIn('geometry', plain_rec.as_dict()['settings'])

    def test_worker_preview_detail_and_export_with_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            src = self._make_exif_jpeg(folder, w=160, h=100)
            ws = Workspace(folder / 'work')
            (folder / 'work').mkdir()
            settings = Settings(material='neutral', assist=False, finish=PLAIN,
                                crop=(0.1, 0.1, 0.8, 0.8),
                                geometry=CropGeometry(rotate=90, flip_h=True, angle=-4.0))
            req_settings = {
                'material': 'neutral', 'assist': False,
                'finish': {'grain': 0, 'halation': 0, 'diffusion': 0, 'gate_mm': 36, 'seed': 137},
                'crop': [0.1, 0.1, 0.8, 0.8],
                'geometry': {'rotate': 90, 'flip_h': True, 'flip_v': False, 'angle': -4.0},
            }
            cur = ws.execute({'source': str(src), 'mode': 'current', 'settings': req_settings,
                              'edge': 240, 'linear_surface': True})
            self.assertTrue(cur['ok'])
            w_out, h_out = cur['surface_sizes'][0]
            self.assertGreater(h_out, w_out)

            det = ws.execute({'source': str(src), 'mode': 'detail', 'settings': req_settings,
                              'point': [0.5, 0.5], 'viewport': [64, 64], 'linear_surface': True})
            self.assertTrue(det['ok'])
            self.assertEqual(det['surface_sizes'][0], [64, 64])


if __name__ == '__main__':
    unittest.main()
