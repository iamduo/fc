import json
from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image

from filmcomputer import halation, stocks
from filmcomputer.types import STOCKS
from native import inside_film as guide


class InsideFilmTests(unittest.TestCase):
    def test_examples(self):
        scene = guide.target()
        a, b = [scene[50+y, 720+x] for x, y in guide.PROBES]
        np.testing.assert_array_equal(a, b)
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            guide.build(folder)
            for key in STOCKS - {"neutral"}:
                code = "ektachrome100" if key == "reversal" else key
                with self.subTest(stock=key):
                    data = json.loads((folder / f"{code}.json").read_text())
                    direct = np.asarray(data["sensitivity"])
                    self.assertEqual(direct.shape, (3, 81))
                    np.testing.assert_allclose(direct.max(axis=1), 1)
                    self.assertEqual(data["spectralReturn"], halation.has_spectral(key))
                    if halation.has_spectral(key):
                        weight = sum(halation.spectral_weights(key)).T
                    else:
                        weight = np.asarray(stocks.optic(key).return_fraction)[:, None]
                    np.testing.assert_allclose(data["bounce"], direct * weight)
                    self.assertEqual(data["plain"][0], data["plain"][1])
                    self.assertGreater(data["halation"][0][0], data["halation"][1][0])
                    for effect in guide.EXAMPLES:
                        with Image.open(folder / f"{code}-{effect}.png") as image:
                            if effect in ("plain", "halation"):
                                samples = [list(image.getpixel((int(x*image.width), int(y*image.height))))
                                           for x, y in data["points"]]
                                self.assertEqual(samples, data[effect])
                            if effect == "plain":
                                plain = np.array(image)
                            else:
                                self.assertFalse(np.array_equal(image, plain))
