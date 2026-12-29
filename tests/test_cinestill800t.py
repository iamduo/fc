"""Verification tests for CineStill 800T sensitometry, tungsten balance, halation, grain, Stock Lab and replay."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

import colour
import numpy as np

from filmcomputer import derivatives, fast, material, metal, optics, preview, spectra as sp, stock_lab, stocks
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings, export, freeze
from filmcomputer.detail import native_crop
from filmcomputer.photo import load, write_image
from filmcomputer.types import Controls, MATERIALS, RELEASED_SLIDES
from filmcomputer.versions import history, stock_revision
from filmcomputer.worker import Workspace


class CineStill800TTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        rng = np.random.default_rng(800)
        img = rng.uniform(.008, .85, (192, 288, 3)).astype('f')
        # Add a bright lamp spot on a dark corner to exercise red halation.
        img[:48, :48] = .008
        img[22:26, 22:26] = 12.0
        cls.src = cls.folder / 'scene.png'
        write_image(cls.src, np.clip(img, 0., 1.))
        cls.photo = load(cls.src)
        cls.high_photo = replace(cls.photo, rgb=img)
        cls.room = Darkroom(cls.photo)

    def test_existing_stock_hashes_unchanged(self):
        """Adding CineStill 800T must not alter any frozen v1/v2 stock fingerprint."""
        reg = history()
        self.assertIn('cinestill800t', reg)
        # Prior cinestill800t-v1 entry must remain preserved in stock_versions.json
        revs = [e['revision'] for e in reg['cinestill800t'] if not e.get('status')]
        self.assertIn('cinestill800t-v1', revs)
        self.assertIn('cinestill800t-v2', revs)
        self.assertIn('cinestill800t-v3', revs)
        self.assertIn('cinestill800t-v4', revs)
        self.assertIn('cinestill800t-v5', revs)
        self.assertIn('cinestill800t-v6', revs)
        self.assertEqual(revs[-1], 'cinestill800t-v7')
        for stock in (*MATERIALS, *RELEASED_SLIDES.values()):
            v1 = reg[stock][0]
            self.assertEqual(material.fingerprint(stock), v1['reference_sha256'], stock)
            self.assertEqual(fast.fingerprint(stock), v1['accelerated_sha256'], stock)

    def test_tungsten_and_daylight_balance(self):
        """4050 K fallback lab-balanced print (mired midpoint of 3200 K and D55) is neutral at 4050 K, warm at 3200 K, and cool in D55 daylight."""
        p = stocks.process('cinestill800t')
        d55 = sp._cie()[1]
        obs = sp.observer(d55, sp.RGB_TO_XYZ)
        # Direct 4050 K spectral exposure -> exact linear sRGB (0.18, 0.18, 0.18)
        denom = (stocks.reference_white('cinestill800t')[:, None] * p.film.sensitivity).sum(axis=0)
        x_4050 = .18 * (stocks._normalized_illuminant(4050.)[:, None] * p.film.sensitivity).sum(axis=0) / denom
        direct_4050 = material._finish(material._density(x_4050[None, :], p, Controls(), np.zeros(2)), p, Controls(), np.zeros(2))[0]
        np.testing.assert_allclose(direct_4050, .18, atol=1e-7)
        # Reconstructed 4050 K Rec.2020 RGB stays close to neutral (metameric reconstruction difference)
        rgb_4050 = (stocks._normalized_illuminant(4050.) / d55 * .18) @ obs
        out_4050 = stocks.forward(rgb_4050, 'cinestill800t')
        np.testing.assert_allclose(out_4050, .18, atol=2e-2)
        # D55 daylight neutral card -> cool blue-leaning print (B > G > R), warmed smoothly by Warmth
        out_d55 = stocks.forward(np.full(3, .18), 'cinestill800t')
        self.assertTrue(out_d55[2] > out_d55[1] > out_d55[0])
        warmed = stocks.forward(np.full(3, .18), 'cinestill800t', Controls(warmth=.60))
        self.assertGreater(warmed[0], out_d55[0])
        self.assertLess(warmed[2], out_d55[2])
        # 3200 K tungsten neutral card -> warm-leaning print (R > G > B)
        rgb_3200 = (stocks._normalized_illuminant(3200.) / d55 * .18) @ obs
        out_3200 = stocks.forward(rgb_3200, 'cinestill800t')
        self.assertTrue(out_3200[0] > out_3200[1] > out_3200[2])
        # Paper EV darkens the print just like Portra 400
        darker = stocks.forward(np.full(3, .18), 'cinestill800t', Controls(print_ev=.5))
        self.assertTrue(np.all(darker < out_d55))

    def test_halation_is_red_dominant_and_conserves_uniform_fields(self):
        """Remjet-free halation spreads red strongly around bright points and preserves uniform fields."""
        opt = stocks.optic('cinestill800t')
        self.assertEqual(opt.return_fraction, (.48, .045, .003))
        self.assertGreater(opt.return_fraction[0], 5. * opt.return_fraction[1])
        self.assertGreater(opt.return_fraction[0], 50. * opt.return_fraction[2])
        # Safe at max slider (halation=2.0)
        for c in range(3):
            energy = opt.return_fraction[c] * 2.0
            self.assertLess(.76 * energy, 1.0)
            self.assertLess(.24 * energy / (1. - .76 * energy), 1.0)
        # Uniform field invariant under optical scatter + halation
        uniform = np.full((65, 65, 3), .18, dtype='f')
        field = uniform.copy()
        optics._optical(field, 12., opt, 1.0, 1.0, np.empty((65, 65), 'f'))
        np.testing.assert_allclose(field, uniform, atol=1e-6)
        # Isolated bright white point creates red-dominant halo exceeding Portra 400
        h = w = 129
        bg = np.full((h, w, 3), .18 * 2.**-5, dtype='f')
        pts = bg.copy()
        pts[64, 64] = .18 * 256.
        for name, out_dict in [('negative', {}), ('cinestill800t', {})]:
            cfg = Settings(material='negative', negative_stock='portra400' if name == 'negative' else 'cinestill800t',
                           assist=False, finish=Finish(grain=0., halation=1., diffusion=0., gate_mm=36.))
            ph_bg = replace(self.photo, rgb=bg)
            ph_pt = replace(self.photo, rgb=pts)
            r = Darkroom(ph_bg).resolve(cfg)
            img_bg = native_crop(ph_bg, r, 0, 0, w, h)
            img_pt = native_crop(ph_pt, replace(r, source=ph_pt.digest, anchor=ph_pt.anchor), 0, 0, w, h)
            yy, xx = np.ogrid[:h, :w]
            dist = np.hypot(xx - 64, yy - 64)
            ring = (dist >= 2) & (dist <= 6)
            out_dict['ring'] = (img_pt - img_bg)[ring].mean(axis=0)
            if name == 'negative':
                p4_ring = out_dict['ring']
            else:
                c8_ring = out_dict['ring']
        self.assertGreater(c8_ring[0], c8_ring[1] * 2.5)
        self.assertGreater(c8_ring[0], p4_ring[0] * 3.0)

    def test_derivatives_match_finite_differences(self):
        rng = np.random.default_rng(19)
        rgb = rng.uniform(.02, .8, (40, 3))
        ctl = Controls(.2, -.15, .12, -.04)
        val, jac = derivatives.linearize(rgb, 'cinestill800t', ctl)
        np.testing.assert_allclose(val, stocks.forward(rgb, 'cinestill800t', ctl), atol=1e-12)
        eps = 1e-6
        for i, field in enumerate(('film_ev', 'print_ev', 'warmth', 'tint')):
            hi = stocks.forward(rgb, 'cinestill800t', replace(ctl, **{field: getattr(ctl, field) + eps}))
            lo = stocks.forward(rgb, 'cinestill800t', replace(ctl, **{field: getattr(ctl, field) - eps}))
            np.testing.assert_allclose(jac[:, :, i], (hi - lo) / (2 * eps), atol=1e-6)

    def test_reference_compiled_crop_metal_and_replay_parity(self):
        cfg = Settings(material='negative', negative_stock='cinestill800t', assist=True,
                       manual=Controls(.15, -.1, .2, -.03), finish=Finish(.8, .9, 1., 36., 42))
        recipe = self.room.resolve(cfg)
        data = recipe.as_dict()
        self.assertEqual(data['stock_revision'], 'cinestill800t-v7')
        self.assertTrue(data['settings']['highlight_recovery'])
        self.assertTrue(data['settings']['asymmetric_dir'])
        self.assertTrue(data['settings']['two_pop_grain'])
        self.assertTrue(data['settings']['bayer_chroma_clean'])
        self.assertEqual(data['settings']['material'], 'negative')
        self.assertEqual(data['settings']['negative_stock'], 'cinestill800t')
        self.assertEqual(Recipe.parse(json.loads(freeze(data))), recipe)

        ref = recipe.render(self.photo)
        acc = recipe.render(self.photo, accelerated=True)
        crop = native_crop(self.photo, recipe, 40, 30, 96, 72)
        np.testing.assert_allclose(crop, ref[30:102, 40:136], atol=2e-6)
        lab = lambda a: colour.XYZ_to_Lab(a @ sp.SRGB_TO_XYZ.T)
        de = colour.delta_E(lab(ref), lab(acc), method='CIE 2000')
        self.assertLess(float(np.percentile(de, 95)), .15)
        self.assertLess(float(np.max(de)), 1.0)

        # Metal preview parity if available on this Mac
        if metal.available():
            gpu, backend = preview.render(recipe, self.photo, False, lambda: None)
            self.assertEqual(backend, 'metal')
            np.testing.assert_allclose(gpu, acc, atol=2e-4)

        # Export & replay round-trip
        for accelerated in (False, True):
            out = self.folder / f'800t-{accelerated}.tif'
            export(recipe, self.photo, out, accelerated=accelerated)
            saved = json.loads(Path(str(out) + '.film.json').read_text())
            restored = Recipe.parse(saved)
            self.assertEqual(restored, recipe)
            np.testing.assert_array_equal(restored.render(self.photo, accelerated=accelerated),
                                          acc if accelerated else ref)

    def test_stock_lab_and_worker_and_cli(self):
        cfg = Settings(material='negative', negative_stock='cinestill800t', assist=False,
                       finish=Finish(.7, .7, 1., 36., 137))
        draft = stock_lab.VirtualStock.draft('cinestill800t', {'r.peak': -10., 'g.contrast': 15., 'interaction': .05})
        vcfg = replace(cfg, virtual=draft)
        recipe = self.room.resolve(vcfg)
        self.assertEqual(Recipe.parse(json.loads(freeze(recipe.as_dict()))), recipe)
        ref = recipe.render(self.photo)
        cpu = preview.cpu(self.photo.rgb, vcfg, preview.prepare(recipe), lambda: None)
        np.testing.assert_allclose(cpu, ref, atol=.003)

        # Desktop worker films contact sheet and Stock Lab
        worker = Workspace(self.folder)
        reply = worker.execute(dict(
            source=str(self.src), mode='films', linear_surface=True,
            settings=cfg.as_dict() if hasattr(cfg, 'as_dict') else recipe.as_dict()['settings'],
            stocks=[dict(material='negative', negative_stock='portra400', slide_stock='ektachrome100'),
                    dict(material='negative', negative_stock='cinestill800t', slide_stock='ektachrome100')],
        ))
        self.assertEqual(len(reply['paths']), 2)
        lab_reply = worker.execute(dict(
            source=str(self.src), mode='lab', axis='r.peak', changes={'r.peak': -5.},
            settings=dict(material='negative', negative_stock='cinestill800t', assist=False),
        ))
        self.assertEqual(len(lab_reply['values']), 5)

        # CLI --negative-stock cinestill800t
        cli_out = self.folder / 'cli-800t.png'
        subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(cli_out),
                        '--material', 'negative', '--negative-stock', 'cinestill800t', '--plain'],
                       check=True, capture_output=True)
        sidecar = json.loads(Path(str(cli_out) + '.film.json').read_text())
        self.assertEqual(sidecar['stock_revision'], 'cinestill800t-v7')
        self.assertTrue(sidecar['settings']['highlight_recovery'])
        self.assertTrue(sidecar['settings']['asymmetric_dir'])
        self.assertTrue(sidecar['settings']['two_pop_grain'])
        self.assertTrue(sidecar['settings']['bayer_chroma_clean'])
        self.assertEqual(sidecar['settings']['negative_stock'], 'cinestill800t')
        # CLI --legacy-negative preserves cinestill800t-v5
        cli_v5 = self.folder / 'cli-800t-v5.png'
        subprocess.run([sys.executable, '-m', 'filmcomputer', str(self.src), str(cli_v5),
                        '--material', 'negative', '--negative-stock', 'cinestill800t',
                        '--legacy-negative', '--plain'],
                       check=True, capture_output=True)
        sidecar_v5 = json.loads(Path(str(cli_v5) + '.film.json').read_text())
        self.assertEqual(sidecar_v5['stock_revision'], 'cinestill800t-v5')
        self.assertNotIn('highlight_recovery', sidecar_v5['settings'])
        self.assertNotIn('asymmetric_dir', sidecar_v5['settings'])

    def test_spectral_halation_invariants_and_v1_history(self):
        from filmcomputer import fast, halation
        from filmcomputer.versions import history
        self.assertEqual(len(halation.TIR_WEIGHTS), 8)
        self.assertAlmostEqual(sum(halation.TIR_WEIGHTS), 1.0, places=9)
        self.assertEqual(halation.DEFAULT_SLIDER, 1.0)
        self.assertEqual(halation.effective_amount(1.0), 1.0)
        revs = [e['revision'] for e in history()['cinestill800t'] if not e.get('status')]
        self.assertIn('cinestill800t-v1', revs)
        self.assertIn('cinestill800t-v2', revs)
        self.assertIn('cinestill800t-v3', revs)
        self.assertIn('cinestill800t-v4', revs)
        self.assertIn('cinestill800t-v5', revs)
        self.assertIn('cinestill800t-v6', revs)
        self.assertEqual(revs[-1], 'cinestill800t-v7')
        # Direct 3200 K spectral flat-field invariance.
        sens = stocks.process('cinestill800t').film.sensitivity
        ref = stocks.reference_white('cinestill800t')[:, None]
        denom = (ref * sens).sum(axis=0)
        wt, wp = halation.spectral_weights('cinestill800t')
        r_tot = halation.reference_ratios('cinestill800t')
        direct = (ref * sens).sum(axis=0) / denom
        ret = (ref * (wt + wp) * sens).sum(axis=0) / denom
        np.testing.assert_allclose((direct + ret) / (1.0 + r_tot), 1.0, atol=1e-12)

        # Reference vs fast halation parity and linear scaling before development.
        h, w = 97, 97
        pt = np.zeros((h, w, 3), dtype=np.float32)
        pt[48, 48] = [4.0, 2.0, 1.0]
        tbl_d = stocks.table('cinestill800t', 0, False)
        ht, hp = halation.exposure_tables('cinestill800t')
        pitch = 36.0 * 1000.0 / w
        f_ref = sp.expose(pt.reshape(-1, 3).astype(float), tbl_d).reshape(h, w, 3).astype(np.float32)
        f_fast = f_ref.copy()
        temp = np.empty((h, w), np.float32)
        plane = np.empty((h, w), np.float32)
        halation.apply_reference(f_ref, pt, ht, hp, pitch, 1.0, r_tot, temp)
        halation.apply_fast(f_fast, pt, fast._quad(ht), fast._quad(hp), pitch, 1.0, r_tot, plane, temp)
        np.testing.assert_allclose(f_ref, f_fast, atol=2e-6)

        f10 = sp.expose((pt * 10.0).reshape(-1, 3).astype(float), tbl_d).reshape(h, w, 3).astype(np.float32)
        halation.apply_fast(f10, pt * 10.0, fast._quad(ht), fast._quad(hp), pitch, 1.0, r_tot, plane, temp)
        np.testing.assert_allclose(f10[48, 50], f_fast[48, 50] * 10.0, rtol=2e-6, atol=1e-8)


if __name__ == '__main__':
    unittest.main()
