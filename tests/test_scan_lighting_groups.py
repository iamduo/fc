"""Milestone 8 tests: lighting-group scene clustering, exceptions, manual split/merge/exclude, Apply/Hold/Abstain, and worker integration."""
from __future__ import annotations

from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image

from filmcomputer import lighting_groups as lg
from filmcomputer.worker import Workspace


class ScanMilestone8LightingGroupsTests(unittest.TestCase):
    def _ev(self, fid: str, *, sw: float = 0.0, st: float = 0.0, conf: float = 0.65,
            support: float = 0.25, spread: float = 0.06, reg: float = 0.05, mixed: bool = False,
            dark: float = 0.05, high: float = 0.02, ev50: float = 0.0,
            sug_w: float = 0.0, sug_t: float = 0.0, sug_rel: bool = True,
            cur_w: float = 0.0, cur_t: float = 0.0, material: str = 'negative',
            output_id: str = 'endura', intent: str = 'auto', locks: tuple[str, ...] = (),
            is_protected: bool = False) -> lg.FrameLightEvidence:
        return lg.FrameLightEvidence(
            frame_id=fid, title=f'{fid}.raf', material=material,
            stock_id='portra400', stock_name='Portra 400',
            output_id=output_id, output_label=output_id,
            scene_warmth=sw, scene_tint=st, confidence=conf, support=support,
            spread=spread, regional_disagreement=reg, edge_disagreement=0.05,
            mixed=mixed, dark_fraction=dark, highlight_fraction=high, ev_p50=ev50,
            suggested_warmth=sug_w, suggested_tint=sug_t, suggest_reliable=sug_rel,
            current_warmth=cur_w, current_tint=cur_t, intent=intent, locks=locks,
            is_protected=is_protected,
        )

    def test_clusters_by_light_not_roll_stock_flags_exceptions_and_applies_conservatively(self):
        # All frames share the SAME roll stock (Portra 400 / Endura) except one alt-output frame:
        # 3 daylight, 3 warm tungsten, 1 mixed-light window+lamp, 1 sunset (low neutrals),
        # 1 silhouette, 1 locked, 1 clipped neon, 1 different output (kodak_2383).
        frames = [
            self._ev('d1', sw=0.02, st=0.01, sug_w=-0.06, sug_t=-0.01, ev50=0.4),
            self._ev('d2', sw=0.04, st=0.00, sug_w=-0.08, sug_t=-0.02, ev50=0.5),
            self._ev('d3', sw=0.01, st=0.02, sug_w=-0.07, sug_t=-0.01, ev50=0.3),
            # Sudden scene jump into tungsten indoor
            self._ev('t1', sw=0.34, st=0.04, sug_w=-0.26, sug_t=-0.04, ev50=-2.1),
            self._ev('t2', sw=0.36, st=0.05, sug_w=-0.28, sug_t=-0.05, ev50=-2.0),
            self._ev('t3', sw=0.32, st=0.03, sug_w=-0.24, sug_t=-0.03, ev50=-2.2),
            # Mixed-light exception inside tungsten range
            self._ev('mix', sw=0.33, st=0.04, mixed=True, reg=0.25, conf=0.0, sug_w=-0.22, sug_rel=False, ev50=-1.8),
            # Protected silhouette & locked edit
            self._ev('sil', sw=0.02, st=0.00, dark=0.60, intent='silhouette', sug_w=-0.07, ev50=-1.5),
            self._ev('lck', sw=0.03, st=0.00, locks=('warmth',), sug_w=-0.07, ev50=0.2),
            # Clipped highlight sample
            self._ev('clp', sw=0.03, st=0.00, high=0.30, sug_w=-0.09, ev50=1.2),
            # Different output on same roll stock
            self._ev('alt', sw=0.35, st=0.04, output_id='kodak_2383', sug_w=-0.25, ev50=-2.0),
        ]

        res = lg.analyze_lighting_groups(frames, source_mode='lighting_group', strength=1.0)
        # Sudden jump flagged at t1 (daylight -> tungsten)
        self.assertIn('t1', res.sudden_boundaries)
        # Daylight and tungsten separated despite identical roll stock!
        by_id = {p.frame_id: p for p in res.proposals}
        self.assertNotEqual(by_id['d1'].group_id, by_id['t1'].group_id)
        self.assertEqual(by_id['d1'].group_id, by_id['d2'].group_id)
        self.assertEqual(by_id['t1'].group_id, by_id['t2'].group_id)

        # Agreeing daylight & tungsten frames get Apply with conservative damping (0.80)
        self.assertEqual(by_id['d1'].status, 'apply')
        self.assertAlmostEqual(by_id['d1'].target_warmth, -0.07 * lg.CONSERVATIVE_DAMPING, places=4)
        self.assertEqual(by_id['t1'].status, 'apply')
        self.assertAlmostEqual(by_id['t1'].target_warmth, -0.26 * lg.CONSERVATIVE_DAMPING, places=4)

        # Exceptions honored with Hold / Abstain (never overwritten!)
        self.assertEqual(by_id['mix'].status, 'abstain')
        self.assertIn('mixed_light', by_id['mix'].exceptions)
        self.assertEqual(by_id['sil'].status, 'hold')
        self.assertIn('protected_intent', by_id['sil'].exceptions)
        self.assertEqual(by_id['lck'].status, 'hold')
        self.assertIn('locked_edit', by_id['lck'].exceptions)
        self.assertEqual(by_id['clp'].status, 'abstain')
        self.assertIn('clipped_samples', by_id['clp'].exceptions)
        # alt is a singleton kodak_2383 group -> abstains (<2 agreeing frames)
        self.assertEqual(by_id['alt'].status, 'abstain')

    def test_balance_sources_strength_refinement_and_manual_split_merge_exclude(self):
        frames = [
            self._ev('f1', sw=0.28, st=0.02, sug_w=-0.20, sug_t=-0.02, cur_w=0.00),
            self._ev('f2', sw=0.30, st=0.02, sug_w=-0.26, sug_t=-0.04, cur_w=0.00),
            self._ev('f3', sw=0.29, st=0.03, sug_w=-0.24, sug_t=-0.03, cur_w=0.10),
        ]
        # 50% strength blends halfway from current warmth
        half = lg.analyze_lighting_groups(frames, source_mode='lighting_group', strength=0.5)
        full = lg.analyze_lighting_groups(frames, source_mode='lighting_group', strength=1.0)
        h1 = {p.frame_id: p for p in half.proposals}['f1']
        u1 = {p.frame_id: p for p in full.proposals}['f1']
        self.assertAlmostEqual(h1.target_warmth, 0.5 * u1.target_warmth, places=5)

        # Optional per-frame refinement nudges f1 slightly toward its own evidence (-0.20 vs group -0.24)
        ref = lg.analyze_lighting_groups(frames, source_mode='lighting_group', strength=1.0, allow_refinement=True)
        r1 = {p.frame_id: p for p in ref.proposals}['f1']
        self.assertGreater(r1.target_warmth, u1.target_warmth)
        self.assertLessEqual(abs(r1.target_warmth - u1.target_warmth), lg.MAX_REFINEMENT_STEP + 1e-6)

        # Manual exclusion holds f3 and recomputes median from f1 & f2 only
        exc = lg.analyze_lighting_groups(frames, excluded_ids={'f3'})
        pe = {p.frame_id: p for p in exc.proposals}
        self.assertEqual(pe['f3'].status, 'hold')
        self.assertEqual(pe['f3'].target_warmth, 0.10)  # untouched

        # Manual split isolates f3 into a singleton group (which abstains for <2 frames)
        split = lg.analyze_lighting_groups(frames, manual_groups=[['f1', 'f2'], ['f3']])
        self.assertEqual(len(split.groups), 2)
        ps = {p.frame_id: p for p in split.proposals}
        self.assertEqual(ps['f1'].status, 'apply')
        self.assertEqual(ps['f3'].status, 'abstain')

        # Reference frame source uses f3's current warmth (+0.10) on f1 & f2
        ref_mode = lg.analyze_lighting_groups(frames, source_mode='reference_frame', reference_id='f3')
        pr = {p.frame_id: p for p in ref_mode.proposals}
        self.assertEqual(pr['f1'].status, 'apply')
        self.assertAlmostEqual(pr['f1'].target_warmth, 0.10, places=5)
        self.assertEqual(pr['f3'].status, 'hold')  # already at +0.10

    def test_worker_lighting_groups_mode_measures_real_images(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # Two neutral-ish warm-cast synthetic photographs
            img_a = root / 'a.png'
            img_b = root / 'b.png'
            rng = np.random.default_rng(7)
            for p in (img_a, img_b):
                base = np.full((64, 64, 3), [168, 146, 118], dtype=np.float32)
                base += rng.normal(0, 12, size=base.shape)
                base[8:28, 8:28] = [195, 175, 145]
                base[36:56, 36:56] = [95, 82, 66]
                Image.fromarray(np.clip(base, 0, 255).astype(np.uint8)).save(p)

            desk = Workspace(root)
            reply = desk.execute({
                'mode': 'lighting_groups',
                'edge': 160,
                'frames': [
                    {'id': 'a', 'title': 'a.png', 'source': str(img_a), 'settings': {'material': 'negative', 'assist': False}},
                    {'id': 'b', 'title': 'b.png', 'source': str(img_b), 'settings': {'material': 'negative', 'assist': False}},
                ],
            })
            self.assertTrue(reply['ok'])
            self.assertEqual(len(reply['evidence']), 2)
            evs = [lg.FrameLightEvidence(**{**row, 'locks': tuple(row['locks'])}) for row in reply['evidence']]
            analysis = lg.analyze_lighting_groups(evs)
            self.assertEqual(len(analysis.groups), 1)
            self.assertEqual(len(analysis.proposals), 2)


if __name__ == '__main__':
    unittest.main()
