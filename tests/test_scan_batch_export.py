"""Milestone 9 tests: atomic batch export, safe naming, same-named collisions, frozen queue, cancellation, retry, changed-source recovery, paired proofs, and recipes-off."""
from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import numpy as np
from PIL import Image

from filmcomputer import batch_export as be, darkroom, photo as photo_mod, scan as scan_mod


class ScanMilestone9BatchExportTests(unittest.TestCase):
    def _write_png(self, path: Path, color: tuple[int, int, int], size: tuple[int, int] = (48, 48)) -> Path:
        path.parent.mkdir(parents=True, exist_ok=True)
        arr = np.zeros((size[1], size[0], 3), dtype=np.uint8)
        arr[:, :] = color
        arr[8:24, 8:24] = (200, 180, 160)
        Image.fromarray(arr).save(path)
        return path

    def test_safe_naming_sanitization_never_overwrites_original_and_handles_collisions(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            orig = self._write_png(root / 'Roll-01-Portra-400-Endura.png', (110, 120, 130))
            stem = be.format_stem(
                source_name='../../bad:name/photo.raf',
                roll_name='Roll 01 / Tokyo',
                frame_number=1,
                stock_name='Portra 400',
                output_name='Endura',
                proof_name='Warm:Print?',
                template='{roll}-{frame}-{stock}-{output}',
            )
            self.assertNotIn('/', stem)
            self.assertNotIn(':', stem)
            self.assertNotIn('..', stem)
            self.assertIn('Warm-Print', stem)

            # Never overwrite an existing original even in same directory
            reserved: set[Path] = set()
            img_p, side_p, skip = be.resolve_safe_destination(
                root, 'Roll-01-Portra-400-Endura', '.png',
                include_recipe=True, collision_policy='numbered_copy',
                reserved_paths=reserved, protected_originals={orig},
            )
            self.assertIsNone(skip)
            self.assertNotEqual(img_p, orig.resolve())
            self.assertTrue(img_p.name.endswith('-2.png'))
            self.assertEqual(side_p.name, img_p.name + '.film.json')

            # Skip policy returns None on existing file
            img_skip, _, reason = be.resolve_safe_destination(
                root, 'Roll-01-Portra-400-Endura', '.png',
                include_recipe=True, collision_policy='skip',
                reserved_paths=set(), protected_originals={orig},
            )
            self.assertIsNone(img_skip)
            self.assertIsNotNone(reason)

    def test_acceptance_same_named_missing_cropped_proof_post_queue_edit_cancel_retry_and_recipes_off(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            dest = root / 'exports'
            dest.mkdir()

            # 1. Two same-named originals in separate folders with distinct pixels
            orig_a = self._write_png(root / 'folderA' / 'IMG_0001.png', (90, 110, 140))
            orig_b = self._write_png(root / 'folderB' / 'IMG_0001.png', (150, 115, 95))
            # 2. One unavailable missing original
            missing = root / 'missing_dir' / 'GONE.png'
            # 3. One cropped frame
            cropped = self._write_png(root / 'folderC' / 'CROPPED.png', (120, 130, 110), size=(64, 48))
            # 4. One named proof original
            proof_src = self._write_png(root / 'folderD' / 'PORTRAIT.png', (135, 118, 105))

            cfg_a = darkroom.Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                                      scan=scan_mod.ScanFinish(exposure=0.35, contrast=18.0))
            cfg_b = darkroom.Settings('negative', False, negative_stock='portra400',
                                      scan=scan_mod.ScanFinish(warmth=0.12))
            cfg_miss = darkroom.Settings('negative', False, negative_stock='portra400')
            cfg_crop = darkroom.Settings('negative', False, negative_stock='portra400',
                                         crop=(0.25, 0.25, 0.5, 0.5),
                                         scan=scan_mod.ScanFinish(midtones=15.0))
            cfg_proof = darkroom.Settings('reversal', False, slide_stock='provia100f', slide_view='lab_scan',
                                          scan=scan_mod.ScanFinish(exposure=-0.20, warmth=-0.06))

            items = [
                be.freeze_export_item(item_id='a', source_path=orig_a, settings=cfg_a,
                                      stock_name='Ektachrome 100', output_name='Lab Scan'),
                be.freeze_export_item(item_id='b', source_path=orig_b, settings=cfg_b,
                                      stock_name='Portra 400', output_name='Endura'),
                be.freeze_export_item(item_id='miss', source_path=missing, settings=cfg_miss,
                                      stock_name='Portra 400', output_name='Endura'),
                be.freeze_export_item(item_id='crop', source_path=cropped, settings=cfg_crop,
                                      stock_name='Portra 400', output_name='Endura'),
                be.freeze_export_item(item_id='proof', source_path=proof_src, settings=cfg_proof,
                                      stock_name='Provia 100F', output_name='Lab Scan', proof_name='Final Portrait'),
            ]

            # Edit live working cfg_a AFTER queuing (must NOT alter frozen item[0]!)
            cfg_a = darkroom.Settings('negative', False, negative_stock='cinestill800t',
                                      scan=scan_mod.ScanFinish(exposure=-2.0))
            self.assertEqual(items[0].settings.slide_stock, 'ektachrome100')
            self.assertAlmostEqual(items[0].settings.scan.exposure, 0.35)

            # Force identical stem template so orig_a & orig_b truly collide on filename!
            setup = be.BatchExportSetup(
                fmt='png16', accelerated=True, include_recipes=True,
                template='{source}', collision_policy='numbered_copy',
            )

            # Interrupt after item 1 finishes (simulate user hitting Cancel mid-batch!)
            def cancel_after_first():
                return items[0].status == 'completed'

            r1 = be.run_batch_export(items, dest, setup, cancel_check=cancel_after_first)
            self.assertEqual(r1['completed'], 1)
            self.assertEqual(r1['cancelled'], 4)
            # Zero leftover temp files after cancellation
            self.assertEqual(list(dest.glob('.fc-tmp-*')), [])
            first_written = list(items[0].written_files)
            self.assertEqual(len(first_written), 2)  # image + sidecar

            # Retry unfinished items only
            r2 = be.run_batch_export(items, dest, setup, only_unfinished=True)
            self.assertEqual(r2['completed'], 4)
            self.assertEqual(r2['failed'], 1)
            self.assertEqual(items[2].failure_kind, 'missing_original')
            # Item 0 was preserved untouched from first run
            self.assertEqual(items[0].written_files, first_written)

            # Same-named originals got unique non-colliding filenames (`IMG_0001.png` and `IMG_0001-2.png`)
            img_a = [p for p in items[0].written_files if not p.name.endswith('.film.json')][0]
            img_b = [p for p in items[1].written_files if not p.name.endswith('.film.json')][0]
            self.assertNotEqual(img_a.name, img_b.name)
            self.assertEqual(img_a.name, 'IMG_0001.png')
            self.assertEqual(img_b.name, 'IMG_0001-2.png')

            # Cropped frame exported with exact cropped dimensions (32x24)
            img_crop = [p for p in items[3].written_files if not p.name.endswith('.film.json')][0]
            with Image.open(img_crop) as im:
                self.assertEqual(im.size, (32, 24))

            # Named proof filename includes sanitized proof name
            img_proof = [p for p in items[4].written_files if not p.name.endswith('.film.json')][0]
            self.assertIn('Final-Portrait', img_proof.name)

            # Every requested sidecar replays byte-for-byte via CLI against its exact original!
            for idx, orig in ((0, orig_a), (1, orig_b), (3, cropped), (4, proof_src)):
                img_file = [p for p in items[idx].written_files if not p.name.endswith('.film.json')][0]
                side_file = [p for p in items[idx].written_files if p.name.endswith('.film.json')][0]
                side_json = json.loads(side_file.read_text())
                self.assertEqual(side_json['schema'], 'filmcomputer.photo.2')
                self.assertEqual(darkroom.Recipe.parse(side_json).source, photo_mod.sha256(orig))
                replayed = root / f'replay_{idx}.png'
                subprocess.run(
                    [sys.executable, '-m', 'filmcomputer', str(orig), str(replayed), '--replay', str(side_file)],
                    check=True, capture_output=True,
                )
                self.assertEqual(photo_mod.sha256(img_file), photo_mod.sha256(replayed))

            # Disabling recipes writes ONLY images (zero .film.json files)
            dest_no_rec = root / 'exports_no_recipes'
            dest_no_rec.mkdir()
            item_no_rec = [be.freeze_export_item(
                item_id='nr', source_path=orig_a, settings=cfg_a, stock_name='CineStill 800T', output_name='Endura'
            )]
            setup_no_rec = be.BatchExportSetup(fmt='jpeg', accelerated=True, include_recipes=False)
            r_nr = be.run_batch_export(item_no_rec, dest_no_rec, setup_no_rec)
            self.assertEqual(r_nr['completed'], 1)
            self.assertEqual(list(dest_no_rec.glob('*.film.json')), [])
            self.assertEqual(len(list(dest_no_rec.glob('*.jpg'))), 1)

    def test_paired_unadjusted_finished_and_changed_source_identity_recovery(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            dest = root / 'paired'
            dest.mkdir()
            src = self._write_png(root / 'frame.png', (120, 120, 120))
            cfg = darkroom.Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan',
                                    scan=scan_mod.ScanFinish(exposure=0.40))
            item = be.freeze_export_item(item_id='p1', source_path=src, settings=cfg,
                                         stock_name='Ektachrome 100', output_name='Lab Scan')
            setup = be.BatchExportSetup(
                fmt='png16', accelerated=True, include_recipes=True,
                include_unadjusted_pair=True, template='{source}',
            )
            res = be.run_batch_export([item], dest, setup)
            self.assertEqual(res['completed'], 1)
            # 2 images + 2 matching sidecars (unadjusted = v1, finished = v2)
            imgs = sorted(p for p in item.written_files if not p.name.endswith('.film.json'))
            sides = sorted(p for p in item.written_files if p.name.endswith('.film.json'))
            self.assertEqual(len(imgs), 2)
            self.assertEqual(len(sides), 2)
            schemas = {p.name: json.loads(p.read_text())['schema'] for p in sides}
            self.assertEqual(schemas['frame-unadjusted.png.film.json'], 'filmcomputer.photo.1')
            self.assertEqual(schemas['frame-finished.png.film.json'], 'filmcomputer.photo.2')

            # Changed source identity check: overwrite original after queuing -> rejected cleanly!
            dest2 = root / 'changed_src'
            dest2.mkdir()
            src2 = self._write_png(root / 'mutable.png', (100, 100, 100))
            backup = self._write_png(root / 'original_copy.png', (100, 100, 100))
            item2 = be.freeze_export_item(item_id='c1', source_path=src2, settings=cfg,
                                          stock_name='Ektachrome 100', output_name='Lab Scan')
            # Mutate src2 bytes after queuing
            self._write_png(src2, (210, 40, 40))
            r_fail = be.run_batch_export([item2], dest2, be.BatchExportSetup(fmt='png16', include_recipes=True))
            self.assertEqual(r_fail['failed'], 1)
            self.assertEqual(item2.failure_kind, 'source_identity_changed')

            # Relink to intact backup original -> retry succeeds!
            item2.source_path = backup
            r_ok = be.run_batch_export([item2], dest2, be.BatchExportSetup(fmt='png16', include_recipes=True), only_unfinished=True)
            self.assertEqual(r_ok['completed'], 1)


if __name__ == '__main__':
    unittest.main()
