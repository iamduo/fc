"""Numerical regressions for the local reference data. No personal photographs."""
import unittest

import numpy as np

from research.e100 import benchmark, camera, checks, evidence, optics, prepare, targets, target_check
from research.e100 import exposure_check, spectral as spec

ROOT = targets.ROOT
BASE = all((ROOT/name).is_file() for name in spec.INPUTS)
ORIGINAL = all((ROOT/name).is_file() for name in ("e100.csv", "e100_dyes.csv"))
K3 = all((ROOT/f"{code}.zip").is_file() for code in targets.HASHES)


class ReferenceInputs(unittest.TestCase):
    def test_held_out_separation(self):
        self.assertEqual(len(prepare.sources()), 7)
        test = set(targets.HASHES) - set(optics.CALIBRATION)
        self.assertEqual(len(test), 6)
        for name in test:
            self.assertNotIn(name+".zip", prepare.sources())
        for name in ("japan.csv", "daylights.csv", "skin.txt", "cieskin.xlsx"):
            self.assertIn(name, prepare.sources(audit=True))
            self.assertNotIn(name, prepare.sources())

    @unittest.skipUnless(BASE, "Independent camera model required")
    def test_comparison_starts_from_common_neutral(self):
        light = spec.lamp("D55")
        levels = np.array([.01, .18, .6])
        samples = levels[:, None] * light
        expected = np.repeat(levels[:, None], 3, axis=1)

        def identity(rgb):
            np.testing.assert_allclose(rgb, expected, atol=2.e-9)
            return {"identity": rgb}

        for cam in ("x2d", "q1"):
            sensor = spec.sensor_weights(cam)
            transform = exposure_check.bridge(sensor)
            np.testing.assert_allclose(transform.sum(axis=0), 1., atol=1.e-14)
            result = exposure_check.compare(identity, samples, sensor, sensor, ideal=True)
            self.assertEqual(set(result), {"r3", "r4", "identity/camera", "identity/colorimetric"})
            for score in result.values():
                self.assertLess(score["rmse"], 1.e-8)
                self.assertEqual((score["cases"], score["negative_rgb_clamped"]), (3, 0))

    @unittest.skipUnless(BASE and K3, "Private K3 test batches")
    def test_new_both_patch_and_production_batch(self):
        report = target_check.run()
        self.assertEqual(report["per_batch_reserved"], 96)
        self.assertLess(report["lab_roundtrip"], .01)
        self.assertLess(report["status_roundtrip"], .004)
        self.assertLess(report["reserved_visual_roundtrip"], .003)
        self.assertLess(report["published"]["reserved"]["r3"]["visual_rmse"], .0045)
        for name in ("published", "integrated"):
            summary = report[name]
            metrics = summary["reserved"]["r3"]
            self.assertEqual((metrics["count"], metrics["unattainable"]), (576, 0))
            self.assertLess(metrics["spectral_rmse"], .026)
            self.assertLess(metrics["rmse_420_680"], .015)
            self.assertLess(metrics["D50"]["median"], .25 if name == "published" else .12)
            for lamp in target_check.LAMPS:
                self.assertGreater(metrics["wins_over_r2"][lamp], 475)
            for batch in report["batches"]:
                group = summary[batch]
                self.assertLess(group["r3"]["D50"]["median"], group["r2"]["D50"]["median"])

    @unittest.skipUnless(BASE and ORIGINAL and (ROOT/"japan.csv").exists()
                         and (ROOT/"daylights.csv").exists(), "Morimoto evaluation spectra")
    def test_external_surface_and_light_grid(self):
        surfaces, lamps = evidence.japan()
        self.assertEqual((len(surfaces), len(lamps)), (307, 118))
        for key in ("x2d", "q1"):
            result = benchmark.evaluate(key, surfaces, lamps, check_cct=True)
            self.assertEqual(result["r2_cct"]["cases"], 36226)
            self.assertLess(result["r2_cct"]["rmse"], .18)
            self.assertLess(result["r2_cct"]["over_one"], 300)
            self.assertGreater(result["r2_cct"]["max"], 2.)  # do not discard hard colors
            self.assertEqual(result["cct_wins_over_r1"]["lights_won"], 118)

    @unittest.skipUnless(BASE and (ROOT/"cieskin.csv").exists(), "CIE evaluation spectra")
    def test_external_skin_records(self):
        rows = evidence.cie_skin()
        self.assertEqual(rows.shape, (11234, 401))
        for name in ("x2d", "q1"):
            lamp = spec.lamp("D55")
            raw = rows @ spec.camera_matrix(name, lamp)
            model = camera.fit(spec.sensor_weights(name), lamp)
            error = np.log2(model.predict(raw)/spec.expose_spectra(rows, lamp))
            self.assertLess(benchmark.statistics(error)["rmse"], .11)

    @unittest.skipUnless(BASE and all((ROOT/name).exists() for name in checks.OTHER_TABLES),
                         "Independent tungsten filter and 5294 data")
    def test_secondary_checks(self):
        for result in checks.tungsten().values():
            self.assertLess(result["corrected_span"], .22)
            self.assertGreater(result["unfiltered_span"], 1.4)
        errors = checks.other_stock()["log_errors"]
        self.assertLess(errors["1"]["rmse"], errors["0.5"]["rmse"])
        self.assertLess(errors["0.5"]["rmse"], errors["0"]["rmse"])
