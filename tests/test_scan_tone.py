"""Milestone 2 tests: complete tonal controls, clipping, output levels, roll-off,
linked Fade/Glow, 6 tone profiles, clipping stats/overlay, and cross-backend parity."""
from dataclasses import replace
import itertools
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import colour
import numpy as np

from filmcomputer import metal, preview, scan, scan_render, scan_tools, spectra
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.worker import Workspace


class ScanMilestone2ToneTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        ramp = np.linspace(0.002, 0.96, 128, dtype=np.float32)
        img = np.broadcast_to(ramp[None, :, None], (72, 128, 3)).copy()
        # Face in shade (dark mid-shadow) and bright textured white shirt
        img[8:34, 12:48] = np.array([0.075, 0.055, 0.048], dtype=np.float32)
        img[8:34, 72:96] = np.array([0.78, 0.78, 0.77], dtype=np.float32)
        img[8:34, 96:120] = np.array([0.88, 0.88, 0.87], dtype=np.float32)
        # Deep shadows + saturated colors
        img[42:66, 12:48] = np.array([0.006, 0.009, 0.012], dtype=np.float32)
        img[42:66, 52:88] = np.array([0.62, 0.10, 0.08], dtype=np.float32)
        img[42:66, 90:120] = np.array([0.08, 0.28, 0.56], dtype=np.float32)
        cls.src = cls.folder / 'tone_scene.png'
        write_image(cls.src, img)
        cls.photo = load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_16bit_ramp_invariants_and_monotonicity_across_combined_extremes(self):
        ramp = np.linspace(0.0, 1.0, 1025, dtype=np.float64)

        # Midtones alone preserves exact endpoints 0 and 1
        for m in (-100.0, -45.0, 45.0, 100.0):
            y = scan.eval_tone_curve_array(ramp, scan.ScanFinish(midtones=m))
            self.assertEqual(float(y[0]), 0.0)
            self.assertEqual(float(y[-1]), 1.0)
            self.assertTrue(np.all(np.diff(y) >= -1e-12))

        # Contrast alone preserves exact 18% gray pivot and endpoints 0 and 1
        for c in (-100.0, -50.0, 50.0, 100.0):
            f = scan.ScanFinish(contrast=c)
            y = scan.eval_tone_curve_array(ramp, f)
            p = float(scan.eval_tone_curve_array(np.array([0.18]), f)[0])
            self.assertAlmostEqual(p, 0.18, places=12)
            self.assertEqual(float(y[0]), 0.0)
            self.assertEqual(float(y[-1]), 1.0)
            self.assertTrue(np.all(np.diff(y) >= -1e-12))

        # Monotonicity and finiteness across combined extremes (including >1 headroom)
        ext_ramp = np.linspace(0.0, 2.0, 513, dtype=np.float64)
        for mid, con, sh, hi, sr, hr in itertools.product(
            (-100.0, 0.0, 100.0),
            (-100.0, 100.0),
            (-100.0, 100.0),
            (-100.0, 100.0),
            (0.0, 100.0),
            (0.0, 100.0),
        ):
            f = scan.ScanFinish(midtones=mid, contrast=con, shadows=sh, highlights=hi,
                                shadow_rolloff=sr, highlight_rolloff=hr)
            y = scan.eval_tone_curve_array(ext_ramp, f)
            self.assertTrue(np.all(np.isfinite(y)))
            self.assertTrue(np.all(np.diff(y) >= -1e-7), f'Non-monotonic for {f}')

    def test_white_clip_merges_near_white_while_output_whites_preserves_separation(self):
        # Two distinct near-white linear patches at 0.92 and 0.97
        patches = np.array([[[0.92, 0.92, 0.92], [0.97, 0.97, 0.97]]], dtype=np.float32)

        # Clipping input at 90% merges both patches to the same endpoint
        clipped = scan.apply_scan_reference(patches, scan.ScanFinish(white_clip=90.0))
        self.assertAlmostEqual(float(clipped[0, 0, 0]), float(clipped[0, 1, 0]), places=6)

        # Lowering output Whites alone to 90% preserves their separation!
        lowered = scan.apply_scan_reference(patches, scan.ScanFinish(whites=90.0))
        self.assertGreater(float(lowered[0, 1, 0] - lowered[0, 0, 0]), 0.04)
        self.assertLessEqual(float(lowered[0, 1, 0]), 0.90)

        # Highlight headroom above 1.0 recovered via white_clip=150%
        headroom = np.array([[[1.15, 1.15, 1.15], [1.40, 1.40, 1.40]]], dtype=np.float32)
        recovered = scan.apply_scan_reference(headroom, scan.ScanFinish(white_clip=150.0))
        self.assertGreater(float(recovered[0, 1, 0] - recovered[0, 0, 0]), 0.14)
        self.assertLess(float(recovered[0, 1, 0]), 0.98)

    def test_white_shirt_and_face_adjust_independently(self):
        # Face in shade at Y=0.08, white shirt at Y=0.78
        sample = np.array([[[0.08, 0.08, 0.08], [0.78, 0.78, 0.78]]], dtype=np.float32)
        base = scan.apply_scan_reference(sample, scan.IDENTITY)
        hi_down = scan.apply_scan_reference(sample, scan.ScanFinish(highlights=-80.0))
        sh_up = scan.apply_scan_reference(sample, scan.ScanFinish(shadows=80.0))

        # Pulling highlights down moves shirt dramatically while barely touching face
        shirt_drop = float(base[0, 1, 0] - hi_down[0, 1, 0])
        face_shift_hi = abs(float(base[0, 0, 0] - hi_down[0, 0, 0]))
        self.assertGreater(shirt_drop, 0.10)
        self.assertLess(face_shift_hi, 0.015)

        # Lifting shadows moves face strongly while barely touching shirt
        face_lift = float(sh_up[0, 0, 0] - base[0, 0, 0])
        shirt_shift_sh = abs(float(sh_up[0, 1, 0] - base[0, 1, 0]))
        self.assertGreater(face_lift, 0.04)
        self.assertLess(shirt_shift_sh, 0.01)

    def test_edge_cases_dark_headroom_and_out_of_gamut_are_finite(self):
        stress = np.array([[
            [1e-6, 1e-6, 1e-6],
            [0.0, 0.0, 0.0],
            [1.8, 1.4, 1.2],
            [1.3, -0.15, 0.2],
            [-0.05, 0.02, 0.95],
        ]], dtype=np.float32)
        f = scan.ScanFinish(
            exposure=0.75, midtones=40.0, contrast=35.0, shadows=50.0, highlights=-45.0,
            black_clip=2.0, white_clip=145.0, blacks=3.0, whites=96.0,
            shadow_rolloff=55.0, highlight_rolloff=65.0,
        )
        ref = scan.apply_scan_reference(stress, f)
        cpu = scan_render.apply_scan_cpu(stress, f)
        self.assertTrue(np.all(np.isfinite(ref)))
        self.assertTrue(np.all((ref >= 0.0) & (ref <= 1.0)))
        np.testing.assert_allclose(cpu, ref, atol=2e-5, rtol=0)

    def test_all_six_tone_profiles_and_fade_glow_resolution(self):
        entry = scan.ScanFinish(exposure=0.30, midtones=15.0, warmth=0.05)
        self.assertEqual(set(scan.TONE_PROFILES), {
            'linear', 'soft', 'lab_standard', 'lab_hard', 'cinematic_flat', 'cinematic_rich',
        })
        for pid in scan.TONE_PROFILES:
            # 0% returns precisely to entry edit
            self.assertEqual(scan.apply_tone_profile(entry, pid, 0.0), entry)
            # 100% preserves exposure and color settings
            full = scan.apply_tone_profile(entry, pid, 1.0)
            self.assertEqual(full.exposure, entry.exposure)
            self.assertEqual(full.warmth, entry.warmth)
            # 50% sits midway between entry and full
            half = scan.apply_tone_profile(entry, pid, 0.5)
            self.assertAlmostEqual(half.contrast, 0.5 * (entry.contrast + full.contrast), places=6)

        # Fade & Glow resolve into explicit tone parameters
        faded = scan.resolve_fade_glow(scan.IDENTITY, fade=50.0)
        self.assertGreater(faded.blacks, 0.0)
        self.assertGreater(faded.shadow_rolloff, 0.0)
        glowing = scan.resolve_fade_glow(scan.IDENTITY, glow=60.0)
        self.assertLess(glowing.whites, 100.0)
        self.assertGreater(glowing.highlight_rolloff, 0.0)

    def test_clipping_stats_overlay_and_metal_cpu_reference_parity(self):
        cfg = Settings(
            'reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
            finish=Finish(0.7, 0.6, 0.8, 36.0, 99),
            scan=scan.ScanFinish(
                exposure=0.25, midtones=20.0, contrast=25.0, shadows=30.0, highlights=-35.0,
                black_clip=2.0, white_clip=92.0, blacks=2.5, whites=96.0,
                shadow_rolloff=35.0, highlight_rolloff=45.0,
            ),
        )
        rec = self.room.resolve(cfg)
        ref = rec.render(self.photo, accelerated=False)
        acc = rec.render(self.photo, accelerated=True)
        def lab(im): return colour.XYZ_to_Lab(im @ spectra.SRGB_TO_XYZ.T)
        de = colour.delta_E(lab(acc), lab(ref))
        self.assertLess(float(np.percentile(de, 95)), 0.15)

        if metal.available():
            gpu, backend = preview.render(rec, self.photo, False, lambda: None)
            self.assertEqual(backend, 'metal')
            np.testing.assert_allclose(gpu, acc, atol=2.5e-4, rtol=0)

        # Worker returns clipping statistics and paints overlay only when requested
        desk = Workspace(self.folder)
        req = dict(source=str(self.src), mode='current', edge=128, linear_surface=True,
                   settings=dict(rec.as_dict()['settings'], scan=cfg.scan.as_flat_dict()),
                   scan_clipping=True)
        r_plain = desk.execute(req)
        self.assertIn('clipping', r_plain)
        stats = r_plain['clipping']
        self.assertGreaterEqual(stats['input_low_pct'], 0.0)
        self.assertIn('r_high_pct', stats)

        r_over = desk.execute(dict(req, clipping_overlay=True))
        self.assertEqual(r_over['clipping'], stats)
        # Tone curve sample helper matches pivot & endpoints
        curve = scan_tools.tone_curve_samples(scan.ScanFinish(contrast=40.0))
        self.assertEqual(curve['pivot'], [0.18, 0.18])


if __name__ == '__main__':
    unittest.main()
