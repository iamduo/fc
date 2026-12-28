"""Milestone 4 tests: four negative outputs synchronized comparison (frozen development,
per-output finishes, Lab Scan M single-pass, virtual negatives, tungsten/filters/crop, replay)
plus Experimental Dye Study controls (Dye saturation, Purity, Overlap) & gray-axis verification."""
from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import colour
import numpy as np

from filmcomputer import catalog, metal, papers, preview, scan, scan_render, scan_tools, spectra, stock_lab
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Recipe, Settings, export, freeze
from filmcomputer.photo import Photo, load, write_image
from filmcomputer.types import Controls
from filmcomputer.worker import Workspace


class ScanMilestone4Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder = Path(cls.tmp.name)
        # Neutral 9-step gray wedge + skin + saturated red/yellow/green/blue patches
        img = np.zeros((96, 144, 3), dtype=np.float32)
        steps = np.geomspace(0.015, 0.85, 9, dtype=np.float32)
        for i, v in enumerate(steps):
            img[:32, i * 16:(i + 1) * 16] = v
        img[32:64, :36] = np.array([0.46, 0.28, 0.20], 'f')   # Skin
        img[32:64, 36:72] = np.array([0.62, 0.08, 0.06], 'f') # Red
        img[32:64, 72:108] = np.array([0.65, 0.52, 0.07], 'f')# Yellow
        img[32:64, 108:] = np.array([0.11, 0.38, 0.10], 'f')  # Green
        img[64:, :72] = np.array([0.10, 0.26, 0.62], 'f')     # Blue
        img[64:, 72:] = np.array([0.42, 0.12, 0.45], 'f')     # Magenta
        cls.src = cls.folder / 'neg_chart.png'
        write_image(cls.src, img)
        cls.photo = load(cls.src)
        cls.room = Darkroom(cls.photo)

    def test_develop_output_finish_exposure_directions(self):
        # The three exposure labels refer to different stages of one image.
        # Unclipped middle gray makes the post-output digital gain measurable.
        photo = replace(self.photo, rgb=np.full_like(self.photo.rgb, 0.18))
        room = Darkroom(photo)
        for code in papers.CODES:
            with self.subTest(output=code):
                base = Settings('negative', False, finish=PLAIN,
                                paper=None if code == 'endura' else code)

                def render(**changes):
                    return room.resolve(replace(base, **changes)).render(photo, accelerated=True)

                original = render()
                film = render(manual=Controls(film_ev=0.5))
                output = render(manual=Controls(print_ev=0.5))
                digital = render(scan=scan.ScanFinish(exposure=0.5))
                self.assertTrue(np.all(film > original))
                self.assertTrue(np.all(output < original))
                np.testing.assert_allclose(digital, original * np.sqrt(2), rtol=3e-4, atol=3e-5)

    def test_four_negative_outputs_with_scan_parity_and_v2_replay(self):
        fin = scan.ScanFinish(
            exposure=0.20, midtones=16.0, contrast=14.0, highlights=-20.0,
            warmth=0.05, tint=-0.03, saturation=108.0, shadows_warmth=0.12,
        )
        for pcode in papers.CODES:
            with self.subTest(paper=pcode):
                cfg = Settings(
                    'negative', True, negative_stock='portra400',
                    paper=None if pcode == 'endura' else pcode,
                    manual=Controls(0.15, 0.25, 0.04, -0.02), locks=('film_ev',),
                    lens_filter='81A', crop=(0.08, 0.08, 0.84, 0.84),
                    finish=Finish(0.7, 0.6, 0.8, 36.0, 55), scan=fin,
                )
                rec = self.room.resolve(cfg)
                data = rec.as_dict()
                self.assertEqual(data['schema'], 'filmcomputer.photo.2')
                self.assertEqual(data['scan']['output'], pcode)
                parsed = Recipe.parse(json.loads(freeze(data)))
                self.assertEqual(parsed, rec)

                ref = rec.render(self.photo, accelerated=False)
                acc = rec.render(self.photo, accelerated=True)
                self.assertTrue(np.all(np.isfinite(ref)))
                self.assertTrue(np.all(np.isfinite(acc)))
                tol = 0.015 if papers.is_scanner(pcode) else 0.006
                np.testing.assert_allclose(acc, ref, atol=tol, rtol=0)

                if metal.available():
                    gpu, backend = preview.render(rec, self.photo, False, lambda: None)
                    self.assertEqual(backend, 'metal')
                    full_acc = rec.full_frame(self.photo, accelerated=True)
                    np.testing.assert_allclose(gpu, full_acc, atol=2.5e-4, rtol=0)

                # Positive paper EV keeps its existing darkening behavior on paper
                darker_cfg = replace(cfg, manual=Controls(0.15, 1.0, 0.04, -0.02), assist=False)
                lighter_cfg = replace(cfg, manual=Controls(0.15, -0.5, 0.04, -0.02), assist=False)
                im_dark = self.room.resolve(darker_cfg).render(self.photo, accelerated=True)
                im_light = self.room.resolve(lighter_cfg).render(self.photo, accelerated=True)
                if not papers.is_scanner(pcode):
                    self.assertLess(float(im_dark.mean()), float(im_light.mean()))

    def test_virtual_negative_and_tungsten_with_scan_and_alt_papers(self):
        fin = scan.ScanFinish(exposure=-0.15, midtones=22.0, warmth=-0.04, saturation=112.0)
        # Virtual negative on Kodak 2383
        virt = stock_lab.VirtualStock.draft('negative', {'g.contrast': 10.0, 'r.dye': -6.0})
        vcfg = Settings('negative', False, negative_stock='portra400', paper='kodak_2383',
                        virtual=virt, scan=fin)
        vrec = self.room.resolve(vcfg)
        self.assertEqual(Recipe.parse(json.loads(freeze(vrec.as_dict()))), vrec)
        vref = vrec.render(self.photo, accelerated=False)
        vacc = vrec.render(self.photo, accelerated=True)
        np.testing.assert_allclose(vacc, vref, atol=0.008, rtol=0)

        # CineStill 800T tungsten (Lab Timing & One-light + 85B) across outputs
        raw_t = Photo(Path('tungsten.dng'), 't' * 64, self.photo.rgb.copy(),
                      {'latitude': 'raw', 'daylight_gate': True, 'scene_wb': [1.22, 0.96, 0.47]}, 0.0)
        rm_t = Darkroom(raw_t)
        for one_light, flt, pcode in ((False, None, 'crystal_archive'), (True, '85B', 'lab_scan_m')):
            tcfg = Settings('negative', False, negative_stock='cinestill800t',
                            one_light=one_light, lens_filter=flt, paper=pcode, scan=fin)
            trec = rm_t.resolve(tcfg)
            self.assertEqual(Recipe.parse(json.loads(freeze(trec.as_dict()))), trec)
            tout = trec.render(raw_t, accelerated=True)
            self.assertTrue(np.all(np.isfinite(tout)))

    def test_worker_scan_outputs_frozen_development_same_and_saved_modes(self):
        desk = Workspace(self.folder)
        cfg = Settings('negative', True, negative_stock='portra400', manual=Controls(0.1, 0.2, 0.0, 0.0))
        saved_rec = self.room.resolve(cfg).as_dict()
        draft_scan = scan.ScanFinish(midtones=25.0, contrast=15.0).as_flat_dict()
        ca_saved = scan.ScanFinish(warmth=0.18, saturation=120.0).as_flat_dict()

        with patch.object(Darkroom, 'resolve', side_effect=AssertionError('Output preview must hold frozen decision')):
            # Same settings mode
            r_same = desk.execute(dict(
                source=str(self.src), mode='scan_outputs', compare_mode='same', edge=256,
                linear_surface=True,
                settings=dict(saved_rec['settings'], scan=draft_scan),
                frozen=saved_rec,
            ))
            self.assertEqual(len(r_same['paths']), 4)
            self.assertEqual([o['code'] for o in r_same['outputs']], list(papers.CODES))
            # All 4 tiles share the exact same frozen print_ev
            evs = {o['print_ev'] for o in r_same['outputs']}
            self.assertEqual(len(evs), 1)
            self.assertTrue(r_same['outputs'][0]['is_native'])

            # Saved finishes mode differs on Crystal Archive where saved finish was supplied
            r_saved = desk.execute(dict(
                source=str(self.src), mode='scan_outputs', compare_mode='saved', edge=256,
                linear_surface=True,
                settings=saved_rec['settings'],
                saved_scans={'crystal_archive': ca_saved},
                frozen=saved_rec,
            ))
            self.assertEqual(len(r_saved['paths']), 4)
            self.assertTrue(r_saved['outputs'][1]['has_saved'])
            self.assertFalse(r_saved['outputs'][2]['has_saved'])

    def test_scan_paper_previews_and_commit_preserve_validated_entry_decision(self):
        desk = Workspace(self.folder)
        cfg = Settings('negative', True, manual=Controls(.2, .12, 0., 0.),
                       locks=('film_ev',), crop=(.1, .2, .7, .65),
                       scan=scan.ScanFinish(contrast=11.))
        saved = self.room.resolve(cfg).as_dict()
        draft = scan.ScanFinish(midtones=17.).as_flat_dict()
        req = dict(source=str(self.src), settings=dict(saved['settings'], scan=draft),
                   frozen=saved, linear_surface=True, edge=256)
        with patch.object(Darkroom, 'resolve', side_effect=AssertionError('Scan must not re-meter')):
            grid = desk.execute(dict(req, mode='scan_outputs', freeze_scan_outputs=True))
            self.assertEqual(set(grid['scan_decisions']), set(papers.CODES))
            tiles = {out['code']: Path(path).read_bytes() for out, path in zip(grid['outputs'], grid['paths'])}
            for paper, frozen in grid['scan_decisions'].items():
                with self.subTest(paper=paper):
                    parsed = Recipe.parse(frozen)
                    self.assertEqual(parsed.settings.scan_output, paper)
                    self.assertEqual(frozen['resolved'], saved['resolved'])
                    self.assertEqual(frozen['evidence'], saved['evidence'])
                    self.assertIsNone(parsed.settings.scan)
                    for extra in (dict(scan_paper=paper),
                                  dict(settings=dict(frozen['settings'], scan=draft), frozen=frozen)):
                        result = desk.execute(dict(req, mode='current', freeze_decision=True, **extra))
                        self.assertEqual(Path(result['paths'][0]).read_bytes(), tiles[paper])
                        restored = Recipe.parse(result['frozen'])
                        self.assertEqual(restored.settings.scan_output, paper)
                        self.assertEqual(restored.settings.scan.midtones, 17.)
            for command in (dict(mode='scan_sample_neutral'), dict(mode='scan_suggest_balance'),
                            dict(mode='detail', viewport=[64, 64]),
                            dict(mode='scan_scale', axis='midtones', stops=[-20, 0, 20, 40, 60])):
                result = desk.execute(dict(req, scan_paper='kodak_2383', **command))
                self.assertEqual(result['scan_output'], 'kodak_2383')
                self.assertEqual(result['resolved'], saved['resolved'])
            with self.assertRaisesRegex(ValueError, 'Invalid Scan preview output'):
                desk.execute(dict(req, mode='current', scan_paper='lab_scan'))
            # A preview output must never authorize changing the underlying
            # paper or development settings in a frozen decision.
            for change in (dict(paper='crystal_archive'), dict(manual={'film_ev': 1.2})):
                with self.assertRaisesRegex(ValueError, 'Settings differ'):
                    desk.execute(dict(req, mode='current', scan_paper='lab_scan_m',
                                      settings=dict(req['settings'], **change)))

    def test_experimental_dye_controls_zero_restoration_bounds_and_gray_axis(self):
        axes = stock_lab.axes('negative')
        # Zero returns exact empty delta -> identical parent stock
        self.assertEqual(scan_tools.dye_study_deltas(0, 0, 0, axes=axes), {})

        base_cfg = Settings('negative', False, negative_stock='portra400', finish=PLAIN)
        parent_img = self.room.resolve(base_cfg).render(self.photo, accelerated=False)

        for name, kw in (
            ('dye_saturation', dict(dye_saturation=60.0)),
            ('purity', dict(purity=60.0)),
            ('overlap', dict(overlap=60.0)),
        ):
            with self.subTest(control=name):
                deltas = scan_tools.dye_study_deltas(**kw, axes=axes)
                self.assertTrue(len(deltas) > 0)
                draft = stock_lab.VirtualStock.draft('negative', deltas)
                vrec = self.room.resolve(replace(base_cfg, virtual=draft))
                vimg = vrec.render(self.photo, accelerated=False)
                self.assertTrue(np.all(np.isfinite(vimg)))
                # Visible effect on saturated patches
                self.assertGreater(float(np.max(np.abs(vimg[32:, :] - parent_img[32:, :]))), 0.01)
                # Gray wedge remains well-behaved (no inversion on neutral 9-step wedge)
                wedge_y = np.array([float((vimg[16, i * 16 + 8]) @ scan.LUMA) for i in range(9)])
                self.assertTrue(np.all(np.diff(wedge_y) > 0), f'Neutral wedge inverted for {name}: {wedge_y}')
                # Exact parent restoration at zero
                restored = stock_lab.VirtualStock.draft('negative', scan_tools.dye_study_deltas(0, 0, 0, axes=axes))
                rimg = self.room.resolve(replace(base_cfg, virtual=restored)).render(self.photo, accelerated=False)
                np.testing.assert_allclose(rimg, parent_img, atol=1e-6, rtol=0)


if __name__ == '__main__':
    unittest.main()
