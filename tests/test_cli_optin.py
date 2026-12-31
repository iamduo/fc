"""CLI tests for opt-in Medium/Large Format, Optical Lab, Display Output, Drum Scan, Enlarger Burn, and B&W Sheet flags."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import numpy as np
from PIL import Image


class OptInCLITests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.src = self.root / "chart.png"
        arr = np.zeros((48, 64, 3), dtype=np.uint8)
        arr[:16, :, :] = [45, 95, 210]   # blue sky
        arr[16:32, :, :] = [195, 65, 55] # brick red
        arr[32:, :, :] = [118, 118, 118] # mid-gray
        Image.fromarray(arr).save(self.src)

    def tearDown(self):
        self.tmp.cleanup()

    def _run(self, *args):
        return subprocess.run(
            [sys.executable, "-m", "filmcomputer", *map(str, args)],
            check=True, capture_output=True, text=True,
        )

    def test_bw_split_grade_wratten_and_replay(self):
        out = self.root / "bw.png"
        self._run(
            self.src, out, "--manual", "--plain",
            "--material", "bw", "--bw-stock", "ortho80", "--bw-filter", "W11",
            "--bw-tone", "selenium_fb", "--bw-split-soft", "0.4", "--bw-split-hard", "-0.2",
            "--burn-grad", "0.6", "--burn-grad-y", "0.4", "--burn-grad-feather", "0.2",
        )
        sidecar = Path(str(out) + ".film.json")
        data = json.loads(sidecar.read_text())
        s = data["settings"]
        self.assertEqual(s["material"], "bw")
        self.assertEqual(s["bw_stock"], "ortho80")
        self.assertEqual(s["bw_filter"], "W11")
        self.assertEqual(s["bw_tone"], "selenium_fb")
        self.assertEqual(s["bw_split_soft"], 0.4)
        self.assertEqual(s["bw_split_hard"], -0.2)
        self.assertAlmostEqual(s["enlarger_burn"]["grad_ev"], 0.6)

        replayed = self.root / "bw_replay.png"
        self._run(self.src, replayed, "--replay", sidecar)
        self.assertEqual(out.read_bytes(), replayed.read_bytes())

    def test_drum_scan_optical_lab_display_p3_and_replay(self):
        out = self.root / "neg_p3.png"
        self._run(
            self.src, out, "--manual", "--plain",
            "--material", "negative", "--negative-stock", "portra400",
            "--paper", "drum_scan", "--output-space", "display_p3",
            "--chemical-acutance", "--lens-glass", "subtle",
            "--dev-process", "pull_1", "--scene-light", "tungsten",
            "--burn-rad", "-0.5", "--burn-rad-radius", "0.35", "--burn-rad-invert",
        )
        sidecar = Path(str(out) + ".film.json")
        data = json.loads(sidecar.read_text())
        s = data["settings"]
        self.assertEqual(s["paper"], "drum_scan")
        self.assertEqual(s["output_space"], "display_p3")
        self.assertTrue(s["chemical_acutance"])
        self.assertEqual(s["lens_glass"], "subtle")
        self.assertEqual(s["dev_process"], "pull_1")
        self.assertEqual(s["scene_light"], "tungsten")
        self.assertTrue(s["enlarger_burn"]["rad_invert"])

        replayed = self.root / "neg_p3_replay.png"
        self._run(self.src, replayed, "--replay", sidecar)
        self.assertEqual(out.read_bytes(), replayed.read_bytes())

    def test_edr_lightbox_slide_cli_round_trip(self):
        out = self.root / "slide_edr.png"
        self._run(
            self.src, out, "--manual", "--plain",
            "--material", "reversal", "--slide-stock", "ektachrome100",
            "--slide-view", "lightbox", "--output-space", "edr_2_5",
        )
        sidecar = Path(str(out) + ".film.json")
        data = json.loads(sidecar.read_text())
        self.assertEqual(data["settings"]["output_space"], "edr_2_5")
        replayed = self.root / "slide_edr_replay.png"
        self._run(self.src, replayed, "--replay", sidecar)
        self.assertEqual(out.read_bytes(), replayed.read_bytes())


if __name__ == "__main__":
    unittest.main()
