"""R2–R4 invariants. Never require a personal photo or a released stock profile."""
from pathlib import Path
import subprocess
import sys
import unittest
from unittest.mock import patch

import colour
import numpy as np
from scipy.signal import fftconvolve

from research.e100.host import HOST
from filmcomputer.versions import history
from research import e100_spatial as spatial
from research.e100 import camera, charts, checks, detail, film, grain, optics, r3, r4, render, targets
from research.e100 import spectral as spec

LOCAL = charts.PATH.parent
AVAILABLE = all((LOCAL/name).is_file() for name in spec.INPUTS)
MEASURED = AVAILABLE and all((LOCAL/f"{k}.zip").is_file() for k in optics.CALIBRATION)


class IndependentReference(unittest.TestCase):
    def test_register_is_separate_and_complete(self):
        for module in (render, r3, r4):
            item, = [r for r in history()["reversal"] if r["revision"] == module.REVISION]
            self.assertEqual(item["status"], "research_only")
            self.assertIsNone(item["accelerated_sha256"])
            expected = dict(spec.INPUTS)
            if module is not render:
                expected.update({k+".zip": targets.HASHES[k] for k in optics.CALIBRATION})
            self.assertEqual(item["profiles"], expected)
            self.assertTrue(item["uncertainty"])
            self.assertIn("ektachrome100-v3-lightbox", [x["revision"] for x in history()["reversal"]])

    def test_decline_changed_measurements(self):
        with patch.object(Path, "read_bytes", return_value=b"another edition"):
            with self.assertRaises(ValueError):
                spec.checked("westland.csv")
            with self.assertRaises(ValueError):
                targets.verified(optics.CALIBRATION[0])
        with self.assertRaises(ValueError):
            targets.verified("other")

    def test_exposure_axis_and_light(self):
        self.assertEqual(spec.INTEGRATE.shape, (401,))
        self.assertAlmostEqual(spec.INTEGRATE.sum(), 400.)
        np.testing.assert_allclose(film.exposures([.09, .18, .36], ev=1), [.10, .20, .40])
        d50 = spec.lamp("D50")
        np.testing.assert_allclose(spec.light(77*d50), d50)
        np.testing.assert_allclose(spec.observer(d50).sum(0), 1, atol=1.e-12)
        for bad in (np.ones(400), -d50, np.zeros(401), np.full(401, np.nan)):
            with self.assertRaises(ValueError):
                spec.light(bad)
        for value in (3900, 25100):
            with self.assertRaises(ValueError):
                spec.lamp(value)

    def test_as_shot_temperature(self):
        for kelvin in (5000, 5500, 6500):
            xy = colour.temperature.CCT_to_xy_CIE_D(kelvin)
            white = colour.xy_to_XYZ(xy)
            for labels in (("unknown",), ("D50", "A")):
                estimate, difference = camera.daylight(white, [(tag, np.eye(3)) for tag in labels])
                self.assertLess(abs(estimate-kelvin), 10)
                self.assertLess(difference, .001)
        for white in ([-1, 1, 0], [1, 2, 0], [1., 20., 1.]):
            with self.assertRaises(ValueError):
                camera.daylight(white, [("unknown", np.eye(3))])

    def test_fractional_trace_support(self):
        # A constant 1.0 log-sensitivity-zero trace spanning a fraction of two bins.
        def point(nm):
            return (charts.ss.X250+(nm-250)/500*(charts.ss.X750-charts.ss.X250),
                    (charts.ss.Y_PLUS_2 + charts.ss.Y_MINUS_2)/2)
        w = charts.exposure_weights([("m", point(395.25)), ("l", point(396.75))])
        self.assertAlmostEqual(w.sum(), 1.5, places=10)
        self.assertAlmostEqual(w @ spec.NM, 396.*1.5, places=8)
        self.assertTrue(np.all(w >= 0))
        self.assertEqual(np.count_nonzero(w), 3)


@unittest.skipUnless(AVAILABLE, "Prepare independent E100 tables for numerical reference tests")
class R2Checks(unittest.TestCase):
    def test_wavelength_normalization(self):
        rows = np.array([np.zeros(401), np.full(401, .18), np.ones(401)])
        out = spec.expose_spectra(rows, spec.lamp("D55"))
        np.testing.assert_allclose(out, np.tile([0., .18, 1.], (3, 1)).T, atol=1.e-12)
        np.testing.assert_allclose(spec.status_a().sum(0), 1.)
        np.testing.assert_allclose(film.dye_basis().sum(0), spec.table(charts.PATH.name)[:, 7])

    def test_real_exposure_axis_and_omitted_steps(self):
        record = checks.steps()
        self.assertEqual((record["count"], record["omitted"]), (72, 47))
        self.assertLess(record["r2"]["max"], .001)
        self.assertLess(record["interpolated"]["rmse"], .0033)
        self.assertGreater(record["r1_nominal"]["rmse"], .08)
        self.assertLess(record["r1_unshifted"]["rmse"], .0002)

    def test_camera_exposure_homogeneity_and_restored_white(self):
        x = np.array([[.21, .75, .32], [0, 0, 0], [1., 0, 0], [0., .04, .05], [.18]*3])
        for name in ("x2d", "q1"):
            for key in ("D55", "D65", "A", "FL11", "LED-B2"):
                lamp = spec.lamp(key)
                fit = camera.fit(spec.sensor_weights(name), lamp)
                values = fit.predict(x)
                self.assertTrue(np.all(np.isfinite(values) & (values >= 0)))
                np.testing.assert_allclose(fit.predict(3.4*x), 3.4*values, atol=1.e-12)
                np.testing.assert_allclose(values[-1], .18*(lamp @ spec.film_weights()), atol=1.e-12)
                np.testing.assert_array_equal(values[1], 0.)
        with self.assertRaises(ValueError):
            render.exposure_function(None, spec.lamp("D65"))

    def test_screen_equivalence(self):
        from filmcomputer.material import _gamut
        x = np.random.default_rng(24).normal(.4, .6, (10000, 3))
        np.testing.assert_allclose(render.screen(x), _gamut(x), atol=1.e-14)

    def test_spread_is_nonnegative_conserves_light_and_orientation(self):
        for width in (11664, 6016):
            pitch = spatial.pitch_um(width)
            kernels = detail.kernels(pitch)
            for k in kernels:
                self.assertGreaterEqual(k.min(), 0)
                self.assertAlmostEqual(k.sum(), 1.)
                np.testing.assert_array_equal(k, np.rot90(k))
            score = checks.frequency(kernels, pitch)
            self.assertLess(max(score["rmse_by_layer"]), .011)
            self.assertLess(score["max_rotation_change"], .005 if width == 6016 else .0004)
            dc = np.full((45, 19, 3), .18, np.float32)
            np.testing.assert_allclose(detail.spread(dc, pitch), dc, atol=1.e-7)

    def test_relight_r2(self):
        x = np.random.default_rng(3).random((64, 90, 3), dtype=np.float32)
        master = np.empty(x.shape, dtype=np.float64)
        expected = render.render(x, camera="x2d", master=master)
        np.testing.assert_array_equal(expected, render.relight(master))
        np.testing.assert_array_equal(render.render(x, camera="x2d", view="lab_scan"),
                                      render.relight(master, view="lab_scan"))


@unittest.skipUnless(MEASURED, "Prepare the three K3 calibration batches")
class R3Checks(unittest.TestCase):
    def test_fingerprints(self):
        for module in (render, r3, r4):
            record, = [i for i in history()["reversal"] if i["revision"] == module.REVISION]
            identity = module.identity()
            self.assertEqual(identity["renderer_sha256"], HOST[record["reference_sha256"]])
            self.assertEqual(identity["profiles"], record["profiles"])

    def test_without_released_code_or_evaluation_inputs(self):
        subprocess.run([sys.executable, "-c", """
import os, sys
for name in ("FC_DATA", "FC_LAB"):
    os.environ.pop(name, None)
def guard(event, args):
    if event in ("open", "import"):
        name = str(args[0]).lower()
        if any(part in name for part in ("spektrafilm", "kodak_ektachrome_100.json",
            "filmcomputer.material", "filmcomputer/material.", "filmcomputer.darkroom", "e100_independent.",
            "cornell-", "sfu.gz", "soil.xlsx", "water.zip", "hlc.zip", "skin.txt", "sky.chunk",
            "e190304.zip", "e190811.zip", "e200408.zip", "e210526.zip", "e211127.zip",
            "e220910.zip", "cie_skin", "cieskin.csv", "daylights.csv", "japan.csv")):
            raise AssertionError(name)
sys.addaudithook(guard)
from research.e100 import r3, r4, render
import numpy as np
for module in (render, r3, r4):
    module.identity()
    for name in (None, "x2d", "q1"):
        module.render(np.full((13, 17, 3), .18), full_width=6016, camera=name)
    if module is r4:
        module.render(np.full((13, 17, 3), .18), full_width=6016, camera="q1", kelvin=6400)
"""], check=True)

    def test_measure_and_develop(self):
        model = optics.slide()
        self.assertTrue(np.all(model.basis >= 0) and np.all(model.fixed >= 0))
        self.assertTrue(np.all(np.diff(model.amounts, axis=0) <= 0))
        steps = spec.table("e100_status_a.csv")
        np.testing.assert_allclose(model.measure(model.amounts), steps[:, 1:], atol=.001)
        rgb = model.view(np.array([[0., 0., 0.], [.1, .1, .1], [80., 80., 80.]]))
        self.assertTrue(np.all(np.diff(rgb, axis=0) > 0))
        np.testing.assert_allclose(model.view([100.]*3, view="lab_scan"), 1., atol=1.e-12)
        with self.assertRaises(ValueError):
            model.develop([-1., .1, .1])

    def test_replay_and_matched_crop(self):
        x = np.random.default_rng(10).random((169, 205, 3), dtype=np.float32)
        for cam, edge in (("q1", 6016), ("x2d", 11664)):
            margin = r3.margin(edge)
            for module in (render, r3, r4):
                rgb = module.render(x, full_width=edge, camera=cam)
                top, left = 62-margin, 75-margin
                crop = module.render(x[top:105+margin, left:136+margin], full_width=edge,
                                     origin=(top, left), camera=cam)
                np.testing.assert_allclose(crop[margin:-margin, margin:-margin], rgb[62:105, 75:136],
                                           rtol=0., atol=1.e-7)

    def test_grain_through_visual_aperture(self):
        for width in (11664, 6016):
            pitch = spatial.pitch_um(width)
            edge = 512
            fields = grain.fields((edge, edge), pitch).reshape(-1, 3)
            for model in (grain, r3):
                a = model.neutral_amounts(1.)
                samples = np.concatenate([model.transmit(np.broadcast_to(a, z.shape), pitch, z) @ grain.visual()
                                          for z in np.array_split(fields, 64)])
                measured = fftconvolve(samples.reshape(edge, edge), spatial._aperture(pitch), mode="valid")
                self.assertAlmostEqual(float(measured.mean()), .1, delta=.0005)
                self.assertAlmostEqual(float(1000*np.log10(measured).std()), 8., delta=.35)

    def test_separate_lamp_and_bracket(self):
        image = np.random.default_rng(312).random((125, 171, 3), dtype=np.float32)
        master = np.empty(image.shape, float)
        latent = np.empty_like(image)
        first = r3.render(image, master=master, latent=latent, camera="q1")
        untouched = master.copy()
        self.assertTrue(np.array_equal(first, r3.replay(master)))
        self.assertTrue(np.array_equal(first, r3.replay(latent, from_layers=True)))
        with self.assertRaises(ValueError):
            r3.replay(master, ev=1.)
        for view in ("lab_scan", "lightbox"):
            lamp = spec.lamp("A")
            again = r3.replay(master, backlight=lamp, view=view)
            self.assertFalse(np.allclose(first, again))
            np.testing.assert_array_equal(again, r3.render(image, camera="q1", backlight=lamp, view=view))
        np.testing.assert_array_equal(master, untouched)
        plus = r3.replay(latent, from_layers=True, ev=.5)
        np.testing.assert_array_equal(plus, r3.render(image, camera="q1", ev=.5))
        self.assertGreater(float(plus.mean()), float(first.mean()))
