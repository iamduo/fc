"""Private RAWs are unnecessary for sensor decoding checks."""
import unittest

import numpy as np

from research.camera_raw import _blocks, _metadata


class CameraRawChecks(unittest.TestCase):
    def test_cfa_and_channel_levels(self):
        black = np.array([10, 20, 30, 40])
        white = black + [100, 200, 300, 400]
        sites = black + [10, 40, 90, 240]
        for cfa in (np.array([[0, 1], [3, 2]]), np.array([[2, 3], [1, 0]])):
            mosaic = np.tile(sites[cfa], (4, 5))
            rgb, clipped, floor = _blocks(mosaic, cfa, "RGBG", black, white, 4)
            self.assertEqual(rgb.shape, (2, 2, 3))  # Discard incomplete right edge.
            np.testing.assert_allclose(rgb, np.tile([0.1, 0.4, 0.3], (2, 2, 1)), atol=1e-7)
            self.assertFalse(np.any(clipped | floor))

    def test_flags_precede_averaging_and_black_noise_is_signed(self):
        mosaic = np.full((4, 8), 35, dtype=np.uint16)
        mosaic[1, 2] = 110
        mosaic[1::2, 5::2] = 8
        rgb, clipped, floor = _blocks(mosaic, np.array([[0, 1], [1, 2]]), "RGBG",
                                      [10] * 4, [110] * 4, 4)
        np.testing.assert_array_equal(clipped, [[True, False]])
        np.testing.assert_array_equal(floor, [[False, True]])
        self.assertAlmostEqual(rgb[0, 0, 1], (7 * 0.25 + 1) / 8)
        self.assertAlmostEqual(rgb[0, 1, 2], -0.02)
        with self.assertRaises(ValueError):
            _blocks(mosaic, np.array([[0, 1], [1, 2]]), "RGBG", [10] * 4, [110] * 4, 3)

    def test_calibration_lamp_is_explicit(self):
        identity = (1, 1, 0, 1, 0, 1, 0, 1, 1, 1, 0, 1, 0, 1, 0, 1, 1, 1)
        tags = {271: "Hasselblad", 272: "X2D 100C", 50721: identity,
                50728: (1, 4, 1, 2, 3, 8)}
        camera, neutral, matrices = _metadata(tags)
        self.assertEqual(camera, "x2d")
        self.assertEqual(matrices[0][0], "unknown")
        np.testing.assert_allclose(neutral, [0.5, 1.0, 0.75])
        tags.update({271: "LEICA CAMERA AG", 272: "LEICA Q (Typ 116)",
                     50722: (2, 1) + identity[2:], 50778: 17, 50779: 23})
        camera, _, matrices = _metadata(tags)
        self.assertEqual(camera, "q1")
        self.assertEqual([name for name, _ in matrices], ["D50", "A"])
        np.testing.assert_array_equal(matrices[0][1], np.diag([2, 1, 1]))
        for bad in ({271: "Other"}, {272: "LEICA Q2"}, {50779: 0},
                    {50721: (1, 0) + identity[2:]}, {50728: (1, 1)}):
            with self.assertRaises(ValueError):
                _metadata({**tags, **bad})
