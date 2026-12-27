"""Version selection must round-trip, including through the editor's worker."""
from dataclasses import replace
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

from filmcomputer import photo, variants
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.detail import native_crop
from filmcomputer.types import Controls
from filmcomputer.worker import Workspace


class StockVersions(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.source = self.root / "source.png"
        rgb = np.random.default_rng(157).uniform(.02, .9, (78, 99, 3)).astype("f")
        photo.write_image(self.source, rgb)
        self.photo = photo.load(self.source)
        self.room = Darkroom(self.photo)

    def test_legacy_versions_are_distinct_and_keep_original_wire_format(self):
        for stock in ("negative", "original", "reversal", "provia100f", "velvia100", "kodachrome64"):
            slide = stock not in ("negative", "original")
            cfg = Settings(material="reversal" if slide else stock, assist=False,
                           slide_stock=stock if slide and stock != "reversal" else "ektachrome100")
            for options, suffix in ((dict(area_grain=False), "v1"), ({}, "v2"),
                                    (dict(stock_grain=True), "v2-grain-experiment-1")):
                r = self.room.resolve(replace(cfg, **options))
                data = r.as_dict()
                self.assertTrue(data["stock_revision"].endswith(suffix))
                self.assertNotIn("stock_variant", data["settings"])
                self.assertEqual(Recipe.parse(data), r)
            if slide:
                light = self.room.resolve(replace(cfg, slide_view="lightbox"))
                self.assertTrue(light.as_dict()["stock_revision"].endswith("v3-lightbox"))

    def test_reject_unavailable_or_mixed_versions(self):
        example = variants.records()[0]["revision"]
        for args in (dict(stock_variant=""), dict(stock_variant="../unsupported"),
                     dict(stock_variant=example, area_grain=False), dict(stock_variant=example, stock_grain=True),
                     dict(stock_variant=example, slide_stock="velvia50")):
            with self.assertRaises(ValueError):
                Settings(material="reversal", **args)
        with self.assertRaises(ValueError):
            Settings(stock_variant=example)

    @unittest.skipUnless(sys.platform == "darwin" and variants.PACKS.is_dir(), "Build local E100 packs")
    def test_experiment_selection_export_and_replay(self):
        workspace = Workspace(self.root)
        settings = dict(material="reversal", slide_view="lightbox", assist=False)
        def work(mode="current", **kw):
            return workspace.execute(dict(source=str(self.source), mode=mode, settings=settings, **kw))
        released = work()["frozen"]
        self.assertEqual(released["stock_revision"], "ektachrome100-v3-lightbox")
        seen = set()
        for item in variants.available():
            settings["stock_variant"] = item["id"]
            frozen = work()["frozen"]
            self.assertEqual(frozen["stock_revision"], item["id"])
            self.assertEqual(work("detail")["preview_backends"], ["cpu"])
            destination = self.root / (item["id"] + ".tif")
            work("export", target=destination, frozen=frozen, accelerated=True)
            side = str(destination) + ".film.json"
            saved = json.loads(Path(side).read_text())
            seen.add(saved["export"]["sha256"])
            self.assertEqual(saved["export"]["implementation_sha256"], frozen["renderer_sha256"])
            restored = work("load", recipe=side)["frozen"]
            self.assertEqual(restored, frozen)
            saved["settings"].pop("stock_variant")
            with self.assertRaises(ValueError):
                Recipe.parse(saved)
        self.assertEqual(len(seen), len(variants.records()))
        work("films", stocks=[dict(material="negative"), dict(material="reversal", stock_variant=settings["stock_variant"])])
        settings.pop("stock_variant")
        self.assertEqual(work()["frozen"], released)

    @unittest.skipUnless(sys.platform == "darwin" and variants.PACKS.is_dir(), "Build local E100 packs")
    def test_native_crop_with_spread_and_spectral_lens(self):
        base = Settings(material="reversal", stock_variant=variants.records()[0]["revision"],
                        manual=Controls(film_ev=.25, warmth=.2, tint=-.1), assist=False,
                        finish=Finish(gate_mm=8., seed=19))
        # Different FFT tile origins may round differently, within one 16-bit code.
        with patch("filmcomputer.material._profile", side_effect=AssertionError("parent stock")):
            for cfg in (base, replace(base, slide_view="lightbox", filter_81c=True),
                        replace(base, lens_filter="82B", slide_view="lightbox")):
                r = self.room.resolve(cfg)
                expected = r.render(self.photo)[5:63, 8:90]
                tile = native_crop(self.photo, r, 8, 5, 82, 58)
                np.testing.assert_allclose(tile, expected, rtol=0, atol=1/65535)
                self.assertEqual(Recipe.parse(r.as_dict()), r)

    @unittest.skipUnless(sys.platform == "darwin" and variants.PACKS.is_dir()
                         and Path(".work/cameras/5294_grain.csv").is_file(), "Prepare E100 research tables")
    def test_compiled_models_against_independent_references(self):
        from research.e100.pack_variants import MODELS
        records = {e["parent"]: e for e in variants.records()}
        self.assertEqual(set(records), {model.REVISION for model in MODELS})
        for model in MODELS:
            entry = records[model.REVISION]
            with self.subTest(version=entry["revision"]):
                for view in ("lightbox", "lab_scan"):
                    cfg = Settings(material="reversal", slide_view=view, assist=False,
                                   stock_variant=entry["revision"], manual=Controls(film_ev=.5),
                                   finish=Finish(diffusion=0, seed=7))
                    actual = self.room.resolve(cfg).render(self.photo)
                    expected = model.render(self.photo.rgb, view=view, diffusion=0, seed=7, ev=.5)
                    self.assertLess(np.mean(np.abs(actual-expected)), .00010)
                    np.testing.assert_allclose(actual, expected, rtol=0, atol=.001)
