"""E100 R8 chemistry and numerical checks. Synthetic data and optional public inputs."""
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
from research.e100 import r7_history, r8_check, reversal, spectral as spec, targets

ROOT = prepare.ROOT
READY = (all((ROOT/name).exists() for name in spec.INPUTS)
         and all((ROOT/(name+".zip")).exists() for name in optics.CALIBRATION)
         and emulsion.TREND.exists())


class PhysicalBalances(TestCase):
    def test_transport_and_silver(self):
        rng = np.random.default_rng(87)
        drive = rng.uniform(0., 3., (8, 12, 3))
        result = reversal.process(drive, 250.)
        self.assertEqual(result.remaining.shape, (8, 12, 6))
        self.assertTrue(np.all((result.remaining >= 0.) & (result.remaining <= 1.)))
        self.assertGreaterEqual(result.mobile.min(), 0.)
        self.assertGreaterEqual(result.escaped.min(), 0.)
        np.testing.assert_allclose((result.first_silver+result.color_silver)/reversal.AG, 1.)
        np.testing.assert_allclose(result.mobile.sum(axis=-1)+result.escaped,
                                   (result.first_silver*reversal.IODIDE).sum(axis=-1))
        _, steps = reversal.transport()
        self.assertGreaterEqual(steps.min(), 0.)
        self.assertLessEqual(steps.sum(axis=2).max(), 1.+1.e-12)
        clean = reversal.process(drive, 0.)
        np.testing.assert_allclose(clean.remaining, np.exp(-np.repeat(drive, 2, axis=-1)*reversal.SPEED))
        np.testing.assert_array_equal(reversal.process([0.]*3, 250.).remaining, np.ones(6))

    def test_local_release_and_separate_coats(self):
        pair = np.array([[0., .3, .3], [1., .3, .3]])
        local = reversal.process(pair, 250., reach=0.)
        np.testing.assert_array_equal(local.remaining[0, 2:], local.remaining[1, 2:])
        np.testing.assert_allclose(local.escaped, 0., atol=1.e-12)
        state = reversal.process(pair, 250.)
        self.assertTrue(np.all(state.remaining[1, 2:] > state.remaining[0, 2:]))
        for invalid in ([-.1, 1., 0.], [0., np.nan, 1.], [1., 1.], 2.):
            with self.assertRaises(ValueError):
                reversal.process(invalid, 1.)
        for kwargs in (dict(steps=0), dict(reach=-.1)):
            with self.assertRaises(ValueError):
                reversal.process(pair, 1., **kwargs)


@skipUnless(READY, "Prepare independent E100 using research.e100.prepare --r5")
class ReversalTests(TestCase):
    def test_frozen_history(self):
        self.assertEqual(r7.identity()["renderer_sha256"],
                         HOST["b19d3c34bac287da2f6242573e79b0526d24782c90476452843879bcf3bea44b"])
        entry, = [e for e in versions.history()["reversal"] if e["revision"] == r8.REVISION]
        self.assertEqual(entry["status"], "research_only")
        self.assertEqual(entry["profiles"], r7.identity()["profiles"])
        self.assertEqual(HOST[entry["reference_sha256"]], r8.identity()["renderer_sha256"])

    def test_step_flash(self):
        audit = r8_check.step_flash()
        one, two = audit["film201"]["1"], audit["film201"]["2"]
        self.assertTrue(one["fit"])
        self.assertFalse(two["fit"])
        self.assertAlmostEqual(one["predicted"], .31, places=8)
        self.assertAlmostEqual(two["predicted"], .297381, places=5)
        self.assertLess(two["error"], -.05)
        self.assertGreater(audit["other_coating"]["G_to_B"]["rms"], .25)
        pair = reversal.probe(1., strength=0.)
        self.assertAlmostEqual(*pair["analytical"], places=12)
        self.assertNotAlmostEqual(*pair["composite"], places=4)

    def test_neutral_identity_and_color(self):
        h = np.geomspace(1.e-6, 500., 8193)[:, None]*np.ones(3)
        np.testing.assert_array_equal(r8.develop(h), r7.develop(h))
        self.assertEqual(r8_check.kodak()["r8"]["neutral_change"], 0.)
        h = np.full((3, 3), .1) + np.eye(3)*.1
        free = r8.develop(h, coupled=False)
        np.testing.assert_array_equal(free, r7.develop(h))
        diff = r8.develop(h)-free
        self.assertTrue(np.all(np.diag(diff) < 0.))
        self.assertTrue(np.all(diff[~np.eye(3, dtype=bool)] > 0.))
        for bad in ([.1, np.inf, .2], [1., 2.], [-.1, 0., 0.]):
            with self.assertRaises(ValueError):
                r8.develop(bad)

    def test_solver_convergence_and_no_k3_fit(self):
        for fn in (r8.response, reversal.inhibition):
            fn.cache_clear()
            self.addCleanup(fn.cache_clear)
        with patch.object(targets, "batch", side_effect=AssertionError("K3 in R8 formation")), \
             patch.object(optics, "slide", side_effect=AssertionError("R5 optical calibration")):
            check = r8_check.solver_checks(512)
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
                r8.render(rgb, latent=b, master=master, **options)
                self.assertEqual(old, spy.call_args_list)
            np.testing.assert_array_equal(a, b)
            np.testing.assert_array_equal(master, r8.develop(film.exposures(b)))
            actual = r8.render(rgb, camera=cam, kelvin=kelvin, latent=b, master=master)
            np.testing.assert_array_equal(actual, r8.reprocess(master))
            np.testing.assert_array_equal(actual, r8.reprocess(b, from_layers=True))
            np.testing.assert_array_equal(r8.render(rgb, camera=cam, kelvin=kelvin, ev=-.5),
                                          r8.reprocess(b, from_layers=True, ev=-.5))
            for view in ("lightbox", "lab_scan"):
                np.testing.assert_array_equal(r8.reprocess(master, view=view), r6.reprocess(master, view=view))
        with TemporaryDirectory() as tmp:
            filename = Path(tmp)/"archive.json"
            cfg = dict(r8.identity(), method="camera", chemistry=r8.chemistry())
            cfg["chemistry"]["inhibition"] += .01
            filename.write_text(json.dumps(cfg))
            with self.assertRaisesRegex(ValueError, "original R8"):
                r8.replay(filename, Path(tmp))

    def test_grain_and_slide_export(self):
        master = r8.develop(np.random.default_rng(7).uniform(.001, .9, (6, 1400, 3)))
        settings = dict(revision=r8.REVISION, gate_mm=8., grain=1., diffusion=1., halation=0., ev=0., seed=137)
        big, small = io.BytesIO(), io.BytesIO()
        data = portable.encode(master, settings, big, small)
        self.assertLess(max(data["native_max_xyz"], data["reader_max_xyz"]), 1.e-6)
        for encoded in (big, small):
            header = json.loads(encoded.getvalue().split(b"\n", 1)[0])
            self.assertEqual(header["revision"], 8)
            np.testing.assert_array_equal(header["dye"], r6.slide().basis[:, ::5])

    @skipUnless(all((ROOT/(n+".zip")).exists() for n in targets.HASHES), "Optional six K3 archives")
    def test_target_nonuniqueness(self):
        batches = [targets.batch(name) for name in targets.HASHES if name not in optics.CALIBRATION]
        study = r8_check.k3(batches)
        self.assertEqual(study["gray"]["r8"], study["gray"]["r7"])
        self.assertEqual(study["gray"]["in_range"], 138)
        self.assertEqual(study["inverse"]["plausible"], 1271)
        self.assertEqual(study["inverse"]["over_tenth"], 695)
        self.assertLess(study["inverse"]["max_status_error"], .00001)

    @skipUnless(all((r7_history.ROOT/(n+".zip")).exists() for n in r7_history.HASHES), "Optional K3 history")
    def test_historical_targets(self):
        check = r8_check.inverse_example(r7_history.unique_batches())
        self.assertEqual(check["plausible"], 2033)
        self.assertEqual(check["over_tenth"], 1089)
