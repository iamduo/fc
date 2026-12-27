"""R7 development, frozen optics, validation cohorts and slide replay."""
import io
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch

import numpy as np

from research.e100.host import HOST
from filmcomputer import versions
from research.e100 import balance, emulsion, film, optics, portable, prepare, r5, r6, r7
from research.e100 import r7_check, r7_history, r7_k3, spectral as spec, targets

ROOT = prepare.ROOT
READY = (all((ROOT/name).exists() for name in spec.INPUTS)
         and all((ROOT/(name+".zip")).exists() for name in optics.CALIBRATION)
         and emulsion.TREND.exists())


@skipUnless(READY, "Prepare independent E100 using research.e100.prepare --r5")
class DyeFormation(TestCase):
    def test_history_and_unchanged_spectra(self):
        self.assertEqual(r6.identity()["renderer_sha256"],
                         HOST["66c8bcc58553a6480e79fea87feb5ec1185c547ba68782bc700c4efcc0e511ee"])
        record, = [x for x in versions.history()["reversal"] if x["revision"] == r7.REVISION]
        self.assertEqual(record["status"], "research_only")
        self.assertEqual(HOST[record["reference_sha256"]], r7.identity()["renderer_sha256"])
        self.assertEqual(record["profiles"], r6.identity()["profiles"])
        self.assertEqual(r7.identity()["profiles"], record["profiles"])
        np.testing.assert_array_equal(r7.formation().steps.basis,
                                      spec.table(spec.charts.PATH.name)[:, 4:7].T)

    def test_no_colorreference_or_combined_trace_in_formation(self):
        table = spec.table
        dyes = table(spec.charts.PATH.name).copy()
        dyes[:, 7] = np.nan
        h = np.array([[.1, .1, .1], [.003, .11, .97]])
        expected = r7.develop(h)
        for fn in (r6.slide, r7.formation):
            fn.cache_clear()
            self.addCleanup(fn.cache_clear)
        with patch.object(spec, "table", side_effect=lambda name:
                          dyes if name == spec.charts.PATH.name else table(name)), \
             patch.object(targets, "batch", side_effect=AssertionError("K3 in development")), \
             patch.object(optics, "slide", side_effect=AssertionError("R5 optics in development")), \
             patch.object(balance, "factors", side_effect=AssertionError("R5 gain in development")):
            np.testing.assert_array_equal(r7.develop(h), expected)

    def test_bounded_monotone_and_unit_amount(self):
        fit, raw = r7.formation(), r6.slide()
        h = np.geomspace(1.e-6, 100., 12001)[:, None] * np.ones(3)
        amounts = r7.develop(h)
        self.assertTrue(np.all(np.diff(amounts, axis=0) <= 0.))
        np.testing.assert_array_equal(amounts[[0, -1]], raw.amounts[[0, -1]])
        np.testing.assert_array_equal(r7.develop(np.zeros(3)), amounts[0])
        np.testing.assert_allclose(r7.develop(np.full(3, 10.**fit.log_h)), np.ones(3), atol=1.e-13)
        high, low = raw.amounts[[0, -1]]
        before, after = fit.steps.develop(h[6000:8000]), amounts[6000:8000]
        np.testing.assert_allclose((after-low)/(high-after), fit.odds*(before-low)/(high-before))
        for bad in (-1., [0., 0.], [np.inf, 1., 1.], [-1., 1., 1.], [np.nan]*3):
            with self.assertRaises(ValueError):
                r7.develop(bad)
        report = r7_check.kodak()
        self.assertLess(abs(report["luminance_error"]), 1.e-10)
        self.assertEqual(report["knots"], 72)
        self.assertEqual(report["pooled"], 3)
        self.assertAlmostEqual(report["r7"]["knot_peak"][2], .173109, places=5)
        self.assertAlmostEqual(report["r7"]["lab"][3][2], .090, places=2)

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
                r7.render(rgb, latent=b, master=master, **options)
                self.assertEqual(old, spy.call_args_list)
            np.testing.assert_array_equal(a, b)
            np.testing.assert_array_equal(master, r7.develop(film.exposures(b)))
            actual = r7.render(rgb, camera=cam, kelvin=kelvin, latent=b, master=master)
            np.testing.assert_array_equal(actual, r7.reprocess(master))
            np.testing.assert_array_equal(actual, r7.reprocess(b, from_layers=True))
            np.testing.assert_array_equal(r7.render(rgb, camera=cam, kelvin=kelvin, ev=-.5),
                                          r7.reprocess(b, from_layers=True, ev=-.5))
            for view in ("lightbox", "lab_scan"):
                np.testing.assert_array_equal(r7.reprocess(master, view=view), r6.reprocess(master, view=view))
        with TemporaryDirectory() as tmp:
            filename = Path(tmp)/"archive.json"
            cfg = dict(r7.identity(), method="camera", formation=r7.formation().metadata())
            cfg["formation"]["odds"][0] += .01
            filename.write_text(json.dumps(cfg))
            with self.assertRaisesRegex(ValueError, "original R7"):
                r7.replay(filename, Path(tmp))

    def test_grain_and_slide_export(self):
        for measurement in r7_check.grain(768, (137,)).values():
            self.assertAlmostEqual(measurement["mean"], 8., delta=.36)
        master = r7.develop(np.random.default_rng(7).uniform(.001, .9, (6, 1400, 3)))
        settings = dict(revision=r7.REVISION, gate_mm=8., grain=1., diffusion=1., halation=0., ev=0., seed=137)
        big, small = io.BytesIO(), io.BytesIO()
        data = portable.encode(master, settings, big, small)
        self.assertLess(max(data["native_max_xyz"], data["reader_max_xyz"]), 1.e-6)
        for encoded in (big, small):
            header = json.loads(encoded.getvalue().split(b"\n", 1)[0])
            self.assertEqual(header["revision"], 7)
            np.testing.assert_array_equal(header["dye"], r6.slide().basis[:, ::5])

    @skipUnless(all((ROOT/(n+".zip")).exists() for n in targets.HASHES), "Optional six K3 archives")
    def test_k3_verification(self):
        group = targets.batch("E190304")
        for batches in ([], [group, group], [targets.batch(optics.CALIBRATION[0])]):
            with self.assertRaises(ValueError):
                r7_k3.run(batches=batches)
        report = r7_k3.run()
        gray, optical = report["gray"], report["optics"]
        self.assertEqual((report["count"], gray["in_range"], gray["total"]), (1728, 138, 144))
        self.assertEqual(optical["step_range"]["outside"], 456)
        self.assertAlmostEqual(optical["kodak"]["all"]["d50"]["median"], .4274, places=4)
        self.assertAlmostEqual(gray["r7"]["d50"]["median"], 1.7962, places=4)
        self.assertEqual(gray["r7"]["regions"]["60up"]["count"], 36)
        self.assertAlmostEqual(gray["r7"]["regions"]["60up"]["d50"]["median"], 6.94, places=2)
        self.assertAlmostEqual(gray["gs12_inferred_median_cmy"][2], 1.023, places=3)

    @skipUnless(all((r7_history.ROOT/(n+".zip")).exists() for n in r7_history.HASHES), "Optional K3 history")
    def test_earlier_k3_data(self):
        groups = r7_history.unique_batches()
        self.assertEqual(len(groups), 10)
        self.assertFalse(set(g.name for g in groups) & set(targets.HASHES))
        check = r7_k3.run(batches=groups)
        self.assertEqual((check["count"], check["gray"]["in_range"]), (2880, 230))
        self.assertAlmostEqual(check["gray"]["r7"]["d50"]["median"], 1.6565, places=4)
