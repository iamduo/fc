"""Milestone 7 tests: selective sync, relative adjustments, reference match, protections, revision recheck, and 12-frame mixed-roll undo."""
from __future__ import annotations

import unittest

from filmcomputer.scan import ScanFinish
from filmcomputer import scan_batch


class ScanMilestone7BatchTests(unittest.TestCase):
    def _build_mixed_roll(self) -> dict[str, scan_batch.FrameState]:
        # 12 frames matching the plan's mixed-roll acceptance test:
        # 4 daylight, 3 indoor/tungsten, 1 sunset, 1 silhouette, 1 preserve, 1 custom virtual stock, 1 locked edit
        return {
            'day_1': scan_batch.FrameState('day_1', 'negative', 'portra400', 'endura',
                                           scan=ScanFinish(warmth=-0.02, contrast=10.0), film_ev=0.3, seed=101),
            'day_2': scan_batch.FrameState('day_2', 'negative', 'portra400', 'endura',
                                           scan=ScanFinish(warmth=0.00, contrast=6.0), film_ev=-0.4, seed=102),
            'day_3': scan_batch.FrameState('day_3', 'negative', 'portra400', 'endura',
                                           scan=ScanFinish(warmth=0.58, contrast=0.0), film_ev=0.1, seed=103),
            'day_4': scan_batch.FrameState('day_4', 'negative', 'portra400', 'endura',
                                           scan=ScanFinish(warmth=0.04, contrast=12.0), film_ev=-0.2, seed=104),
            'in_ref': scan_batch.FrameState('in_ref', 'negative', 'cinestill800t', 'kodak_2383',
                                            scan=ScanFinish(exposure=0.35, midtones=14.0, warmth=-0.12, tint=0.04,
                                                            highlight_rolloff=35.0), film_ev=0.5, seed=201),
            'in_2': scan_batch.FrameState('in_2', 'negative', 'cinestill800t', 'endura',
                                          scan=ScanFinish(), film_ev=-0.5, crop=(0.1, 0.1, 0.8, 0.8), seed=202),
            'in_3': scan_batch.FrameState('in_3', 'negative', 'cinestill800t', 'endura',
                                          scan=ScanFinish(warmth=0.08), film_ev=0.2, seed=203),
            'sunset': scan_batch.FrameState('sunset', 'negative', 'portra400', 'endura',
                                            scan=ScanFinish(warmth=0.18), seed=301),
            'silh': scan_batch.FrameState('silh', 'negative', 'portra400', 'endura',
                                          scan=ScanFinish(exposure=-0.2), intent='silhouette', seed=302),
            'pres': scan_batch.FrameState('pres', 'negative', 'portra400', 'endura',
                                          scan=ScanFinish(exposure=0.1), intent='preserve', seed=303),
            'custom': scan_batch.FrameState('custom', 'negative', 'portra400', 'endura',
                                            scan=ScanFinish(contrast=20.0), virtual=True, seed=304),
            'locked': scan_batch.FrameState('locked', 'negative', 'portra400', 'endura',
                                            scan=ScanFinish(midtones=12.0), locks=('film_ev',), seed=305),
        }

    def test_mixed_12_frame_roll_match_nudge_protect_undo_redo_and_stale_recheck(self):
        frames = self._build_mixed_roll()
        policy = scan_batch.ProtectionPolicy(protected_frames={'sunset'})

        # 1. Copy & Paste single field (highlight_rolloff) onto day_1 only
        p_paste = scan_batch.propose_batch(
            action='paste',
            targets=[frames['day_1']],
            policy=policy,
            source_scan=frames['in_ref'].scan,
            fields=['highlight_rolloff'],
        )
        self.assertEqual(p_paste[0].outcome, 'changed')
        self.assertEqual(p_paste[0].after_scan.highlight_rolloff, 35.0)
        self.assertEqual(p_paste[0].after_scan.warmth, -0.02)  # untouched

        # 2. Match frozen reference finish onto indoor frames + protected frames (include_output=True)
        ref = frames['in_ref']
        indoor_targets = [frames['in_2'], frames['in_3'], frames['sunset'], frames['silh'],
                          frames['pres'], frames['custom'], frames['locked']]
        p_match = scan_batch.propose_batch(
            action='match_reference',
            targets=indoor_targets,
            policy=policy,
            source_scan=ref.scan,
            source_material=ref.material,
            source_output=ref.output_id,
            include_output=True,
        )
        by_id = {p.frame_id: p for p in p_match}
        self.assertEqual(by_id['in_2'].outcome, 'changed')
        self.assertEqual(by_id['in_2'].after_output, 'kodak_2383')
        self.assertEqual(by_id['in_3'].outcome, 'changed')
        for protected_id in ('sunset', 'silh', 'pres', 'custom', 'locked'):
            self.assertEqual(by_id[protected_id].outcome, 'skipped')

        op_match, stale = scan_batch.apply_proposal(frames, p_match, 'Match indoor reference')
        self.assertEqual(stale, [])
        self.assertIsNotNone(op_match)
        # Source-bound fields preserved on in_2!
        self.assertEqual(frames['in_2'].film_ev, -0.5)
        self.assertEqual(frames['in_2'].crop, (0.1, 0.1, 0.8, 0.8))
        self.assertEqual(frames['in_2'].seed, 202)
        self.assertEqual(frames['in_2'].scan, ref.scan)
        self.assertEqual(frames['in_2'].output_id, 'kodak_2383')

        # 3. Relative nudge (+0.05 warmth) on daylight + protected frames
        day_targets = [frames['day_1'], frames['day_2'], frames['day_3'], frames['day_4'],
                       frames['sunset'], frames['silh'], frames['custom'], frames['locked']]
        p_nudge = scan_batch.propose_batch(
            action='adjust',
            targets=day_targets,
            policy=policy,
            deltas={'warmth': 0.05},
        )
        nudge_by_id = {p.frame_id: p for p in p_nudge}
        self.assertAlmostEqual(nudge_by_id['day_1'].after_scan.warmth, 0.03, places=6)
        self.assertEqual(nudge_by_id['day_1'].outcome, 'changed')
        # day_3 started at +0.58; +0.05 requests +0.63 -> clamped to +0.60 with limited report!
        self.assertEqual(nudge_by_id['day_3'].outcome, 'limited')
        self.assertAlmostEqual(nudge_by_id['day_3'].after_scan.warmth, 0.60, places=6)
        self.assertEqual(len(nudge_by_id['day_3'].limited_fields), 1)
        self.assertAlmostEqual(nudge_by_id['day_3'].limited_fields[0].requested, 0.63, places=6)
        self.assertAlmostEqual(nudge_by_id['day_3'].limited_fields[0].effective, 0.60, places=6)
        # Protected frames untouched
        for pid in ('sunset', 'silh', 'custom', 'locked'):
            self.assertEqual(nudge_by_id[pid].outcome, 'skipped')

        op_nudge, stale = scan_batch.apply_proposal(frames, p_nudge, 'Warmth +0.05')
        self.assertEqual(stale, [])
        self.assertIsNotNone(op_nudge)
        self.assertAlmostEqual(frames['day_1'].scan.warmth, 0.03, places=6)
        self.assertAlmostEqual(frames['day_3'].scan.warmth, 0.60, places=6)

        # 4. Undo daylight nudge in ONE step -> daylight reverts, indoor match remains!
        preserved = scan_batch.undo_batch(frames, op_nudge)
        self.assertEqual(preserved, [])
        self.assertAlmostEqual(frames['day_1'].scan.warmth, -0.02, places=6)
        self.assertAlmostEqual(frames['day_3'].scan.warmth, 0.58, places=6)
        self.assertEqual(frames['in_2'].scan, ref.scan)
        self.assertEqual(frames['in_2'].output_id, 'kodak_2383')

        # 5. Redo daylight nudge in ONE step
        preserved_redo = scan_batch.redo_batch(frames, op_nudge)
        self.assertEqual(preserved_redo, [])
        self.assertAlmostEqual(frames['day_1'].scan.warmth, 0.03, places=6)
        self.assertAlmostEqual(frames['day_3'].scan.warmth, 0.60, places=6)

        # 6. Newer unrelated edit on day_2 is preserved if op_nudge is later undone!
        frames['day_2'] = scan_batch.FrameState(
            'day_2', 'negative', 'portra400', 'endura',
            scan=ScanFinish(warmth=0.05, contrast=44.0), film_ev=-0.4, seed=102,
        )
        preserved_newer = scan_batch.undo_batch(frames, op_nudge)
        self.assertEqual(preserved_newer, ['day_2'])
        self.assertEqual(frames['day_2'].scan.contrast, 44.0)  # newer work kept!
        self.assertAlmostEqual(frames['day_1'].scan.warmth, -0.02, places=6)  # others undone!

        # 7. Stale-revision check blocks apply if target changed during review
        p_stale = scan_batch.propose_batch(
            action='sync', targets=[frames['day_1']], policy=policy,
            source_scan=ScanFinish(contrast=25.0), fields=['contrast'],
        )
        frames['day_1'] = scan_batch.FrameState(
            'day_1', 'negative', 'portra400', 'endura',
            scan=ScanFinish(warmth=-0.02, contrast=99.0), film_ev=0.3, seed=101,
        )
        op_fail, stale_ids = scan_batch.apply_proposal(frames, p_stale, 'Should block')
        self.assertIsNone(op_fail)
        self.assertEqual(stale_ids, ['day_1'])
        self.assertEqual(frames['day_1'].scan.contrast, 99.0)

    def test_cross_family_slide_negative_blocked_and_per_group_protection(self):
        slide_lb = scan_batch.FrameState('s_lb', 'reversal', 'ektachrome100', 'lightbox')
        slide_scan = scan_batch.FrameState('s_sc', 'reversal', 'ektachrome100', 'lab_scan',
                                           scan=ScanFinish(exposure=0.1, warmth=-0.05))
        neg = scan_batch.FrameState('n1', 'negative', 'portra400', 'endura',
                                    scan=ScanFinish(exposure=0.4, warmth=0.15))
        policy = scan_batch.ProtectionPolicy(protected_groups={'s_sc': {'color'}})

        # Cross-family match_reference skips slide when reference is negative
        p_cross = scan_batch.propose_batch(
            action='match_reference',
            targets=[slide_lb, slide_scan],
            policy=policy,
            source_scan=neg.scan,
            source_material='negative',
            source_output='endura',
            include_output=True,
        )
        self.assertEqual(p_cross[0].outcome, 'skipped')
        self.assertEqual(p_cross[1].outcome, 'skipped')

        # Per-group protection allows tone sync while blocking color on s_sc
        p_sync = scan_batch.propose_batch(
            action='sync',
            targets=[slide_scan],
            policy=policy,
            source_scan=ScanFinish(exposure=0.5, warmth=0.20),
            fields=['exposure', 'warmth'],
        )
        self.assertEqual(p_sync[0].outcome, 'changed')
        self.assertAlmostEqual(p_sync[0].after_scan.exposure, 0.5, places=6)
        self.assertAlmostEqual(p_sync[0].after_scan.warmth, -0.05, places=6)
        self.assertIn('warmth', p_sync[0].protected_fields)


if __name__ == '__main__':
    unittest.main()
