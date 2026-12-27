"""Check the E100 graph reader independently of RAW files and stock profiles."""
import io
import tempfile
import unittest
from importlib.util import find_spec
from pathlib import Path

import numpy as np

from research import e100_density_chart as chart


class E100DensityChecks(unittest.TestCase):
    def test_sampling_and_endpoints(self):
        # x(t)=t³ and y(t)=1−t. At x=1/8 the ordinate should be halfway.
        curve = [("m", (0, 1)), ("c", (0, 2/3), (0, 1/3), (1, 0))]
        self.assertAlmostEqual(chart.ordinate(curve, 1/8), .5)
        self.assertEqual(chart.ordinate(curve, -1), 1.)
        self.assertEqual(chart.ordinate(curve, 2), 0.)

    def test_status_axis_and_common_knots(self):
        start = ("m", (chart.X_MINUS3, chart.Y4))
        end = ("l", (chart.X_PLUS1, chart.Y0))
        middle = ("l", ((chart.X_MINUS3 + chart.X_PLUS1) / 2, (chart.Y0 + chart.Y4) / 2))
        straight = [start, end]
        rows = list(chart.status_a([straight, [start, middle, end], straight]))
        np.testing.assert_allclose(rows, [[-3, 4, 4, 4], [-1, 2, 2, 2], [1, 0, 0, 0]])

    def test_dye_axis_and_unplotted_tails(self):
        line = [("m", (chart.X400, chart.DYE_ZERO)), ("l", (chart.X700, chart.Y14))]
        rows = np.array(list(chart.spectral_dyes([line] * 4)))
        np.testing.assert_array_equal(rows[:, 0], np.arange(380, 781, 5))
        np.testing.assert_allclose(rows[:5, 1:], 0)
        np.testing.assert_allclose(rows[34, 1:], .7)
        np.testing.assert_allclose(rows[64:, 1:], 1.4)

    def test_reject_another_edition(self):
        with tempfile.TemporaryDirectory() as tmp:
            pdf = Path(tmp) / "different.pdf"
            pdf.write_bytes(b"Different graph geometry")
            with self.assertRaisesRegex(ValueError, "E-4000"):
                chart.tables(pdf)

    @unittest.skipUnless(find_spec("pdfplumber") and (chart.LOCAL / "E4000.pdf").is_file(),
                         "Local Kodak sheet and pdfplumber required")
    def test_pinned_graphs(self):
        tables = chart.tables(chart.LOCAL / "E4000.pdf")
        def load(name):
            return np.loadtxt(io.BytesIO(tables[name]), delimiter=",", skiprows=1)
        status = load("e100_status_a.csv")
        self.assertEqual(status.shape, (72, 4))
        self.assertTrue(np.all(np.diff(status[:, 0]) > 0))
        self.assertTrue(np.all(np.diff(status[:, 1:], axis=0) <= 0))
        np.testing.assert_allclose(status[0, 1:], [3.241, 3.601, 3.757], atol=.001)
        np.testing.assert_allclose(status[-1, 1:], [.151, .157, .146], atol=.001)
        dyes = load("e100_dyes.csv")
        self.assertEqual(dyes.shape, (81, 5))
        np.testing.assert_array_equal(dyes[np.argmax(dyes[:, 1:4], axis=0), 0], [660, 550, 445])
        # Preserve the small offset between the drawn composite and summed dye traces.
        error = dyes[4:65, 1:4].sum(axis=1) - dyes[4:65, 4]
        self.assertAlmostEqual(np.sqrt(np.mean(error**2)), .012748, places=6)
        self.assertLess(np.max(abs(error)), .015)
