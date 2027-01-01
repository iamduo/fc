"""Sensor-level tests for the shared C++ RAW input pass. No camera files required."""
from types import SimpleNamespace
import unittest

import numpy as np

from filmcomputer import bayer_chroma_clean as cleanup


def run(raw, pattern=(0, 1, 3, 2), *, wb=(1., 1., 1.), version=2, **metadata):
    tile = np.array(pattern, dtype=np.uint8).reshape(2, 2)
    sensor = SimpleNamespace(
        num_colors=3, raw_pattern=tile, raw_colors_visible=tile, raw_image_visible=raw,
        white_level=65535, camera_white_level_per_channel=None, black_level_per_channel=[512] * 4,
        camera_whitebalance=wb, daylight_whitebalance=wb, **metadata,
    )
    return cleanup.apply_raw_inplace(sensor, use_daylight=False, version=version)


class RawDenoiseTests(unittest.TestCase):
    def test_noise_level_controls_strength_on_identical_flat_scenes(self):
        # A single tone exercises the fallback when there aren't enough
        # exposure bins to fit separate read and shot noise components.
        noise = np.random.default_rng(22).standard_normal((513, 769))
        ratios = []
        for sigma in (6, 50, 420):
            raw = np.rint(6512 + sigma * noise).astype(np.uint16)
            before = raw.copy()
            self.assertTrue(run(raw))
            ratios.append(raw.std() / before.std())
            self.assertLess(abs(raw.mean() - before.mean()), 1.)
        self.assertGreater(ratios[0], .98)
        self.assertGreater(ratios[0], ratios[1])
        self.assertGreater(ratios[1], ratios[2])
        self.assertLess(ratios[2], .45)

    def test_detail_even_and_odd_steps_and_highlight_protection(self):
        # Multiple stops support a signal-dependent variance fit. Straddle
        # both tile boundaries, with an odd last row and column and row padding.
        rng = np.random.default_rng(4)
        x = np.arange(769)
        level = np.take([256., 640., 1200., 2600., 5600., 11700.], np.minimum(x // 128, 5))
        scene = np.tile(level, (513, 1))
        scene[:190, 128:600] = np.where(x[128:600] < 384, 2000., 8700.)
        scene[320:, 128:600] = 5000 + 1800 * np.sin(2 * np.pi * x[128:600] / 7)
        wb = (2.1, 1., 1.7)
        for pattern in [(0, 1, 3, 2), (2, 1, 3, 0), (3, 0, 2, 1), (1, 2, 0, 3)]:
            with self.subTest(pattern=pattern):
                backing = np.full((513, 800), 5555, np.uint16)
                raw = backing[:, :769]
                tile = np.take([*wb, 1.], pattern).reshape(2, 2)
                gain = np.tile(tile, (257, 385))[:513, :769]
                expected = scene / gain
                values = rng.normal(expected + 512, np.sqrt(expected * 35 + 1200))
                raw[:] = np.clip(np.rint(values), 0, 65535)
                raw[0, ::2] = 64000
                raw[256, 384:390] = 65535
                before = (raw.astype(float) - 512) * gain
                self.assertTrue(run(raw, pattern, wb=wb))
                self.assertTrue(np.all(backing[:, 769:] == 5555))
                self.assertTrue(np.all(raw[0, ::2] == 64000))
                self.assertTrue(np.all(raw[256, 384:390] == 65535))
                after = (raw.astype(float) - 512) * gain
                region = np.s_[214:294, 418:480]
                flat = after[region]
                self.assertLess(flat.std(), .5 * before[region].std())
                for plane in (flat, flat.T):
                    steps = np.abs(np.diff(plane, axis=1))
                    ratio = steps[:, ::2].mean() / steps[:, 1::2].mean()
                    self.assertAlmostEqual(ratio, 1., delta=.12)
                contrast = after[20:172, 384:386].mean() - after[20:172, 382:384].mean()
                self.assertAlmostEqual(contrast / 6700, 1., delta=.07)
                stripe = np.s_[365:471, 164:564]
                wave = scene[stripe] - 5000
                transfer = np.sum(after[stripe] * wave) / np.sum(before[stripe] * wave)
                self.assertAlmostEqual(transfer, 1., delta=.1)

    def test_translation_across_tile_boundaries_and_strip_overlap(self):
        # A multiple of the variance sampler's step keeps the estimates
        # identical. More than eight tiles also exercises worker reuse.
        raw = np.random.default_rng(444).normal(6512, 333, (528, 3504)).round().astype(np.uint16)
        shifted = np.roll(raw, (24, 24), axis=(0, 1))
        self.assertTrue(run(raw))
        self.assertTrue(run(shifted))
        interior = np.s_[80:-56, 80:-56]
        np.testing.assert_array_equal(shifted[interior], np.roll(raw, (24, 24), axis=(0, 1))[interior])

    def test_full_cfa_period_and_sensor_margins(self):
        raw = np.random.default_rng(12).normal(6512, 300, (128, 132)).round().astype(np.uint16)
        before = raw.copy()
        pattern = np.tile([[0, 1], [3, 2]], (4, 1))
        sizes = SimpleNamespace(top_margin=3, left_margin=5)

        def color(y, x):
            return pattern[y - sizes.top_margin, x - sizes.left_margin]

        # The first four rows look like Bayer. A later row breaks the period.
        pattern[6, 0] = 2
        self.assertFalse(run(raw, sizes=sizes, raw_color=color))
        np.testing.assert_array_equal(raw, before)
        pattern[6, 0] = 0
        self.assertTrue(run(raw, sizes=sizes, raw_color=color))
        self.assertTrue(run(before))
        np.testing.assert_array_equal(raw, before)

    def test_unmeasurable_or_unsupported_input_is_unchanged(self):
        for version in (1, 2):
            tiny = np.arange(256, dtype=np.uint16).reshape(16, 16)
            before = tiny.copy()
            self.assertFalse(run(tiny, version=version))
            np.testing.assert_array_equal(tiny, before)
        constant = np.full((100, 137), 3072, np.uint16)
        self.assertFalse(run(constant))
        self.assertTrue(np.all(constant == 3072))
        raw = np.random.default_rng(33).integers(2000, 5000, (120, 144), dtype=np.uint16)
        before = raw.copy()
        self.assertFalse(run(raw, (0, 2, 1, 3)))
        self.assertFalse(run(raw, wb=(1, 0, 1)))
        np.testing.assert_array_equal(raw, before)
