"""R6 numerical and replay checks. Only synthetic imagery and optional public data."""
import io
import json
from unittest import TestCase, skipUnless
from unittest.mock import patch

import numpy as np

from research.e100.host import HOST
from filmcomputer import versions
from research.e100 import balance, emulsion, film, optics, portable, prepare, r4, r5, r6
from research.e100 import r6_check as audit, spectral as spec, targets

ROOT = prepare.ROOT
READY = (all((ROOT/name).exists() for name in spec.INPUTS)
         and all((ROOT/(name+".zip")).exists() for name in optics.CALIBRATION)
         and emulsion.TREND.exists())


@skipUnless(READY, "Use research.e100.prepare --r5 to supply the public references")
class E100SeparateMeasurements(TestCase):
    def test_frozen_revisions(self):
        self.assertEqual(r5.identity()["renderer_sha256"],
                         HOST["867bc70279b2439ba4334a7713c725d73fcb5dbdb3ffa88363dffa2fcb007bbe"])
        for renderer in (r4, r5, r6):
            record, = [v for v in versions.history()["reversal"] if v["revision"] == renderer.REVISION]
            self.assertEqual(record["status"], "research_only")
            self.assertEqual(record["profiles"], renderer.identity()["profiles"])
            self.assertEqual(HOST[record["reference_sha256"]], renderer.identity()["renderer_sha256"])

    def test_combined_trace_is_not_a_color_target(self):
        real = spec.table
        dyes = real(spec.charts.PATH.name).copy()
        dyes[:, 7] = np.nan
        h = film.GRAY_H * np.exp2(np.arange(-3, 4))[:, None] * np.ones(3)
        original = r6.slide().develop(h)
        r6.slide.cache_clear()
        self.addCleanup(r6.slide.cache_clear)
        with patch.object(spec, "table", side_effect=lambda name:
                          dyes if name == spec.charts.PATH.name else real(name)), \
             patch.object(balance, "factors", side_effect=AssertionError("R5 gain in R6 scene")), \
             patch.object(optics, "fit", side_effect=AssertionError("K3 optical fit in R6 scene")):
            model = r6.slide()
            np.testing.assert_array_equal(model.basis, dyes[:, 4:7].T)
            np.testing.assert_array_equal(model.develop(h), original)
            layers = np.full((2, 14, 3), .18, np.float32)
            clean = r6.reprocess(layers, from_layers=True, grain=0.)
            self.assertTrue(np.isfinite(clean).all())
            self.assertGreater(clean[0, 0, 2], clean[0, 0, 0])

    def test_separate_charts_and_global_minimum(self):
        report = audit.measurements()
        self.assertEqual(report["knots"], 72)
        r = report["models"]["r6"]
        self.assertLess(max(r["knot_peak"]), 1.e-10)
        self.assertLess(max(r["grid_peak"]), 6.e-5)
        self.assertAlmostEqual(r["steps"][3][2], -7.699, places=2)
        self.assertAlmostEqual(report["page4"]["sum_rms"], .012758, places=5)
        result = report["common"]
        self.assertAlmostEqual(result["lower_bound"], .07953433, places=6)
        self.assertAlmostEqual(result["error"][0], -result["error"][2], places=10)
        np.testing.assert_allclose(audit.readings(result["log_h_by_channel"]).diagonal(),
                                   result["target"], atol=1.e-12)
        axis = r6.slide().log_h
        sampled = audit.readings(np.linspace(axis[0], axis[-1], 50001))
        best = np.min(np.max(abs(sampled - result["target"]), axis=1))
        self.assertTrue(result["lower_bound"] <= best < result["lower_bound"] + .0001)

    @skipUnless((ROOT/"E4024.pdf").exists(), "Optional 2005 E100GX sheet")
    def test_historical_figure(self):
        self.assertLess(max(audit.legacy(ROOT/"E4024.pdf")["max_absolute_error"]), .0001)

    @skipUnless(all((ROOT/(n+".zip")).exists() for n in targets.HASHES), "Optional K3 references")
    def test_independent_density_lookup(self):
        result = audit.checks_k3()
        self.assertEqual((result["count"], result["gray_count"]), (1728, 138))
        self.assertLess(max(result["status_rms"]), .004)
        self.assertEqual(len(result["lookup"]), 6)
        for batch, (step, combined) in result["lookup"].items():
            self.assertNotIn(batch, optics.CALIBRATION)
            self.assertLess(step[2], -7.)
            self.assertLess(abs(combined[2]), .7)
        self.assertAlmostEqual(result["gray_median_p95"]["r6"][0], 7.85, places=2)

    def test_unshifted_development_and_r5_fields(self):
        rgb = np.random.default_rng(8).uniform(.01, .88, (31, 65, 3)).astype("f")
        for cam, kelvin in (("x2d", 5600), ("q1", 6500), ("x2d", None), (None, None)):
            final = np.empty_like(rgb)
            old = np.empty_like(rgb)
            master = np.empty_like(rgb, dtype=float)
            cfg = dict(camera=cam, kelvin=kelvin, full_width=6016, origin=(11, 29))
            original = emulsion.fields
            with patch.object(emulsion, "fields", wraps=original) as spy:
                r5.render(rgb, latent=old, **cfg)
                calls = spy.call_args_list.copy()
                self.assertTrue(calls)
                spy.reset_mock()
                r6.render(rgb, master=master, latent=final, **cfg)
                self.assertEqual(spy.call_args_list, calls)
            np.testing.assert_array_equal(old, final)
            np.testing.assert_array_equal(master, r6.slide().develop(film.exposures(final)))
            # Render again at the corresponding full-frame pitch for replay.
            actual = r6.render(rgb, camera=cam, kelvin=kelvin, latent=final, master=master)
            np.testing.assert_array_equal(actual, r6.reprocess(master))
            np.testing.assert_array_equal(actual, r6.reprocess(final, from_layers=True))
            np.testing.assert_array_equal(r6.reprocess(final, from_layers=True, ev=.5),
                                          r6.render(rgb, camera=cam, kelvin=kelvin, ev=.5))
        with self.assertRaises(ValueError):
            r6.reprocess(master, ev=1.)
        with self.assertRaises(ValueError):
            r6.reprocess(final)
        with self.assertRaises(ValueError):
            r6.transmit(master, 3., final, strength=3.)

    def test_physical_grain_and_exchange(self):
        amount, slope = r6.grain_reference()
        self.assertAlmostEqual(float(r6.slide().transmittance(amount) @ balance.visual()), .1)
        for pitch in (36000/11664, 36000/6016):
            response = slope * emulsion.amplitude(amount) * r6.grain_scale(pitch)
            meter = emulsion.covariances(pitch, emulsion.COUPLING)[1]
            measured = np.sqrt(response @ meter @ response) * emulsion.model(pitch)[0]
            self.assertAlmostEqual(measured, .008, places=12)
        for measurement in audit.grain(768, (137,)).values():
            self.assertAlmostEqual(measurement["mean"], 8., delta=.36)

        data = r6.slide().develop(np.random.default_rng(6).uniform(.001, .9, (6, 1400, 3)))
        cfg = dict(revision=r6.REVISION, gate_mm=8., grain=1., diffusion=1., halation=0., ev=0., seed=137)
        full, small = io.BytesIO(), io.BytesIO()
        result = portable.encode(data, cfg, full, small)
        self.assertLess(result["native_max_xyz"], 1.e-6)
        self.assertLess(result["reader_max_xyz"], 1.e-6)
        header = json.loads(full.getvalue().split(b"\n", 1)[0])
        self.assertEqual(header["revision"], 6)
        np.testing.assert_array_equal(header["dye"], r6.slide().basis[:, ::5])
        np.testing.assert_array_equal(portable.data()[1], optics.slide().basis[:, ::5])
