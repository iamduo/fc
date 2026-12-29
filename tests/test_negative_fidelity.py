"""Regression tests for color negative fidelity upgrades across all 25 negative stocks:
- T1.2: fixed PartialHighlight.hpp (anti-pink-banding) extended to all 25 color negatives
- T2.1: neutral-preserving density-coupled 3x3 asymmetric interlayer DIR
- T1.3: two-population density-varying grain + chroma-only pre-film Bayer shadow cleanup
"""
from __future__ import annotations

from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np

from filmcomputer import (
    bayer_chroma_clean as bcc,
    catalog,
    darkroom,
    grain_v2,
    material,
    metal,
    negative_fidelity as nf,
    partial_highlight as ph,
    preview,
    scan as scan_mod,
    stock_lab,
)
from filmcomputer.detail import native_crop
from filmcomputer.photo import load, write_image
from filmcomputer.types import Controls, INSTANTS, NEGATIVES, RELEASED_NEGATIVES, SLIDES
from filmcomputer.versions import history, stock_revision


class NegativeFidelityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(20261230)
        img = rng.uniform(0.02, 0.86, (96, 128, 3)).astype(np.float32)
        img[16:40, 16:44] = [0.68, 0.14, 0.11]
        img[16:40, 48:76] = [0.14, 0.56, 0.21]
        img[16:40, 80:108] = [0.16, 0.24, 0.70]
        img[48:72, 16:44] = [0.58, 0.36, 0.26]
        img[48:72, 48:76] = [0.18, 0.18, 0.18]
        cls.src = cls.folder / 'scene.png'
        write_image(cls.src, np.clip(img, 0.0, 1.0))
        cls.photo = load(cls.src)
        cls.room = darkroom.Darkroom(cls.photo)

    def test_all_25_negatives_direct_neutral_invariance_and_dir_matrix(self):
        self.assertEqual(len(NEGATIVES), 25)
        evs = np.linspace(-3.0, 3.0, 25)
        for key, stock in NEGATIVES.items():
            with self.subTest(stock=stock):
                self.assertTrue(nf.supports_stock(stock))
                self.assertTrue(ph.supports_stock(stock))
                self.assertTrue(bcc.supports_stock(stock))
                K = nf.dir_matrix(stock)
                self.assertEqual(K.shape, (3, 3))
                np.testing.assert_array_equal(np.diag(K), np.zeros(3))
                self.assertGreaterEqual(float(K.min()), 0.0)
                self.assertLessEqual(float(K.max()), 0.90)

                # Direct-exposure neutral gray -3..+3 EV must have 0.00e+00 film density drift
                proc = catalog.process(stock)
                x_neutral = 0.18 * np.power(2.0, evs)[:, None] * np.ones((1, 3))
                d_sym = material._density(x_neutral, proc, Controls(), np.zeros(2))
                d_asym = nf.density_asym(x_neutral, proc, Controls(), K)
                np.testing.assert_allclose(d_asym, d_sym, atol=1e-12, rtol=0.0)

    def test_non_negatives_unaffected(self):
        for stock in (*SLIDES.values(), *INSTANTS.values(), 'original', 'neutral'):
            self.assertFalse(nf.supports_stock(stock), stock)
            self.assertFalse(ph.supports_stock(stock), stock)
            self.assertFalse(bcc.supports_stock(stock), stock)

    def test_two_pop_grain_calibration_and_zero_grain_identity(self):
        for stock in NEGATIVES.values():
            with self.subTest(stock=stock):
                p = nf.two_pop_params(stock)
                self.assertLess(p.sigma_fine, p.sigma_coarse)
                self.assertTrue(np.all((p.p_lo >= 0.0) & (p.p_lo <= 1.0)))
                self.assertTrue(np.all((p.p_hi >= 0.0) & (p.p_hi <= 1.0)))
                # Highlights have finer effective grain (higher fine fraction) than shadows
                self.assertTrue(np.all(p.p_hi > p.p_lo))
                self.assertTrue(np.all(p.cal_gain > 0.5) and np.all(p.cal_gain < 2.0))

        # grain=0 with two_pop_grain=True must be bit-identical to two_pop_grain=False
        for neg in ('portra400', 'cinestill800t', 'ektar100'):
            base = darkroom.Settings(
                material='negative', negative_stock=neg, assist=False,
                finish=darkroom.Finish(grain=0.0, halation=0.5, diffusion=0.5, gate_mm=36.0, seed=137),
            )
            r_on = self.room.resolve(base)
            r_off = self.room.resolve(replace(base, two_pop_grain=False))
            np.testing.assert_array_equal(r_on.render(self.photo), r_off.render(self.photo))
            np.testing.assert_array_equal(
                r_on.render(self.photo, accelerated=True),
                r_off.render(self.photo, accelerated=True),
            )

    def test_bayer_chroma_clean_preserves_luma_and_clipped_sites_and_reduces_chroma_noise(self):
        H, W = 128, 128
        pat = np.array([[0, 1], [3, 2]], dtype=np.uint8)  # RGGB
        bl = np.array([512.0, 512.0, 512.0, 512.0], dtype=np.float32)
        wl = np.array([16383.0, 16383.0, 16383.0, 16383.0], dtype=np.float32)
        sat = wl.copy()
        wb = np.array([2.2, 1.0, 1.6], dtype=np.float32)

        # Synthetic dark noisy shadow frame + bright saturated block >= 97% white
        rng = np.random.default_rng(4242)
        clean = np.full((H, W), 800.0, dtype=np.float32)
        # Add a sharp vertical luminance step in the center so edge preservation is checked
        clean[:, W // 2:] = 1500.0
        noise = rng.normal(0.0, 95.0, (H, W)).astype(np.float32)
        raw = np.clip(np.rint(clean + noise), 0, 16383).astype(np.uint16)
        raw[10:26, 10:26] = 16383  # saturated highlight block
        raw[14, 14] = 16000        # >= 97% of 16383

        before = raw.copy()
        clipped_mask = before >= 0.97 * wl[0]
        lib = bcc._library()
        status = lib.fc_bayer_chroma_clean(
            raw.ctypes.data, W, H, W,
            np.ascontiguousarray(pat).ctypes.data,
            bl.ctypes.data, sat.ctypes.data, wb.ctypes.data,
        )
        self.assertEqual(status, 2)

        # 1. Saturated / >=97% highlight sites are bit-identical
        np.testing.assert_array_equal(raw[clipped_mask], before[clipped_mask])

        # 2. Shadow chroma variance (R-G, B-G) drops materially in the dark flat region
        def chroma_std(img_u16):
            sub = img_u16[40:120, 8:56].astype(np.float32)
            r = sub[0::2, 0::2] - bl[0]
            g = 0.5 * ((sub[0::2, 1::2] - bl[1]) + (sub[1::2, 0::2] - bl[3]))
            b = sub[1::2, 1::2] - bl[2]
            return float(np.std(r - g) + np.std(b - g))

        self.assertLess(chroma_std(raw), chroma_std(before) * 0.70)

        # 3. Sharp vertical luminance edge amplitude is preserved (>95%)
        def step_amp(img_u16):
            left = img_u16[40:120, W // 2 - 8:W // 2].mean()
            right = img_u16[40:120, W // 2:W // 2 + 8].mean()
            return float(right - left)

        self.assertGreater(step_amp(raw), step_amp(before) * 0.95)

    def test_legacy_recipe_replay_and_rollback_across_released_negatives(self):
        legacy_expected = {
            'portra400': ('portra400-endura-v2', 'portra400-endura-v3'),
            'cinestill800t': ('cinestill800t-v5', 'cinestill800t-v7'),
            'pro400h': ('pro400h-v1', 'pro400h-v2'),
            'ektar100': ('ektar100-v1', 'ektar100-v2'),
            'vision3_250d': ('vision3-250d-v1', 'vision3-250d-v2'),
            'aerocolor125': ('aerocolor125-v1', 'aerocolor125-v2'),
        }
        for neg, (old_rev, new_rev) in legacy_expected.items():
            with self.subTest(stock=neg):
                cfg_old = darkroom.Settings(
                    material='negative', negative_stock=neg, assist=False,
                    asymmetric_dir=False, two_pop_grain=False,
                    highlight_recovery=False, bayer_chroma_clean=False,
                )
                r_old = self.room.resolve(cfg_old)
                d_old = r_old.as_dict()
                self.assertEqual(d_old['stock_revision'], old_rev)
                for key in ('asymmetric_dir', 'two_pop_grain', 'highlight_recovery', 'bayer_chroma_clean'):
                    self.assertNotIn(key, d_old['settings'])
                self.assertEqual(darkroom.Recipe.parse(json.loads(darkroom.freeze(d_old))), r_old)

                cfg_new = darkroom.Settings(material='negative', negative_stock=neg, assist=False)
                r_new = self.room.resolve(cfg_new)
                d_new = r_new.as_dict()
                self.assertEqual(d_new['stock_revision'], new_rev)
                for key in ('asymmetric_dir', 'two_pop_grain', 'highlight_recovery', 'bayer_chroma_clean'):
                    self.assertTrue(d_new['settings'][key])
                self.assertEqual(darkroom.Recipe.parse(json.loads(darkroom.freeze(d_new))), r_new)
                self.assertNotEqual(r_old.model, r_new.model)

    def test_reference_accelerated_metal_scan_and_stock_lab_parity(self):
        scan_cfg = scan_mod.ScanFinish(exposure=0.15, contrast=10.0, saturation=108.0)
        for neg in RELEASED_NEGATIVES:
            alt_paper = 'endura' if catalog.default_paper(NEGATIVES[neg]) == 'lab_scan_m' else 'lab_scan_m'
            for paper in (None, alt_paper):
                with self.subTest(stock=neg, paper=paper):
                    cfg = darkroom.Settings(
                        material='negative', negative_stock=neg, paper=paper, assist=True,
                        manual=Controls(0.15, -0.05, 0.06, -0.02),
                        finish=darkroom.Finish(0.9, 0.8, 1.0, 36.0, 137),
                    )
                    recipe = self.room.resolve(cfg)
                    ref = recipe.render(self.photo)
                    acc = recipe.render(self.photo, accelerated=True)
                    crop = native_crop(self.photo, recipe, 16, 12, 64, 48)
                    np.testing.assert_allclose(crop, ref[12:60, 16:80], atol=2e-6)
                    tol = 0.02 if catalog.uses_scanner(cfg.stock, cfg.active_paper) else 0.006
                    np.testing.assert_allclose(acc, ref, atol=tol, rtol=0)

                    if metal.available():
                        gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
                        self.assertEqual(backend, 'metal')
                        np.testing.assert_allclose(gpu, acc, atol=2e-4)

                    # Scan finish recipe v2 round-trip
                    sc_recipe = self.room.resolve(replace(cfg, scan=scan_cfg))
                    sc_dict = sc_recipe.as_dict()
                    self.assertEqual(sc_dict['schema'], scan_mod.SCHEMA_V2)
                    self.assertEqual(darkroom.Recipe.parse(json.loads(darkroom.freeze(sc_dict))), sc_recipe)

        # Stock Lab draft inherits negative fidelity cleanly
        draft = stock_lab.VirtualStock.draft('negative', {'r.peak': -5.0, 'g.contrast': 10.0, 'interaction': 0.05})
        vcfg = darkroom.Settings(material='negative', negative_stock='portra400', assist=False, virtual=draft)
        vrec = self.room.resolve(vcfg)
        self.assertEqual(darkroom.Recipe.parse(json.loads(darkroom.freeze(vrec.as_dict()))), vrec)
        vref = vrec.render(self.photo)
        vcpu = preview.cpu(self.photo.rgb, vcfg, preview.prepare(vrec), lambda: None)
        np.testing.assert_allclose(vcpu, vref, atol=0.005)


if __name__ == '__main__':
    unittest.main()
