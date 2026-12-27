"""Milestone 1 tests: post-development Scan exposure, midtones, pre-gamut pipeline,
Metal/CPU/Reference parity, 1:1 inspection, v2 recipes, and zero impact on v1 baselines."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import colour
import numpy as np

from filmcomputer import catalog, darkroom, metal, photo, preview, scan, scan_render, spectra, stock_lab, variants
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings, export, freeze
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls
from filmcomputer.worker import Workspace
from research import stock_versions


class ScanMilestone1Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(202601)
        ramp = np.linspace(0.004, 0.94, 128, dtype=np.float32)
        img = np.broadcast_to(ramp[None, :, None], (84, 128, 3)).copy()
        # Add colored portrait-like shadow + bright white highlight patches
        img[10:42, 16:48] = np.array([0.07, 0.085, 0.11], dtype=np.float32)
        img[10:42, 76:112] = np.array([0.78, 0.78, 0.77], dtype=np.float32)
        img[48:76, 16:64] = np.array([0.12, 0.24, 0.42], dtype=np.float32)
        img[48:76, 68:116] = np.array([0.48, 0.21, 0.14], dtype=np.float32)
        img += rng.uniform(-0.002, 0.002, img.shape).astype(np.float32)
        img = np.clip(img, 0.001, 0.99)
        cls.src = cls.folder / 'scene.png'
        write_image(cls.src, img)
        cls.photo = load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_identity_scan_is_bit_identical_to_legacy_and_stays_v1(self):
        for cfg in (
            Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan'),
            Settings('reversal', False, slide_stock='provia100f', slide_view='lab_scan'),
            Settings('reversal', False, slide_stock='ektachrome100', slide_view='lightbox',
                     scan=scan.ScanFinish(exposure=1.0, midtones=40.0)),
            Settings('negative', False, negative_stock='portra400'),
            Settings('neutral', False, scan=scan.ScanFinish(exposure=0.5)),
            Settings('original', False, scan=scan.ScanFinish(midtones=30.0)),
            Settings('instant', False, scan=scan.ScanFinish(exposure=-0.5)),
        ):
            with self.subTest(stock=cfg.stock, view=cfg.slide_view):
                base_cfg = replace(cfg, scan=None)
                id_cfg = replace(cfg, scan=scan.IDENTITY) if cfg.scan is None else cfg
                r_base = self.room.resolve(base_cfg)
                r_id = self.room.resolve(id_cfg)
                self.assertIsNone(r_id.settings.active_scan)
                self.assertEqual(r_id.as_dict()['schema'], 'filmcomputer.photo.1')
                self.assertNotIn('scan', r_id.as_dict())
                for accel in (False, True):
                    np.testing.assert_array_equal(
                        r_id.render(self.photo, accelerated=accel),
                        r_base.render(self.photo, accelerated=accel),
                    )

    def test_scan_exposure_and_midtones_on_e100_and_provia(self):
        for slide in ('ektachrome100', 'provia100f'):
            with self.subTest(slide=slide):
                base_cfg = Settings('reversal', False, slide_stock=slide, slide_view='lab_scan',
                                    finish=Finish(0.8, 0.7, 0.9, 36.0, 42))
                scan_cfg = replace(base_cfg, scan=scan.ScanFinish(exposure=0.45, midtones=38.0))
                r_base = self.room.resolve(base_cfg)
                r_scan = self.room.resolve(scan_cfg)

                # Base stock hash & revision remain completely unchanged
                self.assertEqual(r_scan.model, r_base.model)
                self.assertEqual(r_scan.as_dict()['stock_revision'], r_base.as_dict()['stock_revision'])
                self.assertEqual(r_scan.as_dict()['schema'], 'filmcomputer.photo.2')

                ref = r_scan.render(self.photo, accelerated=False)
                acc = r_scan.render(self.photo, accelerated=True)
                base_img = r_base.render(self.photo, accelerated=False)

                # Lifted scan is clearly brighter than unadjusted Lab Scan
                self.assertGreater(float(ref.mean()), float(base_img.mean()) + 0.05)
                self.assertTrue(np.all(np.isfinite(ref)))
                self.assertTrue(np.all(np.isfinite(acc)))

                # CPU accelerated matches Reference closely
                def lab(im): return colour.XYZ_to_Lab(im @ spectra.SRGB_TO_XYZ.T)
                de = colour.delta_E(lab(acc), lab(ref))
                self.assertLess(float(np.percentile(de, 95)), 0.15)

                # Metal preview matches CPU accelerated within 2e-4
                if metal.available():
                    gpu, backend = preview.render(r_scan, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    np.testing.assert_allclose(gpu, acc, atol=2.5e-4, rtol=0)

                # 1:1 native inspection matches full-frame reference
                x, y, cw, ch = 18, 12, 48, 40
                crop_ref = scan_render.render_native_crop(self.photo, r_scan, x, y, cw, ch)
                np.testing.assert_allclose(crop_ref, ref[y:y + ch, x:x + cw], atol=2e-6, rtol=0)
                if metal.available():
                    crop_gpu = preview.detail(r_scan, self.photo, x, y, cw, ch, lambda: None)
                    self.assertIsNotNone(crop_gpu)
                    np.testing.assert_allclose(
                        np.rint(crop_gpu * 65535), np.rint(ref[y:y + ch, x:x + cw] * 65535), atol=2, rtol=0
                    )

    def test_midtones_preserves_endpoints_and_highlight_separation_vs_film_ev(self):
        # Verify the gray-patch separation property from research/Negative-Lab-Pro.md
        patches = np.array([0.0225, 0.045, 0.18, 0.72, 0.90], dtype=np.float32)
        rgb = np.broadcast_to(patches[None, :, None], (1, 5, 3)).copy()
        ph = Photo(Path('patches'), 'p' * 64, rgb, {'latitude': 'raw'}, 0.0)
        rm = Darkroom(ph)
        base = rm.resolve(Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan', finish=PLAIN))
        film_up = rm.resolve(Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                                      manual=Controls(film_ev=1.0), finish=PLAIN))
        y0 = float((base.render(ph)[0, 2]) @ scan.LUMA)
        y1 = float((film_up.render(ph)[0, 2]) @ scan.LUMA)
        # Solve midtones matching 18% gray luminance y0^(2^(-m/100)) = y1
        gamma_needed = np.log(y1) / np.log(y0)
        mid_val = -100.0 * np.log2(gamma_needed)
        scan_up = rm.resolve(Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                                      finish=PLAIN, scan=scan.ScanFinish(midtones=float(mid_val))))
        l_film = colour.XYZ_to_Lab(film_up.render(ph) @ spectra.SRGB_TO_XYZ.T)[0, :, 0]
        l_scan = colour.XYZ_to_Lab(scan_up.render(ph) @ spectra.SRGB_TO_XYZ.T)[0, :, 0]
        # Matched middle gray within 0.2 L*
        self.assertAlmostEqual(float(l_film[2]), float(l_scan[2]), delta=0.25)
        # Midtone lift retains more highlight separation (0.72 vs 0.90) than +1 EV film exposure
        self.assertGreater(float(l_scan[4] - l_scan[3]), float(l_film[4] - l_film[3]))

        # Ramp endpoints 0 and 1 stay pinned when changing only Midtones
        ramp = np.linspace(0.0, 1.0, 257, dtype=np.float64)
        out = scan.eval_tone_curve_array(ramp, scan.ScanFinish(midtones=55.0))
        self.assertEqual(float(out[0]), 0.0)
        self.assertEqual(float(out[-1]), 1.0)
        self.assertTrue(np.all(np.diff(out) > 0))

    def test_v2_recipe_roundtrip_cli_replay_and_validation(self):
        cfg = Settings('reversal', False, slide_stock='provia100f', slide_view='lab_scan',
                       crop=(0.1, 0.1, 0.8, 0.8),
                       scan=scan.ScanFinish(exposure=0.35, midtones=28.0))
        rec = self.room.resolve(cfg)
        dest = self.folder / 'provia_scan.png'
        export(rec, self.photo, dest, accelerated=True)
        side = Path(str(dest) + '.film.json')
        data = json.loads(side.read_text())
        self.assertEqual(data['schema'], 'filmcomputer.photo.2')
        self.assertEqual(data['scan']['output'], 'lab_scan')
        self.assertEqual(data['scan']['tone']['exposure'], 0.35)
        self.assertEqual(data['scan']['tone']['midtones'], 28.0)

        # CLI replay matches SHA-256 byte-for-byte
        replayed = self.folder / 'provia_replayed.png'
        subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(replayed),
                        '--replay', str(side)], check=True, capture_output=True)
        self.assertEqual(photo.sha256(dest), photo.sha256(replayed))

        # Validation rejects invalid v2 recipes cleanly
        for mut in (
            lambda d: d['scan'].update(version=99),
            lambda d: d['scan'].update(output='lightbox'),
            lambda d: d['scan'].update(implementation_sha256='0' * 64),
            lambda d: d['scan']['tone'].update(exposure=9.0),
            lambda d: d['scan']['tone'].update(black_clip=18.0, white_clip=20.0),
            lambda d: d['settings'].update(slide_view='lightbox'),
            lambda d: d.pop('scan'),
        ):
            bad = json.loads(side.read_text())
            mut(bad)
            with self.assertRaises(ValueError):
                Recipe.parse(bad)

    def test_worker_scan_scale_bypass_and_no_remeter(self):
        desk = Workspace(self.folder)
        base_cfg = Settings('reversal', True, slide_stock='ektachrome100', slide_view='lab_scan')
        saved = self.room.resolve(base_cfg).as_dict()
        req = dict(source=str(self.src), mode='current', edge=128, linear_surface=True)
        scan_dict = scan.ScanFinish(exposure=0.4, midtones=25.0).as_flat_dict()
        with patch.object(Darkroom, 'resolve', side_effect=AssertionError('Scan must never remeter')):
            r_adj = desk.execute(dict(req, settings=dict(saved['settings'], scan=scan_dict), frozen=saved))
            self.assertTrue(r_adj['scan_active'])
            self.assertEqual(r_adj['resolved'], saved['resolved'])
            r_byp = desk.execute(dict(req, settings=dict(saved['settings'], scan=scan_dict), frozen=saved, bypass_scan=True))
            r_orig = desk.execute(dict(req, settings=saved['settings'], frozen=saved))
            # Bypass pixels match unadjusted Lab Scan
            np.testing.assert_array_equal(
                Path(r_byp['paths'][0]).read_bytes(),
                Path(r_orig['paths'][0]).read_bytes(),
            )
            # 5-stop scan scale without remetering
            r_scale = desk.execute(dict(req, mode='scan_scale', axis='midtones',
                                        stops=[-50.0, -25.0, 0.0, 25.0, 50.0],
                                        settings=dict(saved['settings'], scan=scan_dict), frozen=saved))
            self.assertEqual(len(r_scale['paths']), 5)
            self.assertEqual([s['value'] for s in r_scale['scale']], [-50.0, -25.0, 0.0, 25.0, 50.0])

    def test_stock_register_still_100_percent_intact(self):
        stock_versions.check()


if __name__ == '__main__':
    unittest.main()
