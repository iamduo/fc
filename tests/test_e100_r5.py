"""Independent E100 R5. Synthetic patches only. Public charts are opt-in."""
import io
import json
from unittest import TestCase, skipUnless

import numpy as np

from research.e100.host import HOST
from filmcomputer import versions
from research.e100 import balance, emulsion, optics, portable, prepare, r4, r5
from research.e100 import r5_check, render, scan_check, spectral as spec, targets

DATA = prepare.ROOT
READY = (all((DATA/name).exists() for name in spec.INPUTS)
         and all((DATA/(name+".zip")).exists() for name in optics.CALIBRATION)
         and emulsion.TREND.exists())


class References(TestCase):
    def test_opt_in_inputs(self):
        self.assertEqual(set(prepare.sources(r5=True)) - set(prepare.sources()), {"5294.pdf"})
        self.assertTrue(set(prepare.sources(r5=True)) <= set(prepare.sources(audit=True)))
        self.assertEqual(prepare.sources(r5=True)["5294.pdf"], prepare.sources(audit=True)["5294.pdf"])
        with self.assertRaises(ValueError):
            portable.renderer(dict(revision="unexpected"))

    def test_aperture_limit(self):
        # Against direct quadrature of the covariance of two integrated pixels.
        for sigma, pitch in ((4., 3.), (7., 6.), (5., 45.)):
            axis = (np.arange(1024)+.5)*pitch/1024
            for d in (0, pitch, 2*pitch):
                z = (d+axis[:, None]-axis)/sigma
                exact = np.exp(-.5*z*z).mean()/(np.sqrt(2*np.pi)*sigma)
                self.assertAlmostEqual(float(emulsion._sampled(d, sigma, pitch)), exact, places=7)

    def test_scan_screen_and_repeated_color(self):
        rng = np.random.default_rng(13)
        mono = .2 + .005*rng.standard_normal((4, 48, 48, 1))
        # Match log-RGB fluctuations exactly while retaining nonzero Lab chroma.
        rgb = mono * np.array([.8, 1., 1.3])
        result = scan_check.features(rgb, screen=True)
        self.assertEqual(result.shape, (4, 15))
        np.testing.assert_allclose(result[:, :3], np.ones((4, 3)), atol=1.e-9)
        flat = np.full_like(rgb, .18)
        self.assertEqual(len(scan_check.features(flat, screen=True)), 0)
        self.assertEqual(len(scan_check.HASHES), 6)


@skipUnless(READY, "Use research.e100.prepare --r5 for the public references")
class Emulsion(TestCase):
    def test_frozen_history_and_balance(self):
        self.assertEqual(r4.identity()["renderer_sha256"],
                         HOST["7243b1ecf949328b400ff02e1e17a1419e1cc62b13cdd6ce9fe33a4113c575dd"])
        reference = next(r for r in versions.history()["reversal"] if r["revision"] == r5.REVISION)
        self.assertEqual(reference["status"], "research_only")
        self.assertEqual(HOST[reference["reference_sha256"]], r5.identity()["renderer_sha256"])
        self.assertEqual(reference["profiles"], r5.identity()["profiles"])
        check = r5_check.registration()
        lab = np.array(check["r5_lab"])
        self.assertLess(np.max(np.linalg.norm(lab[:, 1:], axis=1)), 1.15)
        self.assertTrue(np.all(np.diff(lab[:, 0]) > 0))
        self.assertLess(check["max_change_L"], .13)
        self.assertLess(abs(check["r4_lab"][3][0]-lab[3, 0]), 1.e-8)
        self.assertGreater(check["chart_r5_same_H"]["rms"][2], .12)
        np.testing.assert_allclose(check["chart_r5_instrument"]["rms"], check["chart_r4"]["rms"],
                                   atol=1.e-12)
        for h, row in [(0., 0), (100., -1)]:
            np.testing.assert_array_equal(balance.develop(np.full(3, h)), optics.slide().amounts[row])

    @skipUnless(all((DATA/(code+".zip")).exists() for code in targets.HASHES), "All nine K3 batches")
    def test_separate_gray_ladders(self):
        stats = r5_check.grays()
        self.assertEqual((stats["in_range"], stats["total"]), (138, 144))
        self.assertLess(stats["r5"]["median"], 1.5)
        for key, median in stats["r5"]["median_by_batch"].items():
            self.assertNotIn(key, optics.CALIBRATION)
            self.assertLess(median, stats["r4"]["median_by_batch"][key])

    def test_scale_and_conservation(self):
        radii = emulsion.widths()
        f = spec.table("e100_mtf.csv")
        amp = np.sqrt(np.exp(-(2*np.pi*f[:, :1, None]/1000*radii)**2).mean(axis=1))
        self.assertGreaterEqual(np.min(amp-f[:, 1:]), -1.e-10)
        np.testing.assert_allclose((amp-f[:, 1:]).min(axis=0), 0., atol=1.e-10)
        x, y = emulsion.envelope()
        self.assertTrue(np.all(np.diff(x) > 0.) and np.all(np.diff(y) >= 0.))
        self.assertTrue(2. < y[-1] < 2.4)
        self.assertEqual(np.interp(1., x, y), 1.)
        for pitch in (36000/11664, 36000/6016):
            _, stats = r5_check.patch(pitch, 1., 768, 137, 5)
            self.assertAlmostEqual(stats["rms"], 8., delta=.36)
            self.assertLess(stats["mean_error"], .0025)
            a = balance.step(1.)
            ratio = emulsion.amplitude(np.stack([np.zeros(3), a, 3*a, 4*a]))
            np.testing.assert_allclose(ratio[:2], [np.zeros(3), a])
            np.testing.assert_array_equal(ratio[2], ratio[3])

    def test_phase_area_and_crops(self):
        # Same physical region at two samplings before the small correction
        # for the sampled densitometer's aperture.
        fine = emulsion.fields((202, 244), 3., origin=(102, 80)) / emulsion.model(3.)[0]
        coarse = emulsion.fields((101, 122), 6., origin=(51, 40)) / emulsion.model(6.)[0]
        np.testing.assert_allclose(fine.reshape(101, 2, 122, 2, 3).mean(axis=(1, 3)), coarse,
                                   rtol=1.e-5, atol=3.e-7)
        for pitch in (3.08642, 5.98404, 13.5, 34., 1200.):
            all_cells = emulsion.fields((127, 89), pitch, seed=100)
            crop = emulsion.fields((20, 21), pitch, seed=100, origin=(18, 33))
            np.testing.assert_array_equal(all_cells[18:38, 33:54], crop)
            self.assertFalse(np.array_equal(crop, emulsion.fields(crop.shape, pitch, seed=101,
                                                                   origin=(18, 33))))
        for seed in (-1, 2**64):
            with self.assertRaises(ValueError):
                emulsion.fields((4, 5), 6., seed=seed)

    def test_exposure_archive_and_exchange(self):
        rng = np.random.default_rng(73)
        rgb = rng.uniform(.015, .84, size=(32, 79, 3)).astype("f")
        for camera, kelvin in (("q1", 6500), ("x2d", 5600), ("x2d", None), (None, None)):
            options = dict(camera=camera, kelvin=kelvin)
            old, new = np.empty_like(rgb), np.empty_like(rgb)
            master = np.empty_like(rgb, dtype=float)
            r4.render(rgb, latent=old, **options)
            result = r5.render(rgb, latent=new, master=master, **options)
            np.testing.assert_array_equal(old, new)
            np.testing.assert_array_equal(r5.reprocess(master), result)
            np.testing.assert_array_equal(r5.reprocess(new, from_layers=True), result)
            np.testing.assert_array_equal(r5.reprocess(new, from_layers=True, ev=.5),
                                          r5.render(rgb, ev=.5, **options))
            off = r5.reprocess(master, grain=0.)
            self.assertGreater(np.std(result-off), 0.)
        with self.assertRaises(ValueError):
            r5.render(rgb, kelvin=5500)
        with self.assertRaises(ValueError):
            r5.reprocess(master, ev=.25)
        with self.assertRaises(ValueError):
            r5.reprocess(master.astype("f"))
        # At a native pitch. Check the independent compact reader equation.
        master = balance.develop(rng.uniform(.001, .8, size=(8, 1400, 3)))
        cfg = dict(revision=r5.REVISION, gate_mm=8., grain=1., diffusion=1., halation=0., ev=0., seed=137)
        full, small = io.BytesIO(), io.BytesIO()
        score = portable.encode(master, cfg, full, small)
        self.assertLess(score["native_max_xyz"], 1.e-6)
        line, body = full.getvalue().split(b"\n", 1)
        meta = json.loads(line)
        self.assertEqual(meta["revision"], 5)
        q = np.frombuffer(body, "<f4").reshape(-1, 3)
        t = 10.**(-q @ meta["dye"])
        for view in ("lightbox", "lab_scan"):
            expected = r5.reprocess(master, gate_mm=8., view=view)
            decoded = render.screen(t @ meta["views"][view]).reshape(master.shape)
            np.testing.assert_allclose(decoded, expected, atol=1.e-6)
