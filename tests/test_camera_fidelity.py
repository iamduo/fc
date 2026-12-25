"""Numerical checks need no private photographs, camera CSVs or Spektrafilm."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import numpy as np
from research import camera_fidelity as lab, e100_chart


class CameraFidelityChecks(unittest.TestCase):
    def test_light_and_color_sets(self):
        train, test = lab.patches()
        bank, lights = lab.lamps(lab.LIGHTS + lab.EXTRA)
        self.assertEqual((len(train), len(test), len(lights)), (24, 99, 30))
        self.assertEqual(len(set(lab.LIGHTS + lab.EXTRA)), 30)
        for fitted, held_out in ((bank, lights), (train, test)):
            self.assertFalse(np.any(np.all(np.isclose(fitted[:, None], held_out), axis=2)))
        # All test lamps are matched in Y, without normalizing their RGB channels.
        cmf, d55, _ = lab.sp._cie()
        np.testing.assert_allclose(lights @ cmf[:, 1], d55 @ cmf[:, 1])
        np.testing.assert_allclose(lights[1], d55)

    def test_gray_and_exposure_scale(self):
        rng = np.random.default_rng(7)
        inputs = rng.uniform(.02, .9, (90, 6))
        out = rng.uniform(.02, .9, (90, 3))
        for width in (3, 6):
            x = inputs[:, :width]
            fit = lab.ExposureFit.train(x, out)
            np.testing.assert_allclose(fit.predict(np.full((1, width), .18)), .18)
            np.testing.assert_allclose(fit.predict(2 * x), 2 * fit.predict(x))
            if width == 6:
                np.testing.assert_allclose(fit.predict(x * [1, 1, 1, .125, .125, .125]), fit.predict(x))
            with self.assertRaises(ValueError):
                fit.predict(x * 0)
            with self.assertRaises(ValueError):
                lab.ExposureFit.train(x, out * np.nan)

    def test_invalid_exposure_counts_as_a_failure(self):
        target = np.ones((21, 3))
        estimate = target.copy()
        estimate[0] = [2, .5, 1]
        estimate[1] = [0, np.nan, np.inf]
        rmse, tail, misses, failures = lab.score(estimate, target)
        self.assertEqual((rmse, tail, misses, failures), (np.inf, 1., 1, 1))
        estimate[2, 1] = -2
        self.assertEqual(lab.score(estimate, target), (np.inf, np.inf, 2, 2))

    def test_local_probe_without_profiles(self):
        # Independent synthetic sensors and targets exercise the no-comparator route.
        camera = lab.normalize(np.column_stack([lab.sp.gauss(w, 45) for w in (600, 540, 450)]))
        film = lab.normalize(np.column_stack([lab.sp.gauss(w, 30) for w in (630, 550, 430)]))
        train, test = lab.patches()
        bank, lights = lab.lamps()
        predictions, expected = lab.evaluate(camera, film, train, test, bank, lights, camera)
        self.assertEqual(set(predictions), {"mesh", "linear", "direct", "assisted"})
        self.assertEqual(expected.shape, (1386, 3))
        np.testing.assert_allclose(expected[:99], (test * lights[0]) @ film)
        self.assertEqual(lab.score(predictions["direct"], expected)[3], 0)
        np.testing.assert_allclose(lab.shifted(camera, 0), camera)
        np.testing.assert_allclose(lab.sp._cie()[1] @ lab.shifted(camera, -5), 1)

    def test_chart_axis_and_hash_guard(self):
        # A straight segment and a curved parameterization of the same diagonal.
        x, y = e100_chart.X250, e100_chart.Y_PLUS_2
        dx, dy = e100_chart.X750 - x, e100_chart.Y_MINUS_2 - y
        a = ("m", (x, y))
        b = ("l", (x + dx, y + dy))
        c = ("c", (x + .1 * dx, y + .1 * dy), (x + .4 * dx, y + .4 * dy), b[1])
        for path in ((a, b), (a, c)):
            self.assertEqual(e100_chart.sensitivity(path, 240), 0)
            self.assertAlmostEqual(e100_chart.sensitivity(path, 500), 1.)
            self.assertAlmostEqual(e100_chart.sensitivity(path, 625), .1)
        with tempfile.TemporaryDirectory() as folder, patch.object(lab, "LOCAL", Path(folder)):
            (lab.LOCAL / "e100.csv").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Unexpected research data"):
                lab.curves("e100")
