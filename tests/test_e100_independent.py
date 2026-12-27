"""Consistency checks for the research transparency. No photo or released profile needed."""
import io
import subprocess
import sys
import unittest
from unittest.mock import patch

import numpy as np

from research.e100.host import HOST
from filmcomputer.versions import history
from research import e100_independent as e100


class E100Registration(unittest.TestCase):
    def test_separate_revision(self):
        record, = [row for row in history()["reversal"] if row["revision"] == e100.REVISION]
        self.assertEqual(record["status"], "research_only")
        self.assertEqual(record["profiles"], e100.PROFILES)
        self.assertIsNone(record["accelerated_sha256"])

    def test_reject_changed_calibration(self):
        with patch("pathlib.Path.read_bytes", return_value=b"other edition"):
            with self.assertRaisesRegex(ValueError, "Unexpected independent input"):
                e100.data("e100.csv")


@unittest.skipUnless(all((e100.camera_lab.LOCAL / f).is_file() for f in e100.PROFILES),
                     "Prepare the pinned local camera and film data first")
class E100Transparency(unittest.TestCase):
    def test_without_spektrafilm(self):
        # Start with empty module and renderer caches. Deny both code and profile access.
        subprocess.run([sys.executable, "-c", """
import os, sys
for key in ("FC_LAB", "FC_DATA"):
    os.environ.pop(key, None)
def guard(event, args):
    if event in ("open", "import"):
        name = str(args[0]).lower()
        if "spektrafilm" in name or "kodak_ektachrome_100.json" in name:
            raise AssertionError(name)
sys.addaudithook(guard)
import numpy as np
from research.e100_independent import identity, render
identity()
for camera in (None, "x2d", "q1"):
    render(np.full((24, 32, 3), .18), full_width=6000, camera=camera)
"""], check=True)

    def test_renderer_identity(self):
        model = e100.identity()
        row, = [r for r in history()["reversal"] if r["revision"] == model["revision"]]
        self.assertEqual(model["renderer_sha256"], HOST[row["reference_sha256"]])

    def test_develop_status_a(self):
        s = e100.slide()
        steps = np.loadtxt(io.BytesIO(e100.data("e100_status_a.csv")), delimiter=",", skiprows=1)
        estimated = s.develop(np.repeat(steps[:, :1], 3, axis=1))
        self.assertTrue(np.all(np.diff(estimated, axis=0) <= 0))
        readings = -np.log10(s.transmit(estimated, e100.status_weights()))
        np.testing.assert_allclose(readings, steps[:, 1:], atol=.002)

    def test_gray_and_slide_base(self):
        rgb = np.array([[[v] * 3 for v in (0., .09, .18, .36, 100.)]])
        for camera in (None, "x2d", "q1"):
            kwargs = dict(camera=camera, grain=0, diffusion=0)
            scan = e100.render(rgb, view="lab_scan", **kwargs)
            box = e100.render(rgb, view="lightbox", **kwargs)
            self.assertTrue(np.all(np.diff(box, axis=1) > 0))
            np.testing.assert_allclose(scan[0, 2], .18, atol=1e-6)
            np.testing.assert_allclose(scan[0, -1], 1., atol=1e-6)
            np.testing.assert_allclose(box[0, 2], [.12408, .12577, .13188], atol=1e-5)
            np.testing.assert_allclose(e100.render(rgb, ev=1., **kwargs)[0, 1], box[0, 2], atol=1e-6)

    def test_camera_limits_and_exposure_scale(self):
        sample = np.vstack([np.zeros(3), np.eye(3), [.2, .1, .08]])
        for camera in ("x2d", "q1"):
            values = e100.expose(sample, camera)
            np.testing.assert_array_equal(values[0], 0.)
            self.assertTrue(np.isfinite(values).all())
            self.assertTrue(np.all(values[1:] > 0))
            np.testing.assert_allclose(e100.expose(sample[-1:] * 3., camera), values[-1:] * 3.)
        with self.assertRaises(ValueError):
            e100.expose(sample, "other")

    def test_padded_native_inspection(self):
        source = np.random.default_rng(10).random((118, 141, 3), dtype=np.float32)
        for camera, width in (("q1", 6016), ("x2d", 11664)):
            m = e100.margin(width, 36)
            full = e100.render(source, camera=camera, full_width=width)
            tile = e100.render(source[30-m:80+m, 33-m:102+m], camera=camera, full_width=width,
                               origin=(30-m, 33-m))
            np.testing.assert_allclose(tile[m:-m, m:-m], full[30:80, 33:102], atol=2e-7)
