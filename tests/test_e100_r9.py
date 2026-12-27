"""E100 R9 growth and numerical checks. Synthetic data and optional public inputs."""
import importlib.util
import io
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch

import numpy as np

from research.e100.host import HOST
from filmcomputer import versions
from research.e100 import emulsion, film, optics, portable, prepare, r5, r6, r7, r8
from research.e100 import coating_probe, physical, r7_history, r9, r9_check, r9_filters
from research.e100 import reversal, spectral as spec, step_flash, targets

ROOT = prepare.ROOT
READY = (all((ROOT/name).exists() for name in spec.INPUTS)
         and all((ROOT/(name+".zip")).exists() for name in optics.CALIBRATION)
         and emulsion.TREND.exists())


class GrowthTests(TestCase):
    def test_prompt_and_uninhibited_limits(self):
        rate = np.array([[0., .15, .7], [1., .02, .5]])
        prompt = np.exp(-np.repeat(rate, 2, axis=-1)*reversal.SPEED)
        np.testing.assert_allclose(physical.process(rate, 0., strength=250.).remaining, prompt)
        free = physical.process(rate, 2., strength=0.).remaining
        np.testing.assert_allclose(free, prompt/(prompt+(1.-prompt)*np.exp(2.)))
        state = physical.process(rate, 2., strength=250.)
        self.assertTrue(np.all((free <= state.remaining) & (state.remaining <= prompt)))
        np.testing.assert_array_equal(state.remaining[0, :2], 1.)
        self.assertGreaterEqual(state.mobile.min(), 0.)
        self.assertGreaterEqual(state.escaped.min(), 0.)
        np.testing.assert_allclose(state.first_silver+state.color_silver,
                                   np.broadcast_to(reversal.AG, (2, 6)))
        np.testing.assert_allclose(state.mobile.sum(axis=-1)+state.escaped,
                                   (state.first_silver*reversal.IODIDE).sum(axis=-1))

    def test_green_drive_and_blue_receiver(self):
        pair = [[0., 0., .3], [0., 1., .3]]
        local = physical.process(pair, 2., strength=250., reach=0.)
        np.testing.assert_array_equal(local.remaining[0, 4:], local.remaining[1, 4:])
        state = physical.process(pair, 2., strength=250.)
        self.assertTrue(np.all(state.remaining[1, 4:] > state.remaining[0, 4:]))
        for bad in (dict(growth=-1.), dict(growth=2., strength=-1.), dict(growth=np.nan)):
            with self.assertRaises(ValueError):
                physical.process(pair, **bad)
        with self.assertRaises(ValueError):
            physical.flash(.1, 1., 1, 1)

    def test_synthetic_beams(self):
        beams = step_flash.bands()
        self.assertEqual(beams.shape, (3, 401))
        np.testing.assert_array_equal(beams.sum(axis=1), 100)
        with self.assertRaises(ValueError):
            step_flash.drives(np.zeros_like(beams), np.ones(401))


@skipUnless(READY, "Prepare independent E100 using research.e100.prepare --r5")
class DevelopmentTests(TestCase):
    def test_frozen_history(self):
        self.assertEqual(r8.identity()["renderer_sha256"],
                         HOST["44a200b8f5cf90be67f63b9091a56295e588a14d65781cd29c224a0a71f0098b"])
        entry, = [e for e in versions.history()["reversal"] if e["revision"] == r9.REVISION]
        self.assertEqual(entry["status"], "research_only")
        self.assertEqual(entry["profiles"], r8.identity()["profiles"])
        self.assertEqual(HOST[entry["reference_sha256"]], r9.identity()["renderer_sha256"])

    def test_step_flash(self):
        first = r9_check.flash()["film201"]
        self.assertTrue(first["1"]["fit"])
        self.assertFalse(first["2"]["fit"])
        self.assertAlmostEqual(first["1"]["predicted"], .31, places=8)
        self.assertAlmostEqual(first["2"]["predicted"], .385816, places=5)
        self.assertLess(abs(first["2"]["error"]), abs(first["2"]["r8"]-.35))
        isolated = step_flash.ideal(physical)
        self.assertAlmostEqual(isolated["score"]["G_to_B"], .337803, places=5)
        self.assertTrue(all(x > 0. for x in isolated["analytical"]["G_to_B"]))
        self.assertTrue(all(x < 0. for x in isolated["composite"]["G_to_B"]))
        self.assertLess(isolated["alternate"]["pooled"], isolated["score"]["pooled"])

    def test_coating_transfer(self):
        result = coating_probe.run()
        original = step_flash.ideal(physical)["analytical"]
        for pair, changes in result["six"].items():
            np.testing.assert_allclose(changes, original[pair], atol=.002)
        self.assertAlmostEqual(result["score"]["pooled"], .18644, places=4)
        for coating in ("eight", "extended"):
            self.assertTrue(all(x > 0. for x in result[coating]["G_to_B"]))
        cases = result["fine_grains"]
        bare = np.array(cases["2-1"]["predicted"])
        self.assertTrue(np.all(cases["2-3"]["predicted"] > bare))
        np.testing.assert_allclose(cases["2-4"]["predicted"], bare, atol=1.e-7)

    def test_incident_spectra(self):
        beams = step_flash.drives(step_flash.bands(), spec.lamp("D55"))
        np.testing.assert_array_equal(beams.diagonal(), 1.)
        self.assertAlmostEqual(beams[1, 2], .0064, places=4)
        test = step_flash.apparatus(beams)["r9"]
        self.assertGreater(test["blocked"][-1], .3)
        self.assertAlmostEqual(test["changes"]["G_to_B"][-1], .0568, places=4)
        self.assertIsNone(test["through_filter"][0])
        self.assertGreater(test["score"]["pooled"], .4)

    @skipUnless(importlib.util.find_spec("pdfplumber") and
                all((r9_filters.ROOT/f"W2-{n}.pdf").exists() for n in r9_filters.HASHES),
                "Optional Wratten 2 charts and pdfplumber")
    def test_wratten_bounds_and_sign(self):
        def beams(green, tail):
            filters = [r9_filters.transmission(n, tail) for n in ("29", green, "98")]
            return step_flash.drives(filters, step_flash.tungsten())
        with self.assertRaises(ValueError):
            r9_filters.transmission("58", .01)
        for green, sign in (("99", 1), ("58", -1)):
            blocked, ceiling = (beams(green, x) for x in (0., .001))
            self.assertLess(blocked[1, 2], ceiling[1, 2])
            for test in (blocked, ceiling):
                probe = step_flash.apparatus(test)["r9"]
                self.assertGreater(probe["blocked"][-1], .2)
                self.assertGreater(sign*probe["changes"]["G_to_B"][-1], .1)

    def test_neutral_identity_and_color(self):
        h = np.geomspace(1.e-6, 500., 8193)[:, None]*np.ones(3)
        np.testing.assert_array_equal(r9.develop(h), r7.develop(h))
        self.assertEqual(r9_check.kodak()["r9"]["neutral_change"], 0.)
        h = np.full((3, 3), .1) + np.eye(3)*.1
        free = r9.develop(h, coupled=False)
        np.testing.assert_array_equal(free, r7.develop(h))
        diff = r9.develop(h)-free
        self.assertTrue(np.all(np.diag(diff) < 0.))
        self.assertTrue(np.all(diff[~np.eye(3, dtype=bool)] > 0.))
        for bad in ([.1, np.inf, .2], [1., 2.], [-.1, 0., 0.]):
            with self.assertRaises(ValueError):
                r9.develop(bad)

    def test_solver_convergence_and_no_k3_fit(self):
        for fn in (r9.response, physical.growth, reversal.inhibition):
            fn.cache_clear()
            self.addCleanup(fn.cache_clear)
        with patch.object(targets, "batch", side_effect=AssertionError("K3 in R9 formation")), \
             patch.object(optics, "slide", side_effect=AssertionError("R5 optical calibration")):
            check = r9_check.solver_checks(512)
        self.assertLess(check["lut_de"]["max"], .04)
        self.assertLess(check["time_absolute"]["max"], .005)
        self.assertLess(check["max_silver_error"], 1.e-12)
        self.assertLessEqual(check["max_mobile_excess"], 1.e-12)

    def test_grain_layers_and_replay(self):
        rgb = np.random.default_rng(7).uniform(.01, .88, (17, 32, 3)).astype("f")
        for cam, kelvin in (("x2d", 5600), ("q1", 6500), ("q1", None), (None, None)):
            a, b = np.empty_like(rgb), np.empty_like(rgb)
            master = np.empty_like(rgb, dtype=float)
            options = dict(camera=cam, kelvin=kelvin, full_width=6016, origin=(10, 100))
            with patch.object(emulsion, "fields", wraps=emulsion.fields) as spy:
                r5.render(rgb, latent=a, **options)
                old = spy.call_args_list.copy()
                self.assertTrue(old)
                spy.reset_mock()
                r9.render(rgb, latent=b, master=master, **options)
                self.assertEqual(old, spy.call_args_list)
            np.testing.assert_array_equal(a, b)
            np.testing.assert_array_equal(master, r9.develop(film.exposures(b)))
            actual = r9.render(rgb, camera=cam, kelvin=kelvin, latent=b, master=master)
            np.testing.assert_array_equal(actual, r9.reprocess(master))
            np.testing.assert_array_equal(actual, r9.reprocess(b, from_layers=True))
            np.testing.assert_array_equal(r9.render(rgb, camera=cam, kelvin=kelvin, ev=-.5),
                                          r9.reprocess(b, from_layers=True, ev=-.5))
            for view in ("lightbox", "lab_scan"):
                np.testing.assert_array_equal(r9.reprocess(master, view=view), r6.reprocess(master, view=view))
        with TemporaryDirectory() as tmp:
            filename = Path(tmp)/"archive.json"
            cfg = dict(r9.identity(), method="camera", chemistry=r9.chemistry())
            cfg["chemistry"]["growth"] += .01
            filename.write_text(json.dumps(cfg))
            with self.assertRaisesRegex(ValueError, "original R9"):
                r9.replay(filename, Path(tmp))

    def test_grain_and_slide_export(self):
        master = r9.develop(np.random.default_rng(7).uniform(.001, .9, (6, 1400, 3)))
        settings = dict(revision=r9.REVISION, gate_mm=8., grain=1., diffusion=1., halation=0., ev=0., seed=137)
        big, small = io.BytesIO(), io.BytesIO()
        data = portable.encode(master, settings, big, small)
        self.assertLess(max(data["native_max_xyz"], data["reader_max_xyz"]), 1.e-6)
        for encoded in (big, small):
            header = json.loads(encoded.getvalue().split(b"\n", 1)[0])
            self.assertEqual(header["revision"], 9)
            np.testing.assert_array_equal(header["dye"], r6.slide().basis[:, ::5])

    @skipUnless(all((ROOT/(n+".zip")).exists() for n in targets.HASHES), "Optional six K3 archives")
    def test_target_nonuniqueness(self):
        batches = [targets.batch(name) for name in targets.HASHES if name not in optics.CALIBRATION]
        study = r9_check.k3(batches)
        self.assertEqual(study["gray"]["r9"], study["gray"]["r8"])
        self.assertEqual(study["gray"]["in_range"], 138)
        self.assertEqual(study["inverse"]["plausible"], 1272)
        self.assertEqual(study["inverse"]["over_tenth"], 316)
        self.assertLess(study["inverse"]["max_status_error"], .00001)

    @skipUnless(all((r7_history.ROOT/(n+".zip")).exists() for n in r7_history.HASHES), "Optional K3 history")
    def test_historical_targets(self):
        check = r9_check.inverse_example(r7_history.unique_batches())
        self.assertEqual(check["plausible"], 2038)
        self.assertEqual(check["over_tenth"], 494)
