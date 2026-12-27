"""Daylight-conditioned exposure, invariance and independent stress tests."""
from importlib.util import find_spec
import json
from pathlib import Path
import tempfile
import unittest

import numpy as np

from filmcomputer import photo
from research.e100 import field, field_data, optics, r3, r4, skylight, spectral as spec

DATA = field_data.prepare.ROOT
BASE = all((DATA/name).is_file() for name in spec.INPUTS)
MEASURED = BASE and all((DATA/f"{k}.zip").is_file() for k in optics.CALIBRATION)
EXTERNAL = MEASURED and all((DATA/name).is_file() for name in field_data.DATA)


@unittest.skipUnless(BASE, "Prepare the E100 charts and camera tables")
class Daylight(unittest.TestCase):
    def test_camera_scale_no_shift_to_warm_light_or_black(self):
        raw = np.array([[.5, .4, .25], [.15, .15, .15], [0, 0, 0], [.1, 0, .6], [.1, .2, .3]])
        for name in ("q1", "x2d"):
            sensor = spec.sensor_weights(name)
            for kelvin in (4000, 5500, 6500, 18000, 24000, 24500, 24999, 25000):
                model = skylight.fit(sensor, kelvin)
                estimate = model.predict(raw)
                np.testing.assert_allclose(model.predict(3.1*raw), 3.1*estimate, atol=1.e-13)
                np.testing.assert_allclose(estimate[:4], model.material.predict(raw)[:4], atol=1.e-13)
                self.assertTrue(np.all(np.isfinite(estimate) & (estimate >= 0)))
                self.assertTrue(np.all(np.diff(model.locus[:, 0]) > 0))
                if kelvin == 25000:
                    np.testing.assert_array_equal(estimate, model.material.predict(raw))
            for bad in (0, 3999, 25001, np.nan):
                with self.assertRaises(ValueError):
                    skylight.fit(sensor, bad)

    def test_exact_at_daylight_knots_in_log_exposure(self):
        for key in ("x2d", "q1"):
            sensor = spec.sensor_weights(key)
            model = skylight.calibrated(key, 5500)
            temperatures = 1.e6 / np.linspace(1.e6/5500, 40., 33)
            lights = np.stack([spec.lamp(float(k)) for k in temperatures])
            raw = lights @ sensor / (lights[0] @ sensor)
            response = lights @ spec.film_weights()
            old = model.material.predict(raw)
            # The two equally likely hypotheses receive equal weight in stops.
            np.testing.assert_allclose(model.predict(raw), np.sqrt(response * old), atol=1.e-12)
            self.assertGreater(abs(np.log2(old/response)).max(), .15)

    @unittest.skipUnless(MEASURED, "K3 calibration references")
    def test_same_raw_can_have_different_layer_exposures(self):
        for key in ("q1", "x2d"):
            proof = field.metamers(spec.sensor_weights(key))
            self.assertLess(proof["raw_distance"], 1.e-12)
            self.assertGreater(proof["film_difference_ev"][2], 1.)

    def test_directional_response(self):
        for key in ("q1", "x2d"):
            result = field.slopes(spec.sensor_weights(key))
            self.assertEqual(result["temperatures"], 55)
            self.assertGreater(result["minimum_chroma_determinant"], .30)
            self.assertGreater(result["minimum_same_channel_slope"], .10)

    @unittest.skipUnless(MEASURED, "K3 calibration references")
    def test_same_optics_and_replay(self):
        image = np.random.default_rng(9).uniform(.015, .4, size=(37, 51, 3)).astype(np.float32)
        for view in ("lightbox", "lab_scan"):
            np.testing.assert_array_equal(r4.render(image, view=view), r3.render(image, view=view))
        master = np.empty(image.shape, float)
        latent = np.empty_like(image)
        for cam in ("x2d", "q1"):
            box = r4.render(image, camera=cam, kelvin=5700, master=master, latent=latent)
            np.testing.assert_array_equal(box, r3.replay(master))
            np.testing.assert_array_equal(box, r3.replay(latent, from_layers=True))
            np.testing.assert_array_equal(
                r4.render(image, camera=cam, kelvin=5700, ev=-.5),
                r3.replay(latent, from_layers=True, ev=-.5))
        with self.assertRaises(ValueError):
            r4.render(image, kelvin=5700)
        with self.assertRaises(ValueError):
            r4.render(image, camera="q1", master=latent)

    @unittest.skipUnless(MEASURED, "K3 calibration references")
    def test_archive_mismatch(self):
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            master = folder/"source.npy"
            np.save(master, np.ones((2, 3, 3)))
            record = master.with_suffix(".json")
            options = dict(method="camera", master_sha256=photo.sha256(master), height=2, width=3)
            record.write_text(json.dumps(options | r3.identity()))
            with self.assertRaisesRegex(ValueError, "R4"):
                r4.replay(record, folder)
            record.write_text(json.dumps(options | r4.identity()))
            with self.assertRaisesRegex(ValueError, "archive"):
                r4.replay(record, folder, bracket=.5)
            np.save(master, np.zeros((2, 3, 3)))
            with self.assertRaisesRegex(ValueError, "archive"):
                r4.replay(record, folder)


@unittest.skipUnless(EXTERNAL, "Optional public field measurements")
class FieldInputs(unittest.TestCase):
    def test_independent_sky_sessions(self):
        values = field_data.cornell()
        self.assertEqual(values.shape, (20, 81, 401))
        for cam in ("q1", "x2d"):
            result = field.sky_sessions(spec.sensor_weights(cam), values)
            for light, _ in field.STANDARDS:
                scores = result[light]
                self.assertEqual(scores["sessions_won"], 20)
                self.assertLess(scores["r4"]["rmse"], .65*scores["r3"]["rmse"])
                self.assertLess(scores["r4"]["median_de"], scores["r3"]["median_de"])
            scores = result["mean_sky_neutral"]
            self.assertLess(scores["r4"]["rmse"], scores["r3"]["rmse"])

    @unittest.skipUnless(find_spec("openpyxl"), "Soil spectra require the research workbook reader")
    def test_surface_controls(self):
        self.assertEqual({k: len(v) for k, v in field_data.surfaces().items()},
                         {"sfu": 1326, "soil_chart": 443})

    def test_water_controls(self):
        for label, lights, values in field_data.water():
            for cam in ("x2d", "q1"):
                scores = field.aquatic(spec.sensor_weights(cam), lights, values)
                if label == "Lsky":
                    self.assertLess(scores["r4"]["rmse"], .65*scores["r3"]["rmse"])
                else:
                    self.assertLess(abs(scores["r4"]["rmse"] - scores["r3"]["rmse"]), .001)
