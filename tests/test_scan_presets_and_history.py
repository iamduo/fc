"""Milestone 6 tests: portable Finish Presets, strength blending, strict validation, and recipe independence."""
from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest

import numpy as np

from filmcomputer import darkroom, scan_presets, scan_render
from filmcomputer.scan import ScanFinish

ROOT = Path(__file__).resolve().parent.parent
SAMPLE_JPG = ROOT / 'results' / 'study' / 'p02' / 'A.jpg'


class ScanMilestone6PresetTests(unittest.TestCase):
    def test_tone_only_preset_blends_non_cumulatively_and_leaves_color_detail_untouched(self):
        source_finish = ScanFinish(
            exposure=0.80, midtones=20.0, contrast=30.0, shadows=14.0, highlights=-18.0,
            warmth=0.25, tint=-0.10, saturation=130.0,
            sharpen_amount=55.0, grain_smooth=20.0,
        )
        preset = scan_presets.make_preset(
            name='Warm Tone Only',
            finish=source_finish,
            fields=scan_presets.fields_for_groups(['tone']),
            group='Portraits',
        )
        # Only tone fields are serialized
        self.assertEqual(set(preset['fields']), set(scan_presets.FIELD_GROUPS['tone']))
        self.assertEqual(set(preset['values'].keys()), set(scan_presets.FIELD_GROUPS['tone']))
        self.assertEqual(preset['schema'], scan_presets.PRESET_SCHEMA)

        # Target photograph already has custom color & detail that must remain untouched
        entry = ScanFinish(
            exposure=-0.20, midtones=0.0, contrast=10.0, shadows=0.0, highlights=0.0,
            warmth=-0.12, tint=0.08, saturation=92.0,
            sharpen_amount=32.0, sharpen_radius=1.1, grain_smooth=14.0, chroma_smooth=18.0,
        )
        at_100 = scan_presets.apply_preset(entry, preset, strength=1.0)
        at_50_direct = scan_presets.apply_preset(entry, preset, strength=0.5)
        # Non-cumulative check: dragging 100% -> 25% -> 50% always resolves from `entry`
        _ = scan_presets.apply_preset(entry, preset, strength=0.25)
        at_50_again = scan_presets.apply_preset(entry, preset, strength=0.5)
        self.assertEqual(at_50_direct, at_50_again)

        # Tone values interpolated exactly 50%
        self.assertAlmostEqual(at_50_direct.exposure, 0.30, places=6)
        self.assertAlmostEqual(at_50_direct.midtones, 10.0, places=6)
        self.assertAlmostEqual(at_50_direct.contrast, 20.0, places=6)
        self.assertAlmostEqual(at_50_direct.shadows, 7.0, places=6)
        self.assertAlmostEqual(at_50_direct.highlights, -9.0, places=6)
        self.assertAlmostEqual(at_100.exposure, 0.80, places=6)

        # Untouched color & detail fields remain bit-identical to `entry`
        self.assertEqual(at_50_direct.warmth, entry.warmth)
        self.assertEqual(at_50_direct.tint, entry.tint)
        self.assertEqual(at_50_direct.saturation, entry.saturation)
        self.assertEqual(at_50_direct.sharpen_amount, entry.sharpen_amount)
        self.assertEqual(at_50_direct.sharpen_radius, entry.sharpen_radius)
        self.assertEqual(at_50_direct.grain_smooth, entry.grain_smooth)
        self.assertEqual(at_50_direct.chroma_smooth, entry.chroma_smooth)

    def test_strict_validation_rejects_unsupported_polluted_and_invalid_presets(self):
        valid = scan_presets.make_preset(
            name='Clean Tone',
            finish=ScanFinish(exposure=0.4, contrast=15.0),
            fields=['exposure', 'contrast'],
        )
        # Round-trip JSON clean
        parsed = scan_presets.parse_preset_json(json.dumps(valid))
        self.assertEqual(parsed['name'], 'Clean Tone')

        # Unsupported schema rejected
        bad_schema = dict(valid, schema='filmcomputer.preset.99')
        with self.assertRaises(ValueError):
            scan_presets.validate_preset(bad_schema)

        # Unsupported scan version rejected
        bad_scan = dict(valid, scan_version=99)
        with self.assertRaises(ValueError):
            scan_presets.validate_preset(bad_scan)

        # Forbidden source-bound keys rejected
        for forbidden in ('source', 'path', 'anchor', 'decision', 'evidence', 'subject', 'locks', 'crop', 'seed', 'sha256'):
            polluted = dict(valid)
            polluted[forbidden] = 'leaked'
            with self.assertRaises(ValueError, msg=f'Should reject forbidden key {forbidden}'):
                scan_presets.validate_preset(polluted)

        # Non-finite / out-of-bounds / inverted bounds rejected
        oob = dict(valid, values={'exposure': 9.0, 'contrast': 15.0})
        with self.assertRaises(ValueError):
            scan_presets.validate_preset(oob)

        inv = scan_presets.make_preset(
            name='Bounds Test', finish=ScanFinish(), fields=['black_clip', 'white_clip']
        )
        inv['values'] = {'black_clip': 15.0, 'white_clip': 10.0}
        with self.assertRaises(ValueError):
            scan_presets.validate_preset(inv)

        # Duplicate name conflict produces renamed copy
        renamed, was_renamed = scan_presets.unique_preset_name('Clean Tone', {'Clean Tone', 'Clean Tone (2)'})
        self.assertTrue(was_renamed)
        self.assertEqual(renamed, 'Clean Tone (3)')

    def test_exported_v2_recipe_replays_independently_after_preset_deleted(self):
        import subprocess
        import sys
        from PIL import Image
        from filmcomputer import photo
        from filmcomputer.darkroom import Darkroom, Recipe, Settings, export

        preset = scan_presets.make_preset(
            name='Ephemeral Preset',
            finish=ScanFinish(exposure=0.5, midtones=16.0, contrast=20.0),
            fields=scan_presets.fields_for_groups(['tone']),
        )
        entry = ScanFinish(warmth=0.08, sharpen_amount=22.0)
        applied = scan_presets.apply_preset(entry, preset, strength=0.5)

        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            src_path = tmp_path / 'sample.png'
            arr = np.full((48, 48, 3), 120, dtype=np.uint8)
            arr[12:36, 12:36] = (180, 145, 115)
            Image.fromarray(arr).save(src_path)

            ph = photo.load(src_path)
            room = Darkroom(ph)
            cfg = Settings('reversal', False, slide_stock='ektachrome100', slide_view='lab_scan', scan=applied)
            rec = room.resolve(cfg)
            dest = tmp_path / 'export.png'
            export(rec, ph, dest, accelerated=True)
            sidecar = Path(str(dest) + '.film.json')

            # Delete preset from memory; recipe carries resolved values independently
            del preset
            loaded_dict = json.loads(sidecar.read_text())
            self.assertEqual(loaded_dict['schema'], 'filmcomputer.photo.2')
            parsed = Recipe.parse(loaded_dict)
            restored_scan = parsed.settings.scan
            self.assertIsNotNone(restored_scan)
            self.assertAlmostEqual(restored_scan.exposure, 0.25, places=5)
            self.assertAlmostEqual(restored_scan.midtones, 8.0, places=5)
            self.assertAlmostEqual(restored_scan.contrast, 10.0, places=5)
            self.assertAlmostEqual(restored_scan.warmth, 0.08, places=5)
            self.assertAlmostEqual(restored_scan.sharpen_amount, 22.0, places=5)

            replayed = tmp_path / 'replayed.png'
            subprocess.run(
                [sys.executable, '-m', 'filmcomputer', str(src_path), str(replayed), '--replay', str(sidecar)],
                check=True, capture_output=True,
            )
            self.assertEqual(photo.sha256(dest), photo.sha256(replayed))


if __name__ == '__main__':
    unittest.main()
