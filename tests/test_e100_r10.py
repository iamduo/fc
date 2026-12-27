"""R10 isolation, exposure, optics, grain and matched proof invariants."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless
from unittest.mock import patch

import numpy as np

from research.e100.host import HOST
from filmcomputer import material, photo, spectra, versions
from filmcomputer.darkroom import Darkroom, Finish, Settings
from research.e100 import emulsion, optics, prepare, r6, r7, r8, r9, r10, r10a, r10b
from research.e100 import r10_check, r10_gallery, r10_grain, r10_light, render, spectral as spec, targets

ROOT = prepare.ROOT
READY = all((ROOT / name).exists() for name in spec.INPUTS) and emulsion.TREND.exists()
HISTORY = all((ROOT / (k + ".zip")).exists() for k in optics.CALIBRATION)


class WhiteTests(TestCase):
    def test_daylight_coordinates(self):
        for source in ("D50", "D55", "D65"):
            xyz = spec.lamp(source) @ spec.observer_xyz()
            light = r10a.daylight(xyz, {"unknown": np.eye(3)})
            predicted = np.array(light["spectrum"]) @ spec.observer_xyz()
            np.testing.assert_allclose(predicted, xyz, atol=2.e-13)
            self.assertGreater(min(light["spectrum"]), 0.)
        with self.assertRaises(ValueError):
            r10a.daylight(np.array([0., 1., 1.]), {"unknown": np.eye(3)})
        with self.assertRaises(ValueError):
            r10a.daylight([1.8, .4, .05], {"unknown": np.eye(3)})

    def test_no_white_assumed_for_rgb(self):
        for model in (r10a, r10b):
            with self.assertRaises(ValueError):
                model.render(np.zeros((3, 5, 4)))
        with self.assertRaises(ValueError):
            r10a.render(np.ones((4, 4, 3)), camera="q1")

    def test_unverified_dataset(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp)/"data.csv"
            path.write_text("placeholder")
            with self.assertRaisesRegex(ValueError, "SKYSPECTRA"):
                r10_light.horizontal(path)

    def test_gray_bands_cover_boundaries(self):
        lab = np.array([[x, 0., 0.] for x in (12., 30., 69., 70., 90.)])
        series = r10_check.gray_errors(lab, lab)
        self.assertEqual([g["count"] for g in series["by_lightness"].values()], [1, 2, 2])
        self.assertEqual(series["delta_e00"]["max"], 0.)
        shifted = r10_check.gray_errors(lab, lab + [0., 1., -2.])
        self.assertEqual(shifted["by_lightness"]["70_and_above"]["bias_ab"], [1., -2.])


@skipUnless(READY, "Prepare independent E100 tables")
class ResearchTests(TestCase):
    def test_register_and_lineage(self):
        if HISTORY:
            self.assertEqual(r8.identity()["renderer_sha256"],
                             HOST["44a200b8f5cf90be67f63b9091a56295e588a14d65781cd29c224a0a71f0098b"])
            self.assertEqual(r9.identity()["renderer_sha256"],
                             HOST["58d30d4915db7cac1e4034975cba9a180275d98b7a33058956dc780f8a3cb567"])
        for key, module in r10.MODELS.items():
            with self.subTest(key=key):
                actual = module.identity()
                entry, = (e for e in versions.history()["reversal"] if e["revision"] == module.REVISION)
                self.assertEqual(entry["status"], "research_only")
                self.assertEqual(HOST[entry["reference_sha256"]], actual["renderer_sha256"])
                self.assertEqual(entry["profiles"], actual["profiles"])
                self.assertFalse(any(k.endswith(".zip") for k in actual["profiles"]))

    def test_inputs_only(self):
        # Empty the data-dependent caches so a previous R5 or FC test cannot mask a read.
        for func in (optics.slide, optics.fit, r10b.layer, r10b.table, r10b.process,
                     r10_grain.reference, r10_grain.model, r10a.meter):
            func.cache_clear()
        rgb = np.full((20, 32, 3), .18, dtype=np.float32)
        with (patch.object(material, "_profile", side_effect=AssertionError("installed profile")),
              patch.object(material, "_process", side_effect=AssertionError("released process")),
              patch.object(targets, "verified", side_effect=AssertionError("K3")),
              patch.object(optics, "slide", side_effect=AssertionError("legacy calibration"))):
            for model in r10.MODELS.values():
                model.identity()
                for mode in ("lightbox", "lab_scan"):
                    image = model.render(rgb, view=mode, grain=1.)
                    self.assertEqual(image.shape, rgb.shape)
                    self.assertTrue(np.isfinite(image).all())

    def test_speed_points_and_meter(self):
        m = r10a.meter()
        self.assertAlmostEqual(m["h_m"], np.sqrt(m["h_s"]*m["h_p"]))
        self.assertAlmostEqual(m["h_m"], .099384, places=5)
        self.assertAlmostEqual(m["meter_level"], .16, places=6)
        self.assertAlmostEqual(m["change_ev"], .16101, places=5)
        for key, added in (("h_s", 2.), ("h_p", .2)):
            self.assertAlmostEqual(r10_grain.visual(np.log10(m[key])), m["d_min"]+added, places=8)
        rgb = np.random.default_rng(10).random((23, 19, 3)).astype("f")
        # Neutral chemistry and the shared RGB path are exactly R8 at the derived EV.
        a = r10a.render(rgb, grain=0.)
        b = r8.render(rgb, grain=0., ev=m["change_ev"])
        np.testing.assert_allclose(a, b, atol=1.e-7)

    def test_illuminant_not_a_tint_filter(self):
        neutral = spec.lamp("D65") @ spec.observer_xyz()
        neutral[0] *= 1.012
        light = r10a.daylight(neutral, {"D50": np.eye(3), "A": np.eye(3)})
        for name in ("x2d", "q1"):
            f = r10a.predictor(name, light)
            levels = np.array([.01, .18, .72])[:, None]
            expected = levels * (np.array(light["spectrum"]) @ spec.film_weights())
            np.testing.assert_allclose(f.predict(levels * np.ones(3)), expected, atol=1.e-10)
            self.assertGreater(np.ptp(expected[1]), .005)

    def test_independent_profile(self):
        layer = r10b.layer()
        steps = r7.formation().steps
        np.testing.assert_allclose(r10b.table(), render.shared_model(), atol=1.e-13)
        np.testing.assert_allclose(layer.dye, r6.slide().basis[:, ::5], atol=0.)
        amounts = layer.develop(steps.log_h[:, None] * np.ones(3))
        np.testing.assert_allclose(amounts @ layer.dye + layer.base,
                                   steps.amounts @ steps.basis[:, ::5], atol=2.e-12)
        # Lightbox transmits clear-film absorption exactly once.
        values = np.full((1, 1, 3), 100.)
        opts = dict(halation=0., diffusion=0., grain=0.)
        clear = r10b.render(values, **opts)
        expected = 10.**-layer.base @ spectra.observer(spectra._cie()[2], spectra.SRGB_TO_XYZ)
        np.testing.assert_allclose(clear[0, 0], expected, atol=2.e-7)
        gray = r10b.render(np.full_like(values, .18), view="lab_scan", **opts)
        np.testing.assert_allclose(gray, .18, atol=1.e-7)

    def test_kodak_transmission(self):
        study = r10_check.kodak()
        self.assertEqual(study["count"], 72)
        rows = study["curves"]
        self.assertLess(rows["r10b_layer"]["pooled"], .002)
        self.assertGreater(rows["r10b_meter"]["pooled"], .05)
        self.assertLess(rows["r8_physical_and_r10a"]["combined_at_equal_y"]["delta_e00"], .11)
        self.assertGreater(rows["r10b_meter"]["combined_at_equal_y"]["delta_e00"], 1.)
        self.assertLess(study["gray_lightbox_y"]["r8"], study["gray_lightbox_y"]["r10a"])
        trials = study["sensitivity"]
        np.testing.assert_allclose([v["input_ev"] for v in trials], np.arange(-2, 3)/6)
        for name, curve in (("r8", "r8_meter"), ("r10a", "r8_physical_and_r10a"),
                            ("r10b", "r10b_meter")):
            self.assertAlmostEqual(trials[2]["pooled"][name], rows[curve]["pooled"])
        self.assertLess(trials[2]["pooled"]["r10b"], trials[2]["pooled"]["r8"])
        self.assertGreater(trials[3]["pooled"]["r10b"], trials[3]["pooled"]["r8"])

    def test_coordinate_locked_tiles(self):
        rgb = np.random.default_rng(13).uniform(.06, .4, (155, 283, 3)).astype("f")
        y, x, h, w = 18, 31, 37, 49
        # A small gate makes diffusion resolvable in this synthetic crop.
        for model in (r10a, r10b):
            full = model.render(rgb, gate_mm=8)
            pad = model.margin(rgb.shape[1], 8.)
            top, left = max(0, y-pad), max(0, x-pad)
            extent = (dict(full_width=rgb.shape[1]) if model is r10a
                      else dict(full_shape=rgb.shape[:2]))
            crop = model.render(rgb[top:y+h+pad, left:x+w+pad], origin=(top, left),
                                gate_mm=8., **extent)
            np.testing.assert_allclose(full[y:y+h, x:x+w], crop[y-top:y-top+h, x-left:x-left+w],
                                       atol=3.e-6)

    @skipUnless(HISTORY, "Historical gain comparison needs the old K3 files")
    def test_clustering_is_frozen(self):
        for pitch in (36_000/11664, 36_000/6016, 17.):
            opts = dict(shape=(41, 87), origin=(41, 512), seed=25, pitch=pitch)
            old = emulsion.fields(**opts)
            new = r10_grain.fields(**opts)
            np.testing.assert_allclose(new * emulsion.model(pitch)[0], old, atol=1.e-7)

    def test_grain_and_optical_transfer(self):
        for width in (11664, 6016):
            g = r10_check.grain_test(width, edge=350, seeds=(11, 137))
            self.assertAlmostEqual(g["r10a"]["mean"], 8., delta=.9)
            self.assertLess(g["r10b"]["mean"], 6.3)
            m = r10_check.mtf(width)
            self.assertLess(m["r10a"]["pooled"], .02)
            self.assertGreater(m["r10b"]["pooled"], .13)

    @skipUnless((ROOT/"E190304.zip").exists(), "K3 comparison archive unavailable")
    def test_developed_reference(self):
        group = targets.batch("E190304")
        result = r10_check.k3([group])
        self.assertEqual(result["patches"], 288)
        self.assertEqual(result["gray"]["measured"], 23)
        with self.assertRaises(ValueError):
            r10_check.k3([group, group])

    def test_proof_refuses_mismatch(self):
        source = dict(source_sha256="abc", input_version="v", camera="q1", width=128, height=64,
                      anchor_ev=1., view="lightbox", seed=137, diffusion=1., grain=1., halation=1.,
                      backlight=dict(source="D50"), method="shared", scene_light=dict(source="D55"),
                      gate_mm=36, ev=0, **r10b.identity())
        r10_gallery.check(source, source, "r10b", r10b.identity(), False)
        for field, value in (("source_sha256", "b"), ("height", 63), ("renderer_sha256", "a"),
                             ("profiles", {}), ("anchor_ev", 0.), ("view", "lab_scan"), ("grain", 0.),
                             ("method", "current"), ("backlight", {"source": "D65"}),
                             ("scene_light", {"source": "D50"})):
            with self.assertRaises(ValueError):
                r10_gallery.check(dict(source, **{field: value}), source, "r10b", r10b.identity(), False)


@skipUnless(material._path("kodak_ektachrome_100").exists(), "Optional installed control")
class AdapterTests(TestCase):
    def test_same_profile_is_pixel_identical(self):
        # This is a control-only check. No released data is used to build R10B.
        rgb = np.random.default_rng(73).random((232, 349, 3)).astype("f")
        source = photo.Photo(Path("synthetic"), "a"*64, rgb, {}, 0.)
        p = material._process("reversal")
        explicit = r10b.positive(p.film)
        np.testing.assert_array_equal(p.offsets, explicit.offsets)
        np.testing.assert_array_equal(p.correction, explicit.correction)
        table = material._table("reversal", 0)
        for view in ("lightbox", "lab_scan"):
            for f in (Finish(), Finish(grain=0.), Finish(0., 0., 0.)):
                cfg = Settings(material="reversal", assist=False, slide_view=view, finish=f)
                expected = Darkroom(source).resolve(cfg).render(source)
                actual = r10b._render(rgb, explicit, table, f, view, 0., (0, 0), rgb.shape[:2])
                np.testing.assert_array_equal(actual, expected)
