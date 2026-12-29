"""Tests for deterministic zero-ML partial-clipping highlight recovery (cinestill800t-v6)."""
from __future__ import annotations

import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import catalog, partial_highlight as ph
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings, export, freeze
from filmcomputer.photo import load, write_image
from filmcomputer.worker import Workspace


def _run_synthetic(raw_u16: np.ndarray, rgb_in: np.ndarray, *, pattern=None, flip: int = 0, wb=None):
    pat = np.array([[0, 1], [3, 2]], dtype=np.uint8) if pattern is None else np.asarray(pattern, dtype=np.uint8)
    pat_h, pat_w = pat.shape
    raw_h, raw_w = raw_u16.shape
    bl = np.array([512.0, 512.0, 512.0, 512.0], dtype=np.float32)
    wl = np.array([16383.0, 16383.0, 16383.0, 16383.0], dtype=np.float32)
    sat = wl.copy()
    # Identity sRGB camera matrix so Rec.2020 = rec2020_rgb @ raw_norm
    cm = np.eye(3, dtype=np.float32)
    cxyz = np.eye(3, dtype=np.float32)
    wb_arr = np.array([1.0, 1.0, 1.0] if wb is None else wb, dtype=np.float32)
    out = np.ascontiguousarray(rgb_in.copy(), dtype=np.float32)
    lib = ph._library()
    status = lib.fc_partial_highlight_apply(
        raw_u16.ctypes.data, raw_w, raw_h, raw_w,
        pat_w, pat_h, np.ascontiguousarray(pat).ctypes.data,
        bl.ctypes.data, wl.ctypes.data, sat.ctypes.data,
        cm.ctypes.data, cxyz.ctypes.data, wb_arr.ctypes.data,
        flip, out.ctypes.data, out.shape[1], out.shape[0],
    )
    return status, out


class PartialHighlightTests(unittest.TestCase):
    def test_unclipped_scene_bit_identical(self):
        H, W = 64, 64
        raw = np.full((H, W), 4000, dtype=np.uint16)
        rgb = np.full((H, W, 3), 0.22, dtype=np.float32)
        status, out = _run_synthetic(raw, rgb)
        self.assertEqual(status, 1)  # no clipped tiles
        np.testing.assert_array_equal(out, rgb)

    def test_partial_clipped_warm_emitter_recovers_radiance_above_one(self):
        H, W = 96, 96
        yy, xx = np.mgrid[:H, :W]
        r2 = (yy - 48.0) ** 2 + (xx - 48.0) ** 2
        # Smooth Gaussian orange-red lamp: R = 4.0*G = 8.0*B, peaking at R=3.2 (clipped at 1.0), G=0.80, B=0.40
        prof = np.exp(-r2 / (2.0 * 10.0 ** 2))
        true_r = 3.2 * prof
        true_g = 0.8 * prof
        true_b = 0.4 * prof
        bl, span = 512.0, 16383.0 - 512.0
        raw = np.zeros((H, W), dtype=np.uint16)
        raw[0::2, 0::2] = np.clip(np.rint(bl + np.minimum(true_r[0::2, 0::2], 1.0) * span), 0, 16383).astype(np.uint16)
        raw[0::2, 1::2] = np.clip(np.rint(bl + np.minimum(true_g[0::2, 1::2], 1.0) * span), 0, 16383).astype(np.uint16)
        raw[1::2, 0::2] = np.clip(np.rint(bl + np.minimum(true_g[1::2, 0::2], 1.0) * span), 0, 16383).astype(np.uint16)
        raw[1::2, 1::2] = np.clip(np.rint(bl + np.minimum(true_b[1::2, 1::2], 1.0) * span), 0, 16383).astype(np.uint16)

        rec2020_rgb = np.array([
            [0.627452, 0.329249, 0.043299],
            [0.069109, 0.919531, 0.011360],
            [0.016398, 0.088030, 0.895572],
        ], dtype=np.float32)
        clipped_cam = np.stack([np.minimum(true_r, 1.0), np.minimum(true_g, 1.0), np.minimum(true_b, 1.0)], axis=-1).astype(np.float32)
        rgb_in = clipped_cam @ rec2020_rgb.T

        status, out = _run_synthetic(raw, rgb_in)
        self.assertEqual(status, 2)
        # Center of lamp: true R = 3.2 -> true Rec.2020 R = 0.627452*3.2 + 0.329249*0.8 + 0.043299*0.4 = 2.288
        expected_center_r = float(0.627452 * 3.2 + 0.329249 * 0.8 + 0.043299 * 0.4)
        self.assertLess(float(rgb_in[48, 48, 0]), 1.0)
        self.assertGreater(float(out[48, 48, 0]), 1.9)
        self.assertAlmostEqual(float(out[48, 48, 0]), expected_center_r, delta=0.25)
        # Far unclipped background is bit-unchanged
        np.testing.assert_array_equal(out[:12, :12], rgb_in[:12, :12])

    def test_neutral_white_3ch_clipped_core_gets_zero_boost(self):
        H, W = 96, 96
        yy, xx = np.mgrid[:H, :W]
        r2 = (yy - 48.0) ** 2 + (xx - 48.0) ** 2
        prof = 3.0 * np.exp(-r2 / (2.0 * 10.0 ** 2))
        bl, span = 512.0, 16383.0 - 512.0
        raw = np.clip(np.rint(bl + np.minimum(prof, 1.0) * span), 0, 16383).astype(np.uint16)
        rgb_in = np.repeat(np.minimum(prof, 1.0).astype(np.float32)[..., None], 3, axis=-1)
        status, out = _run_synthetic(raw, rgb_in)
        self.assertEqual(status, 2)
        # Pure neutral white core must NOT invent artificial boost
        np.testing.assert_allclose(out[48, 48], rgb_in[48, 48], atol=0.02)

    def test_green_dominant_neutral_dome_has_no_pink_banding(self):
        # Typical daylight WB multipliers [2.4, 1.0, 1.8]: neutral white clips Green FIRST
        # while R & B remain unclipped. Without the v2 fix, G-clipped pixels under a neutral
        # white panel falsely drifted magenta/pink (R,B > G).
        H, W = 96, 96
        yy, xx = np.mgrid[:H, :W]
        r2 = (yy - 48.0) ** 2 + (xx - 48.0) ** 2
        # Neutral white dome peaking at 1.90 in WB-balanced space:
        # raw_g = L, raw_r = L / 2.4, raw_b = L / 1.8 -> G clips > 1.0 while R <= 0.79, B <= 1.06
        L = 1.85 * np.exp(-r2 / (2.0 * 14.0 ** 2))
        wb = [2.4, 1.0, 1.8]
        raw_r = np.minimum(L / wb[0], 1.0)
        raw_g = np.minimum(L / wb[1], 1.0)
        raw_b = np.minimum(L / wb[2], 1.0)
        bl, span = 512.0, 16383.0 - 512.0
        raw = np.zeros((H, W), dtype=np.uint16)
        raw[0::2, 0::2] = np.clip(np.rint(bl + raw_r[0::2, 0::2] * span), 0, 16383).astype(np.uint16)
        raw[0::2, 1::2] = np.clip(np.rint(bl + raw_g[0::2, 1::2] * span), 0, 16383).astype(np.uint16)
        raw[1::2, 0::2] = np.clip(np.rint(bl + raw_g[1::2, 0::2] * span), 0, 16383).astype(np.uint16)
        raw[1::2, 1::2] = np.clip(np.rint(bl + raw_b[1::2, 1::2] * span), 0, 16383).astype(np.uint16)
        # Simulated LibRaw blend input in normalized WB units (1/max(wb) ceiling):
        # true balanced radiance is L / max(wb) = 1.85 / 2.4 = 0.7708; Green clips at 1.0 / 2.4 = 0.4167.
        rgb_in = np.repeat(np.minimum(L / 2.4, 1.0 / 2.4).astype(np.float32)[..., None], 3, axis=-1)
        status, out = _run_synthetic(raw, rgb_in, wb=wb)
        self.assertEqual(status, 2)
        # Recovered pixels must stay neutral (no magenta/pink spike where G < R,B)
        magenta_excess = np.maximum(np.minimum(out[..., 0], out[..., 2]) - out[..., 1], 0.0)
        self.assertLess(float(magenta_excess.max()), 0.015)
        # And highlight radiance above the green clip ceiling is recovered accurately
        self.assertAlmostEqual(float(out[48, 48].mean()), 1.85 / 2.4, delta=0.05)
        self.assertGreater(float(out[48, 48].mean()), float(rgb_in[48, 48].mean()) * 1.7)
        # Unclipped border remains bit-identical
        np.testing.assert_array_equal(out[:8, :8], rgb_in[:8, :8])

    def test_v5_recipe_replay_and_v7_default_coexist(self):
        with TemporaryDirectory() as tmp:
            folder = Path(tmp)
            img = np.full((64, 64, 3), 0.18, dtype=np.float32)
            src = folder / 'scene.png'
            write_image(src, img)
            p = load(src)
            room = Darkroom(p)

            # Default CineStill 800T uses v7 and records all four fidelity flags
            r7 = room.resolve(Settings(material='negative', negative_stock='cinestill800t', assist=False))
            d7 = r7.as_dict()
            self.assertEqual(d7['stock_revision'], 'cinestill800t-v7')
            self.assertTrue(d7['settings']['highlight_recovery'])
            self.assertTrue(d7['settings']['asymmetric_dir'])
            self.assertTrue(d7['settings']['two_pop_grain'])
            self.assertTrue(d7['settings']['bayer_chroma_clean'])
            self.assertEqual(Recipe.parse(json.loads(freeze(d7))), r7)

            # Legacy v5 recipe (omitting fidelity flags) parses as v5 with exact v5 hash
            r5 = room.resolve(Settings(material='negative', negative_stock='cinestill800t',
                                       assist=False, highlight_recovery=False, asymmetric_dir=False,
                                       two_pop_grain=False, bayer_chroma_clean=False))
            d5 = r5.as_dict()
            self.assertEqual(d5['stock_revision'], 'cinestill800t-v5')
            self.assertNotIn('highlight_recovery', d5['settings'])
            self.assertEqual(d5['renderer_sha256'], catalog.fingerprint('cinestill800t'))
            self.assertEqual(Recipe.parse(json.loads(freeze(d5))), r5)

            # Portra 400 and all 25 color negatives now support highlight recovery (v3 / v2)
            for neg, rev in (('portra400', 'portra400-endura-v3'), ('ektar100', 'ektar100-v2'),
                             ('pro400h', 'pro400h-v2'), ('vision3_250d', 'vision3-250d-v2')):
                rp = room.resolve(Settings(material='negative', negative_stock=neg, assist=False))
                dp = rp.as_dict()
                self.assertEqual(dp['stock_revision'], rev)
                self.assertTrue(dp['settings']['highlight_recovery'])
            # Slides and instant never write highlight_recovery
            for mat in ('reversal', 'instant', 'original', 'neutral'):
                rs = room.resolve(Settings(material=mat, assist=False))
                self.assertNotIn('highlight_recovery', rs.as_dict()['settings'])

    def test_real_raw_v5_vs_v7_and_worker_cache(self):
        import os
        lab = Path(os.environ.get('FC_LAB', Path(__file__).resolve().parents[1] / '.work/lab'))
        sample = lab / 'FilmComputerPublicRAWs/p02.raf'
        if not sample.is_file():
            self.skipTest('Local sample RAW not available')
        p5 = load(sample, edge=512, daylight_gate=True, highlight_recovery=False, bayer_chroma_clean_enabled=False)
        p7 = load(sample, edge=512, daylight_gate=True, highlight_recovery=True, bayer_chroma_clean_enabled=True)
        self.assertFalse(p5.info.get('highlight_recovery', False))
        self.assertTrue(p7.info.get('highlight_recovery', False))
        self.assertGreater(float(p7.rgb.max()), float(p5.rgb.max()) * 1.5)

        r5 = Darkroom(p5).resolve(Settings(material='negative', negative_stock='cinestill800t',
                                           assist=False, highlight_recovery=False, asymmetric_dir=False,
                                           two_pop_grain=False, bayer_chroma_clean=False))
        r7 = Darkroom(p7).resolve(Settings(material='negative', negative_stock='cinestill800t',
                                           assist=False, highlight_recovery=True, asymmetric_dir=True,
                                           two_pop_grain=True, bayer_chroma_clean=True))
        self.assertEqual(r5.as_dict()['stock_revision'], 'cinestill800t-v5')
        self.assertEqual(r7.as_dict()['stock_revision'], 'cinestill800t-v7')
        self.assertFalse(r7.matches_profile(p5))
        self.assertFalse(r5.matches_profile(p7))

        # Worker switches cleanly between v5 and v7 without cache collision
        with TemporaryDirectory() as tmp:
            ws = Workspace(Path(tmp))
            rep7 = ws.execute(dict(source=str(sample), mode='current', linear_surface=True,
                                   settings=dict(material='negative', negative_stock='cinestill800t',
                                                 assist=False, highlight_recovery=True, asymmetric_dir=True,
                                                 two_pop_grain=True, bayer_chroma_clean=True)))
            rep5 = ws.execute(dict(source=str(sample), mode='current', linear_surface=True,
                                   settings=dict(material='negative', negative_stock='cinestill800t',
                                                 assist=False, highlight_recovery=False, asymmetric_dir=False,
                                                 two_pop_grain=False, bayer_chroma_clean=False)))
            self.assertTrue(rep7['settings'].get('highlight_recovery'))
            self.assertNotIn('highlight_recovery', rep5['settings'])
            self.assertTrue(rep7['photo'].get('highlight_recovery'))
            self.assertFalse(rep5['photo'].get('highlight_recovery', False))


if __name__ == '__main__':
    unittest.main()
