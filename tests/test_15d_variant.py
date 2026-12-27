"""CineStill 800T 15D highlight recovery experimental version tests."""
from dataclasses import replace
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest

import numpy as np

from filmcomputer import catalog, photo, variants
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.worker import Workspace


def _public_raw(name: str) -> Path | None:
    lab = Path(os.environ.get("FC_LAB", Path(__file__).resolve().parent.parent.parent / "pocketlab/.pocketlab-local"))
    p = lab / "FilmComputerPublicRAWs" / name
    return p if p.is_file() else None


PACK_READY = sys.platform == "darwin" and (variants.PACKS / "cinestill800t-15d-v1.fcv").is_file()


class CineStill15DVariantTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def test_cinestill800t_v5_default_unchanged(self):
        self.assertEqual(
            catalog.fingerprint("cinestill800t", accelerated=False),
            "b19e0b9cd91932ffdef0915c0f6a1d30bc10c4d962c179f9f7dd950bce2dd1de",
        )
        self.assertEqual(
            catalog.fingerprint("cinestill800t", accelerated=True),
            "7892268c5e3144322b865a1f5057090fa2edf7736f9837cf97071297f17130c7",
        )
        # Default variants.records()/available() stay scoped to E100 reversal.
        self.assertTrue(all(r["revision"].startswith("ektachrome100-") for r in variants.records()))
        cs_recs = variants.records(stock="cinestill800t")
        self.assertEqual([r["revision"] for r in cs_recs], ["cinestill800t-15d-v1"])
        self.assertTrue(variants.is_highlight_recovery("cinestill800t-15d-v1"))

    @unittest.skipUnless(PACK_READY, "Build local cinestill800t-15d-v1.fcv pack")
    def test_reject_wrong_stock_and_non_raw(self):
        # Reject on wrong stocks or incompatible grain settings.
        for kw in (
            dict(material="negative", negative_stock="portra400", stock_variant="cinestill800t-15d-v1"),
            dict(material="reversal", slide_stock="ektachrome100", stock_variant="cinestill800t-15d-v1"),
            dict(material="negative", negative_stock="cinestill800t", stock_variant="cinestill800t-15d-v1", area_grain=False),
            dict(material="negative", negative_stock="cinestill800t", stock_variant="cinestill800t-15d-v1", stock_grain=True),
        ):
            with self.assertRaises(ValueError):
                Settings(**kw)

        # Reject on non-RAW PNG input across photo.load, Darkroom.resolve and Workspace.
        png = self.root / "sdr.png"
        rgb = np.full((64, 64, 3), 0.3, dtype=np.float32)
        photo.write_image(png, rgb)
        with self.assertRaisesRegex(ValueError, "requires a RAW"):
            photo.load(png, highlight_variant="cinestill800t-15d-v1")
        src = photo.load(png)
        cfg = Settings(material="negative", negative_stock="cinestill800t", assist=False,
                       stock_variant="cinestill800t-15d-v1")
        with self.assertRaisesRegex(ValueError, "requires a RAW"):
            Darkroom(src).resolve(cfg)
        ws = Workspace(self.root)
        with self.assertRaisesRegex(ValueError, "requires a RAW"):
            ws.execute(dict(source=str(png), mode="current", settings=dict(
                material="negative", negative_stock="cinestill800t", assist=False,
                stock_variant="cinestill800t-15d-v1",
            )))

    @unittest.skipUnless(PACK_READY and _public_raw("p01.arw") is not None, "Needs 15D pack and p01.arw")
    def test_unclipped_raw_is_bit_identical_to_v5(self):
        raw_path = _public_raw("p01.arw")
        base = photo.load(raw_path, edge=720, daylight_gate=True)
        hl = photo.load(raw_path, edge=720, daylight_gate=True, highlight_variant="cinestill800t-15d-v1")
        self.assertEqual(hl.anchor, base.anchor)
        self.assertFalse(hl.info.get("highlight_active"))
        np.testing.assert_array_equal(hl.rgb, base.rgb)

    @unittest.skipUnless(PACK_READY and _public_raw("p23.raf") is not None, "Needs 15D pack and p23.raf")
    def test_night_raw_worker_roundtrip_export_replay_and_halation(self):
        raw_path = _public_raw("p23.raf")
        # 1. Verify anchor invariance and localized highlight boost (shadows untouched).
        base_auto = photo.load(raw_path, edge=720, daylight_gate=True, auto_exposure=True)
        hl_auto = photo.load(raw_path, edge=720, daylight_gate=True, auto_exposure=True,
                             highlight_variant="cinestill800t-15d-v1")
        self.assertEqual(hl_auto.anchor, base_auto.anchor)
        self.assertTrue(hl_auto.info.get("highlight_active"))
        self.assertGreater(float(hl_auto.rgb.max()), float(base_auto.rgb.max()) * 1.5)
        # Unclipped dark/midtone pixels away from Lanczos-3 emitter boundaries remain identical.
        quiet = base_auto.rgb.max(axis=2) < 0.25
        self.assertGreater(float(quiet.mean()), 0.5)
        self.assertGreater(float(np.mean(np.abs(hl_auto.rgb[quiet] - base_auto.rgb[quiet]) < 1e-5)), 0.999)
        self.assertEqual(float(np.median(np.abs(hl_auto.rgb[quiet] - base_auto.rgb[quiet]))), 0.0)

        # 2. Verify full Workspace lifecycle: current, compare, detail, lab guard, export, load replay.
        ws = Workspace(self.root)
        base_settings = dict(material="negative", negative_stock="cinestill800t", assist=False)
        v5_reply = ws.execute(dict(source=str(raw_path), mode="current", edge=720, settings=base_settings))
        self.assertNotIn("stock_variant", v5_reply["settings"])

        d15_settings = dict(base_settings, stock_variant="cinestill800t-15d-v1")
        d15_reply = ws.execute(dict(source=str(raw_path), mode="current", edge=720, settings=d15_settings))
        self.assertEqual(d15_reply["settings"]["stock_variant"], "cinestill800t-15d-v1")

        # Stock Lab is blocked cleanly on experimental versions.
        with self.assertRaisesRegex(ValueError, "Stock Lab"):
            ws.execute(dict(source=str(raw_path), mode="lab", axis="r.shift", changes={}, settings=d15_settings))

        # Compare and detail succeed without error.
        cmp_reply = ws.execute(dict(source=str(raw_path), mode="compare", settings=d15_settings))
        self.assertEqual(len(cmp_reply["paths"]), 4)
        det_reply = ws.execute(dict(source=str(raw_path), mode="detail", point=[0.5, 0.5],
                                    viewport=[256, 256], settings=d15_settings))
        self.assertEqual(len(det_reply["paths"]), 1)

        # Export & sidecar recipe replay round-trip identically.
        dest = self.root / "out_15d.jpg"
        exp = ws.execute(dict(source=str(raw_path), mode="export", target=str(dest),
                              accelerated=True, settings=d15_settings))
        self.assertTrue(dest.is_file())
        sidecar = Path(str(dest) + ".film.json")
        saved = json.loads(sidecar.read_text())
        self.assertEqual(saved["stock_revision"], "cinestill800t-15d-v1")
        self.assertEqual(saved["settings"]["stock_variant"], "cinestill800t-15d-v1")
        self.assertEqual(saved["export"]["implementation_sha256"],
                         Recipe.parse(saved).settings.implementation_for(Recipe.parse(saved).scene_wb))
        loaded = ws.execute(dict(source=str(raw_path), mode="load", recipe=str(sidecar)))
        self.assertEqual(loaded["settings"]["stock_variant"], "cinestill800t-15d-v1")
        self.assertEqual(loaded["resolved"], d15_reply["resolved"])

        # Halation slider stays active on 15D (halation=1.0 produces strictly more red halo than halation=0.0).
        p_hal = Darkroom(hl_auto).resolve(Settings(
            material="negative", negative_stock="cinestill800t", assist=False,
            stock_variant="cinestill800t-15d-v1", finish=Finish(grain=0.0, halation=1.0, diffusion=0.0),
        )).render(hl_auto, accelerated=True)
        p_nohal = Darkroom(hl_auto).resolve(Settings(
            material="negative", negative_stock="cinestill800t", assist=False,
            stock_variant="cinestill800t-15d-v1", finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
        )).render(hl_auto, accelerated=True)
        p_v5 = Darkroom(base_auto).resolve(Settings(
            material="negative", negative_stock="cinestill800t", assist=False,
            highlight_recovery=False,
            finish=Finish(grain=0.0, halation=1.0, diffusion=0.0),
        )).render(base_auto, accelerated=True)
        red_excess_15d = float(np.maximum(p_hal[..., 0] - p_nohal[..., 0], 0.0).sum())
        red_excess_vs_v5 = float(np.maximum(p_hal[..., 0] - p_v5[..., 0], 0.0).sum())
        self.assertGreater(red_excess_15d, 10.0)
        self.assertGreater(red_excess_vs_v5, 5.0)

        # Scan finish + Scopes + atomic batch export work cleanly with 15D.
        scan_settings = dict(d15_settings, scan={"exposure": 0.15, "warmth": 0.05})
        scan_reply = ws.execute(dict(source=str(raw_path), mode="current", edge=512,
                                     settings=scan_settings, scan_scopes=True))
        self.assertIn("scopes", scan_reply)
        self.assertEqual(len(scan_reply["paths"]), 1)

        from filmcomputer import batch_export, scan as scan_mod
        batch_dest = self.root / "batch_15d.jpg"
        batch_cfg = Settings(
            material="negative", negative_stock="cinestill800t", assist=False,
            stock_variant="cinestill800t-15d-v1",
            finish=Finish(grain=0.0, halation=1.0, diffusion=0.0),
            scan=scan_mod.ScanFinish(exposure=0.15, warmth=0.05),
        )
        out_img, out_side = batch_export.atomic_export_single(
            source_path=raw_path, target_path=batch_dest, settings=batch_cfg, accelerated=True,
        )
        self.assertTrue(out_img.is_file())
        self.assertIsNotNone(out_side)
        batch_saved = json.loads(out_side.read_text())
        self.assertEqual(batch_saved["stock_revision"], "cinestill800t-15d-v1")
        self.assertEqual(batch_saved["settings"]["stock_variant"], "cinestill800t-15d-v1")


if __name__ == "__main__":
    unittest.main()
