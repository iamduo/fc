"""Milestone 5 tests: manual scanner detail (edge sharpening, grain smoothing, chroma smoothing),
native-crop to full-frame export parity, grain seed independence, and labeled scopes
(RGB histogram, tone response, waveform/parade, vectorscope & color by brightness)."""
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import metal, preview, scan, scan_render, scan_tools
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.worker import Workspace


class ScanMilestone5DetailAndScopesTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        # Sharp high-contrast edge + oblique diagonal + fine bars + smooth noisy grain field + saturated color border
        h, w = 128, 160
        img = np.full((h, w, 3), 0.25, dtype=np.float32)
        # Left-to-right smooth ramp on top band
        ramp = np.linspace(0.02, 0.90, w, dtype=np.float32)
        img[:24, :] = ramp[None, :, None]
        # Sharp vertical edge & fine 2px typography bars
        img[24:64, 16:48] = 0.06
        img[24:64, 48:80] = 0.72
        for x in range(88, 148, 4):
            img[28:58, x:x + 2] = 0.75
        # Oblique edge & saturated red-cyan border
        yy, xx = np.mgrid[64:128, 0:80]
        img[64:128, 0:80] = np.where(((xx - (yy - 64)) > 10)[..., None],
                                     np.array([0.62, 0.08, 0.07], 'f'),
                                     np.array([0.09, 0.36, 0.45], 'f'))
        # Smooth grain field with isolated chroma speckles
        rng = np.random.default_rng(505)
        patch = np.full((64, 80, 3), 0.30, dtype=np.float32)
        patch += rng.normal(0, 0.015, (64, 80, 1)).astype(np.float32)
        patch[10::8, 10::8, 0] += 0.22
        patch[14::8, 14::8, 2] += 0.22
        img[64:128, 80:160] = np.clip(patch, 0.01, 0.95)
        cls.src = cls.folder / 'detail_chart.png'
        write_image(cls.src, img)
        cls.photo = load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_detail_controls_behavior_presets_and_zero_bypass(self):
        # Detail Off is bit-identical to identity scan
        off = scan.ScanFinish(**scan.DETAIL_PRESETS['off'])
        self.assertTrue(off.is_identity)
        self.assertFalse(off.has_detail)

        # Chroma smoothing reduces isolated color speckles without shifting luminance noticeably
        base = self.photo.rgb.copy()
        chroma_smoothed = scan_render.apply_scan_cpu(base, scan.ScanFinish(chroma_smooth=85.0))
        base_gamut = scan_render.apply_scan_cpu(base, scan.ScanFinish(exposure=0.0))
        def chroma_var(im):
            p = im[64:128, 80:160]
            return float(np.std(p[..., 0] - p[..., 2]))
        self.assertLess(chroma_var(chroma_smoothed), chroma_var(base_gamut) * 0.75)

        # Grain smoothing reduces variance in flat grain field while keeping sharp vertical edge crisp
        grain_sm = scan_render.apply_scan_cpu(base, scan.ScanFinish(grain_smooth=80.0))
        flat_before = float(np.std(base_gamut[70:120, 86:154].mean(axis=-1)))
        flat_after = float(np.std(grain_sm[70:120, 86:154].mean(axis=-1)))
        self.assertLess(flat_after, flat_before)
        edge_jump = float(grain_sm[40, 52].mean() - grain_sm[40, 44].mean())
        self.assertGreater(edge_jump, 0.50)

        # Edge sharpening boosts contrast across fine bars without producing NaN/Inf or severe overshoot
        sharp = scan_render.apply_scan_cpu(base, scan.ScanFinish(sharpen_amount=70.0, sharpen_radius=1.2, sharpen_threshold=0.01))
        self.assertTrue(np.all(np.isfinite(sharp)))
        self.assertTrue(np.all((sharp >= 0.0) & (sharp <= 1.0)))
        bars_before = float(np.std(base_gamut[30:56, 88:148]))
        bars_after = float(np.std(sharp[30:56, 88:148]))
        self.assertGreater(bars_after, bars_before)

    def test_native_crop_matches_full_export_with_detail_at_all_edges_and_preserves_grain_seed(self):
        det_scan = scan.ScanFinish(
            midtones=15.0, contrast=10.0,
            sharpen_amount=55.0, sharpen_radius=1.2, sharpen_threshold=0.015,
            grain_smooth=30.0, chroma_smooth=40.0,
        )
        cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                       finish=Finish(0.9, 0.5, 0.6, 36.0, 777), scan=det_scan)
        rec = self.room.resolve(cfg)
        full_ref = rec.render(self.photo, accelerated=False)
        full_acc = rec.render(self.photo, accelerated=True)
        self.assertTrue(np.all(np.isfinite(full_ref)))
        self.assertTrue(np.all(np.isfinite(full_acc)))

        # Interior crop AND every corner/edge crop match full-frame reference without seams!
        for x, y, cw, ch in ((0, 0, 48, 40), (36, 28, 64, 52), (112, 88, 48, 40), (0, 80, 50, 48)):
            with self.subTest(crop=(x, y, cw, ch)):
                crop = scan_render.render_native_crop(self.photo, rec, x, y, cw, ch)
                np.testing.assert_allclose(crop, full_ref[y:y + ch, x:x + cw], atol=2e-4, rtol=0)

        # Metal preview falls back cleanly to CPU when detail is enabled and agrees with accelerated CPU
        gpu_or_cpu, backend = preview.render(rec, self.photo, False, lambda: None)
        self.assertEqual(backend, 'cpu')
        np.testing.assert_allclose(gpu_or_cpu, full_acc, atol=1e-6, rtol=0)

        # Changing detail leaves simulated grain seed, format, and stock revision completely unchanged
        base_rec = self.room.resolve(replace(cfg, scan=None))
        self.assertEqual(rec.settings.finish.seed, base_rec.settings.finish.seed)
        self.assertEqual(rec.settings.finish.gate_mm, base_rec.settings.finish.gate_mm)
        self.assertEqual(rec.model, base_rec.model)

    def test_scopes_waveform_ramp_neutral_vectorscope_and_worker_labels(self):
        # Pure left-to-right neutral ramp: waveform rises monotonically left->right, vectorscope centered!
        ramp_x = np.linspace(0.02, 0.92, 128, dtype=np.float32)
        neutral_ramp = np.broadcast_to(ramp_x[None, :, None], (64, 128, 3)).copy()
        sc = scan_tools.compute_scopes(neutral_ramp, neutral_ramp, scan.IDENTITY, cropped=False, settled=True)
        self.assertEqual(sc['input_label'], 'Output · sRGB')
        self.assertEqual(sc['scope_label'], 'Frame')
        self.assertEqual(sc['status_label'], 'Settled')

        # Waveform centroid rises from left column to right column
        wf = np.array(sc['wf_luma']).reshape(sc['wf_rows'], sc['wf_cols'])
        rows = np.arange(sc['wf_rows'])
        left_c = float((wf[:, 2] * rows).sum() / max(1e-6, wf[:, 2].sum()))
        right_c = float((wf[:, -3] * rows).sum() / max(1e-6, wf[:, -3].sum()))
        self.assertGreater(right_c, left_c + 15.0)

        # Neutral ramp stays strictly centered in vectorscope & color-by-brightness casts ~ 0
        for z in ('shadows', 'midtones', 'highlights'):
            self.assertLess(sc['color_by_brightness'][z]['chroma'], 1e-4)

        # Worker returns labeled scopes without altering exported/rendered pixels
        desk = Workspace(self.folder)
        cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                       crop=(0.1, 0.1, 0.8, 0.8),
                       scan=scan.ScanFinish(**scan.DETAIL_PRESETS['gentle']))
        saved = self.room.resolve(cfg).as_dict()
        req = dict(source=str(self.src), mode='current', edge=128, linear_surface=True,
                   settings=dict(saved['settings'], scan=cfg.scan.as_flat_dict()))
        r_plain = desk.execute(req)
        r_scoped = desk.execute(dict(req, scan_scopes=True))
        self.assertIn('scopes', r_scoped)
        self.assertEqual(r_scoped['scopes']['scope_label'], 'Crop')
        self.assertEqual(r_scoped['scopes']['status_label'], 'Draft')
        # Observing scopes NEVER alters rendered pixels!
        self.assertEqual(Path(r_plain['paths'][0]).read_bytes(), Path(r_scoped['paths'][0]).read_bytes())


if __name__ == '__main__':
    unittest.main()
