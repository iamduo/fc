"""Synthetic cross-checks for the R3 slide exchange and local proof desk."""
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image
import tifffile

from filmcomputer import photo
from research.e100 import gallery, grain, optics, portable, prepare, r3, spectral as spec

READY = all((prepare.ROOT/name).is_file() for name in spec.INPUTS) and all(
    (prepare.ROOT/(key+".zip")).is_file() for key in optics.CALIBRATION)
OPTIONS = dict(diffusion=1., grain=1., halation=0., gate_mm=8., ev=0., seed=137)


def decode(data, view):
    line, body = data.getvalue().split(b"\n", 1)
    meta = json.loads(line)
    assert meta["model"] == "fc/slide-1" and meta["id"] == "E100-independent"
    assert meta["revision"] == 3 and meta["settings"]["seed"] == 137
    assert len(line) <= 65536 and len(meta["base"]) == 81
    q = np.frombuffer(body, dtype="<f4").reshape(meta["height"], meta["width"], 3)
    assert (q >= 0).all() and (q <= 16).all()
    # The fixed absorption is already included in each set of view weights.
    return 10.**(-q @ meta["dye"]) @ meta["views"][view]


class Exchange(unittest.TestCase):
    def test_area_preserves_constant_and_sum(self):
        w = portable.area(7, 3).toarray()
        np.testing.assert_allclose(w[0], np.array([3, 3, 1, 0, 0, 0, 0])/7)
        np.testing.assert_allclose(w.sum(1), 1.)
        np.testing.assert_allclose(w.sum(0), 3/7)

    @unittest.skipUnless(READY, "Local E100 calibration")
    def test_full_and_reduced_views(self):
        # Every other pair is bright and dark to detect averaging in density.
        master = optics.slide().develop(np.random.default_rng(1).uniform(.04, .48, (2, 1920, 3)))
        master[:, ::2] *= .4
        native, small = io.BytesIO(), io.BytesIO()
        result = portable.encode(master, OPTIONS, native, small)
        self.assertEqual(result["reader_size"], [960, 1])
        self.assertLess(result["native_max_xyz"], 1.e-7)
        pitch = 8000 / 1920
        fields = grain.fields(master.shape, pitch, seed=OPTIONS["seed"])
        t = r3.transmit(master, pitch, fields)
        for view in ("lightbox", "lab_scan"):
            rgb = t @ optics.slide().observer(view)
            reduced = rgb.reshape(2, 960, 2, 3).mean(axis=(0, 2))[None]
            np.testing.assert_allclose(decode(native, view), rgb, atol=1.e-7)
            np.testing.assert_allclose(decode(small, view), reduced, atol=1.e-7)

    @unittest.skipUnless(READY, "Local E100 calibration")
    def test_decline_changed_or_repeated_archives(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)/"slide.json"
            array = path.with_suffix(".npy")
            np.save(array, np.ones((49, 7, 3)))
            settings = dict(**OPTIONS, **r3.identity(), width=7, height=49,
                            backlight={"source": "D50"}, master_sha256=photo.sha256(array))
            for change in (dict(width=8), dict(backlight={"source": "D65"}), dict(seed=-1),
                           dict(renderer_sha256="x"), dict(master_sha256="different")):
                path.write_text(json.dumps(settings | change))
                with self.assertRaises(ValueError):
                    portable.export(path)
                self.assertFalse(path.with_suffix(".fcslide").exists())
            path.write_text(json.dumps(settings))
            result = portable.export(path)
            self.assertEqual(result["slide.fcslide"], photo.sha256(path.with_suffix(".fcslide")))
            with self.assertRaises(FileExistsError):
                portable.export(path)

    def test_conflicting_measurements_are_preserved(self):
        content = b"reference"
        digest = hashlib.sha256(content).hexdigest()
        with tempfile.TemporaryDirectory() as folder, patch.object(prepare, "ROOT", Path(folder)):
            with self.assertRaises(ValueError):
                prepare.keep("table", digest, b"edited")
            prepare.keep("table", digest, content)
            prepare.keep("table", digest, content)
            output = Path(folder)/"table"
            output.write_bytes(b"mine")
            with self.assertRaises(ValueError):
                prepare.keep("table", digest, content)
            self.assertEqual(output.read_bytes(), b"mine")

    def test_proof_tiles_exact_edges_and_tampering(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            a = np.arange(2*769*3, dtype=np.uint16).reshape(2, 769, 3)*71
            a[1, -1] = [0, 128, 65535]
            tifffile.imwrite(root/"image.tif", a, photometric="rgb")
            gallery.native_tiles(root/"image", root, (769, 2))
            with Image.open(root/"1-0.png") as edge:
                np.testing.assert_array_equal(np.asarray(edge), np.rint(a[:, -1:] / 257.))
            Image.new("RGB", (1, 2)).save(root/"1-0.png")
            with self.assertRaises(ValueError):
                gallery.native_tiles(root/"image", root, (769, 2))

    def test_proof_requires_a_matched_meter_and_lamp(self):
        proof = dict(**OPTIONS, camera="q1", width=1000, height=700, view="lightbox",
                     anchor_ev=.25, source_sha256="test", gray_h=.1, input_version="test",
                     backlight={"source": "D50"},
                     scene_light={"source": "daylight_estimate"}, revision=r3.REVISION)
        bracket = proof | dict(method="bracket", ev=.5)
        gallery.check("plus", bracket, proof, {})
        gallery.check("matched", bracket | dict(ev=gallery.GRAY_EV), proof, {})
        with self.assertRaisesRegex(ValueError, "matched field ev"):
            gallery.check("matched", bracket, proof, {})
        for difference in (dict(source_sha256="another"), dict(anchor_ev=0.), dict(ev=-.5),
                           dict(scene_light={"source": "D55"}), dict(grain=0.),
                           dict(backlight={"source": "D65"}), dict(input_version="old")):
            with self.assertRaises(ValueError):
                gallery.check("plus", bracket | difference, proof, {})
