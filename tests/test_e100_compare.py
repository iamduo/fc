"""Synthetic local proof checks. No camera files or external profiles required."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

import numpy as np
from PIL import Image
import tifffile

from research import e100_compare as desk


class MatchedProofs(unittest.TestCase):
    def test_meter_and_model_must_match(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            fields = dict.fromkeys(desk.MATCH, 1)
            fields.update(camera="q1", width=3000, height=2000)
            for i, method in enumerate(desk.METHODS):
                fields.update(method=method, renderer_sha256="experiment" if i else "released")
                path = root / f"q1-{method}.json"
                path.write_text(json.dumps(fields))
            _, shape = desk.inputs(root, "q1")
            self.assertEqual(shape, (2000, 3000))
            for change in (dict(anchor_ev=0), dict(renderer_sha256="different")):
                path.write_text(json.dumps({**fields, **change}))
                with self.assertRaises(ValueError):
                    desk.inputs(root, "q1")

    def test_detail_is_native_srgb(self):
        with TemporaryDirectory() as tmp:
            base = Path(tmp) / "proof"
            raster = np.zeros((910, 1210, 3), np.uint16)
            raster[10, 10] = 65535, 257, 32768
            tifffile.imwrite(base.with_suffix(".tif"), raster, photometric="rgb")
            desk.detail(base, raster.shape[:2], (1., 1.))
            with Image.open(str(base) + "-detail.png") as proof:
                self.assertEqual(proof.size, (1200, 900))
                self.assertEqual(proof.getpixel((0, 0)), (255, 1, 128))
                self.assertEqual(proof.getpixel((1, 0)), (0, 0, 0))
