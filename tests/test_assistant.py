"""Independent mechanism tests. These tests do not make judgments about taste."""
import json
import unittest
from unittest.mock import patch

import numpy as np

from filmcomputer.assistant import recommend
from filmcomputer.material import forward
from filmcomputer.scene import analyze
from filmcomputer.types import Controls, FIELDS, MATERIALS


ROI = (40/128,.3,48/128,.4)


def ramp():
    y,x = np.mgrid[:100,:128]
    values = .18*np.exp2(3.8*((x+.5)/128-.5)+.5*((y+.5)/100-.5))
    return np.repeat(values[...,None], 3, axis=2)


def backlit():
    photo = ramp()
    photo[30:70,40:88] *= .10
    return photo


def cast():
    photo = ramp()*np.exp2([.11,0,-.11])
    photo[:,32:48] *= [.4,.78,1.03]
    photo[:,96:112] *= [1.23,.82,.55]
    return photo


class EvidenceTest(unittest.TestCase):
    def test_input_validation_and_tiny_roi(self):
        for a in [np.zeros((2,3)),np.zeros((0,2,3)),np.full((3,2,3),np.nan)]:
            with self.assertRaises(ValueError):
                analyze(a)
        for roi in [(0.,0.,1.,2.),(.3,.4,0.,1.),(.5,-.2,.1,.2)]:
            with self.assertRaises(ValueError):
                analyze(ramp(),subject=roi)
        self.assertEqual(analyze(ramp(),subject=(0.,0.,.0001,.0001)).subject_masks[0].sum(),1.)

    def test_analysis_is_a_snapshot(self):
        a = backlit()
        with patch('filmcomputer.faces.detect') as detect:
            s = analyze(a,subject=ROI)
            detect.assert_not_called()
        expected = s.proxy.copy()
        a[:] = 0.
        np.testing.assert_array_equal(expected,s.proxy)
        for values in (s.proxy,s.detail,s.ev,s.center,s.neutrals,s.subject_masks[0]):
            self.assertFalse(values.flags.writeable)
            with self.assertRaises(ValueError):
                values.setflags(write=True)
        self.assertEqual(s.source,'user')
        json.dumps(s.summary(),allow_nan=False)

    def test_expensive_detection_only_once_and_reused_for_ablations(self):
        with patch('filmcomputer.faces.detect', return_value=[(*ROI,.92)]) as detect:
            s = analyze(backlit())
            self.assertEqual(s.source,'face')
            self.assertEqual(len(s.faces),1)
            a = recommend(s,'negative',semantics=True,uncertainty=False)
            b = recommend(s,'negative',semantics=False,uncertainty=False)
            recommend(s,'reversal')
            detect.assert_called_once()
        self.assertEqual(a.diagnostics['subject_source'],'face')
        self.assertEqual(b.diagnostics['subject_source'],'scene')
        self.assertNotEqual(a.delta,b.delta)

    def test_separate_faces_retain_relative_lightness(self):
        photo = backlit()
        with patch('filmcomputer.faces.detect',return_value=[(*ROI,.90),(.76,.30,.20,.40,.86)]):
            s = analyze(photo)
        self.assertEqual(len(s.subject_masks),2)
        r = recommend(s,'negative',uncertainty=False)
        for view in ('before','after'):
            a,b = r.diagnostics[view]['subjects']
            self.assertGreater(b['L']-a['L'],20.)


class SolverTest(unittest.TestCase):
    def setUp(self):
        mock = patch('filmcomputer.faces.detect',return_value=[])
        mock.start()
        self.addCleanup(mock.stop)

    def test_locked_and_inapplicable_controls_stay_zero(self):
        s = analyze(backlit(),subject=ROI)
        base = Controls(.23,-.16,.02,-.01)
        r = recommend(s,'negative',base=base,locks=('film_ev','tint'))
        self.assertEqual(r.delta.film_ev,0.)
        self.assertEqual(r.delta.tint,0.)
        self.assertEqual(base,Controls(.23,-.16,.02,-.01))
        for material in MATERIALS:
            held = recommend(s,material,locks=FIELDS)
            self.assertEqual(held.delta,Controls())
            self.assertEqual(held.status,'hold')
            if material!='negative':
                self.assertEqual(recommend(s,material).delta.print_ev,0.)
        for kwargs in (dict(locks=['unknown']),dict(method='unknown'),dict(intent='unknown')):
            with self.assertRaises(ValueError):
                recommend(s,'negative',**kwargs)

    def test_real_forward_exposure_sweep(self):
        s = analyze(backlit(),subject=ROI)
        for material in MATERIALS:
            with self.subTest(material=material):
                a = recommend(s,material)
                b = recommend(s,material)
                self.assertEqual(a.as_dict(),b.as_dict())
                self.assertEqual(a.status,'apply')
                self.assertGreater(a.gain,0.)
                self.assertLess(a.risk,1.)
                self.assertEqual(len(a.diagnostics['alternatives']),0 if material=='neutral' else 2)
                before = a.diagnostics['before']['subjects'][0]
                after = a.diagnostics['after']['subjects'][0]
                self.assertGreater(after['L'],before['L'])
                self.assertGreater(after['separation'],before['separation'])
                self.assertAlmostEqual(a.gain,a.diagnostics['baseline_loss']-a.diagnostics['candidate_loss'])
                for k,v in a.delta.as_dict().items():
                    self.assertLessEqual(abs(v),a.diagnostics['bounds'][k])
                self.assertEqual(set(a.diagnostics['candidate_terms']),{'subject','headroom','color','regularization'})
                json.dumps(a.as_dict(),allow_nan=False)

    def test_stock_awareness_ablation_has_one_shared_meter(self):
        s = analyze(backlit(),subject=ROI)
        baseline = [recommend(s,m,stock_aware=False).delta for m in MATERIALS]
        self.assertEqual(len(set(baseline)),1)
        informed = [recommend(s,m).delta for m in MATERIALS]
        self.assertGreater(len(set(informed)),1)

    def test_hybrid_refinement_preserves_the_best_grid_candidate(self):
        s = analyze(backlit(),subject=ROI)
        for m in MATERIALS:
            with self.subTest(material=m):
                grid,gradient,hybrid = [recommend(s,m,method=k,uncertainty=False)
                                         for k in ('grid','gradient','hybrid')]
                self.assertGreaterEqual(hybrid.gain,grid.gain)
                self.assertGreaterEqual(gradient.gain,0.)
                self.assertGreaterEqual(hybrid.diagnostics['evaluations'],grid.diagnostics['evaluations'])

    def test_compensating_exposure_is_challenged_by_a_simpler_print(self):
        # A deep subject beside a bright textured strip creates a second
        # optimum on the joint exposure path. The starting exposure must
        # be compared with a refined print-only solution.
        photo = ramp()
        photo[30:70,40:88] *= .045
        photo[:,106:] *= 2**1.1
        scene = analyze(photo,subject=ROI)
        combined = recommend(scene,'negative',uncertainty=False)
        nominal = recommend(scene,'negative',locks=('film_ev',),uncertainty=False)
        self.assertEqual(combined.status,'apply')
        self.assertEqual(combined.delta,nominal.delta)
        self.assertEqual(combined.diagnostics['hold_reason'],'nominal-film tie-break')
        self.assertGreater(combined.gain,combined.diagnostics['full_gain'])
        self.assertAlmostEqual(combined.gain,nominal.gain)

    def test_automatic_abstention_is_distinct_from_confident_zero(self):
        dark = np.full_like(ramp(),.004)
        dark[:18] = 1.85
        for rgb in (dark,ramp()*8.,np.full_like(ramp(),.18),np.zeros_like(ramp())):
            a = recommend(analyze(rgb),'negative')
            self.assertTrue(a.abstained)
            self.assertEqual(a.delta,Controls())
        self.assertEqual(recommend(analyze(ramp()),'neutral').status,'hold')
        for intent in ('preserve','silhouette'):
            r = recommend(analyze(dark),'negative',intent=intent)
            self.assertEqual((r.status,r.delta),('hold',Controls()))
            self.assertEqual(r.diagnostics['evaluations'],0)

    def test_explicit_key_cannot_be_undone(self):
        for m in MATERIALS:
            for intent,image in [('low-key',backlit()),('high-key',ramp()*5)]:
                r = recommend(analyze(image,subject=ROI),m,intent=intent)
                before = r.diagnostics['before']['subjects'][0]['L']
                after = r.diagnostics['after']['subjects'][0]['L']
                if intent=='low-key':
                    self.assertLessEqual(after-before,1.)
                else:
                    self.assertLessEqual(before-after,1.)

    def test_mixed_light_blocks_filters_but_clear_consensus_allows_partial_balance(self):
        mixed = ramp()
        mixed[:,:64] *= [1.15,1.,.94]
        mixed[:,64:] *= [.95,1.,1.12]
        s = analyze(mixed)
        self.assertTrue(s.color.mixed)
        r = recommend(s,'negative')
        self.assertEqual(r.diagnostics['bounds']['warmth'],0.)
        self.assertEqual(r.diagnostics['bounds']['tint'],0.)
        warm = analyze(cast())
        r = recommend(warm,'neutral')
        self.assertLess(r.delta.warmth,0.)
        self.assertGreater(r.delta.warmth,-warm.color.warmth)

    def test_uncertainty_changes_decisions_only_if_control_is_unstable(self):
        # Artificial response perturbation isolates the selective predictor.
        # The ordinary integration test above uses all three real spectra.
        s = analyze(backlit(),subject=ROI)
        def perturbed(rgb,material,controls,*,spectrum):
            return forward(rgb*(8. if spectrum==2 else 1.),material,controls,spectrum=0)
        with patch('filmcomputer.assistant.forward',side_effect=perturbed):
            direct = recommend(s,'reversal',uncertainty=False)
            guarded = recommend(s,'reversal')
        self.assertEqual(direct.status,'apply')
        self.assertTrue(guarded.abstained)
        self.assertGreaterEqual(guarded.risk,1.)
        self.assertEqual(guarded.delta,Controls())
        self.assertEqual(len(guarded.diagnostics['alternatives']),2)


if __name__=='__main__':
    unittest.main()
