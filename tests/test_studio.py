"""The desktop and command-line paths must share decisions, files and bounds."""
import json
import tempfile
from pathlib import Path
from unittest import TestCase
from unittest.mock import patch
import numpy as np
from filmcomputer.photo import write_image,load,sha256,resize
from filmcomputer.worker import Workspace
from filmcomputer.darkroom import Darkroom,Settings,Recipe,export
from filmcomputer.strips import exposure_choices
from filmcomputer.types import Controls

class StudioTest(TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)
        rng=np.random.default_rng(47)
        frame=rng.uniform(.4,.85,(172,231,3)).astype('f')
        frame[12:105,53:128]*=.01
        self.src=self.root/'16-bit.png'
        write_image(self.src,frame)
        self.room=Darkroom(load(self.src))
        self.cfg=Settings(subject=(.27,.1,.22,.3),manual=Controls(.1,-.05,.09,.02))

    def test_user_only_strip_selection(self):
        scene=self.room.scene(self.cfg.subject)
        r=self.room.resolve(self.cfg)
        samples=list(exposure_choices(scene,r))
        self.assertEqual(samples[0][0],0)
        self.assertTrue(samples[-1][0]>=1)
        for ev,alt in samples:
            self.assertEqual(alt.suggested,r.suggested)
            self.assertAlmostEqual(alt.final.film_ev-r.final.film_ev,ev)
            self.assertEqual(alt.final.vector()[1:],r.final.vector()[1:])
        self.assertLessEqual(max(q[0] for q in exposure_choices(scene,r,True)),.50)
        locked=self.room.resolve(Settings(locks=('film_ev',),subject=self.cfg.subject))
        with self.assertRaises(ValueError):list(exposure_choices(scene,locked))
        self.assertEqual(r.settings.manual,self.cfg.manual)

    def test_print_without_sidecar(self):
        path = self.root/'solo.jpg'
        Workspace(self.root).execute(dict(source=str(self.src), mode='export', settings={},
                                          target=str(path), sidecar=False))
        self.assertTrue(path.exists())
        self.assertFalse(Path(str(path)+'.film.json').exists())

    def test_stock_sheet_keeps_live_recipe(self):
        desk = Workspace(self.root)
        req = dict(source=str(self.src), settings=self.room.resolve(self.cfg).as_dict()['settings'])
        desk.execute(req)
        before = desk.last
        reply = desk.execute(dict(req, mode='films', stocks=[
            dict(material='negative'), dict(material='reversal', slide_stock='provia100f'),
            dict(material='original'), dict(material='neutral')]))
        self.assertEqual(len(reply['paths']), 4)
        self.assertIs(desk.last, before)

    def test_explicit_ranges_and_intervals(self):
        desk = Workspace(self.root)
        req = dict(source=str(self.src), settings=self.room.resolve(self.cfg).as_dict()['settings'])
        for stops in ([-3.,-1.5,0.,1.5,3.], [-1.,-.5,0.,.5,1.]):
            reply = desk.execute(dict(req, mode='scale', axis='film_ev', stops=stops))
            self.assertEqual([s['value'] for s in reply['scale']], stops)
        for step in (1/3, .5, 1.):
            reply = desk.execute(dict(req, mode='strips', interval=step))
            self.assertEqual([s['delta'] for s in reply['strips']], [-step, 0., step])
        for invalid in ([0.]*5, [-4,-2,0,2,4], [0,1]):
            with self.assertRaises(ValueError):
                desk.execute(dict(req, mode='scale', axis='film_ev', stops=invalid))

    def test_scale_matches_committed_edits(self):
        desk = Workspace(self.root)
        cfg = self.room.resolve(self.cfg).as_dict()['settings']
        req = dict(source=str(self.src), settings=cfg, linear_surface=True)
        for axis, step in [('film_ev', .5), ('print_ev', .5), ('warmth', .1), ('tint', .05)]:
            current = Path(desk.execute(req)['paths'][0]).read_bytes()
            prior = desk.last
            reply = desk.execute(dict(req, mode='scale', axis=axis))
            self.assertIs(desk.last, prior)
            rows = reply['scale']
            self.assertEqual([r['delta'] for r in rows], [-2*step, -step, 0, step, 2*step])
            frames = [Path(p).read_bytes() for p in reply['paths']]
            self.assertEqual(current, frames[2])
            self.assertNotEqual(frames[0], frames[4])
            for i in [0, 4]:
                edited = prior.as_dict()['settings']
                edited['manual'][axis] = rows[i]['value']
                committed = desk.execute(dict(req, settings=edited))
                self.assertEqual(Path(committed['paths'][0]).read_bytes(), frames[i])

    def test_scale_limits_locks_and_positive_materials(self):
        desk = Workspace(self.root)
        for axis, limit in [('film_ev', 3), ('print_ev', 2), ('warmth', .6), ('tint', .45)]:
            for direction in [-1, 1]:
                settings = dict(assist=False, manual={axis: direction*limit}, locks=[axis])
                reply = desk.execute(dict(source=str(self.src), mode='scale', axis=axis,
                                          settings=settings, linear_surface=True))
                values = [item['value'] for item in reply['scale']]
                self.assertEqual(len(set(values)), 5)
                self.assertEqual(values, sorted(values))
                self.assertIn(direction*limit, values)
                self.assertTrue(all(-limit <= value <= limit for value in values))
        for axis in ['print_ev', 'unknown']:
            with self.assertRaises(ValueError):
                desk.execute(dict(source=str(self.src), mode='scale', axis=axis, settings={'material':'reversal'}))

    def test_scale_and_history_preserve_loaded_recipe_on_export(self):
        # Use the same ICC creation time in both files. Crossing a wall-clock
        # second otherwise changes the TIFF checksum even for identical pixels.
        from PIL import ImageCms
        self.enterContext(patch.object(ImageCms, 'createProfile', return_value=ImageCms.createProfile('sRGB')))
        desk = Workspace(self.root)
        req = dict(source=str(self.src), linear_surface=True)
        source = self.root/'initial.tif'
        export(self.room.resolve(self.cfg), self.room.photo, source, accelerated=True)
        loaded = desk.execute(dict(req, mode='load', recipe=str(source)+'.film.json'))
        req.update(settings=loaded['settings'], frozen=loaded['frozen'])
        desk.execute(dict(req, mode='scale', axis='film_ev'))
        desk.execute(dict(source=str(self.src), settings={'material':'original'}))
        restored = desk.execute(req)
        self.assertEqual(loaded['resolved'], restored['resolved'])
        target = self.root/'restored.tif'
        desk.execute(dict(req, mode='export', accelerated=True, target=str(target)))
        self.assertEqual(sha256(source), sha256(target))
        exported = json.loads(Path(str(target)+'.film.json').read_text())
        self.assertEqual(loaded['frozen']['resolved'], exported['resolved'])
        with self.assertRaises(ValueError):
            desk.execute(dict(req, settings={'material':'neutral'}))

    @patch('filmcomputer.metal.available', lambda: False)
    def test_native_linear_transfer(self):
        room=Workspace(self.root)
        req={'source':str(self.src),'mode':'current','linear_surface':True,
             'settings':{'subject':[.27,.1,.22,.3],'assist':False}}
        res=room.execute(req)
        self.assertEqual(res['surface_sizes'],[[231,172]])
        surface=np.fromfile(res['paths'][0],dtype='<u2').reshape((172,231,4))
        self.assertTrue((surface[...,3]==65535).all())
        self.assertTrue(res['preview_accelerated'])
        expected=room.last.render(room.room.photo,accelerated=True)
        np.testing.assert_allclose(surface[:,:,:3]/65535,expected,atol=1/65535,rtol=0)
        self.assertEqual(room.room.photo.info['decoder'],'OIIO 16-bit sRGB')

    @patch('filmcomputer.metal.available', lambda: False)
    def test_settled_downsamples_after_developing(self):
        room=Workspace(self.root)
        rgb=np.random.default_rng(9).random((292,383,3),dtype='f')
        src=self.root/'noisy.png'
        write_image(src,rgb)
        req={'source':str(src),'mode':'current','edge':240,'linear_surface':True,
             'settings':{'assist':False}}
        draft=room.execute(req)
        proxy=np.fromfile(draft['paths'][0],dtype='<u2')
        res=room.execute(dict(req,settled=True))
        self.assertEqual(res['resolved'],draft['resolved'])
        self.assertTrue(res['settled'])
        surface=np.fromfile(res['paths'][0],dtype='<u2')
        self.assertFalse(np.array_equal(proxy,surface))
        expected=resize(room.last.render(room.full,accelerated=True),240)
        np.testing.assert_allclose(surface.reshape(-1,4)[:,:3]/65535,
                  expected.reshape(-1,3).clip(0,1),atol=1/65535,rtol=0)

    def test_single_decode_preserves_both_resolutions(self):
        for edge in (96,1440):
            working,native=load(self.src,edge=edge,anchor=.6,with_native=True)
            self.assertFalse(working.rgb.flags.writeable or native.rgb.flags.writeable)
            np.testing.assert_array_equal(working.rgb,load(self.src,edge=edge,anchor=.6).rgb)
            np.testing.assert_array_equal(native.rgb,load(self.src,edge=0,anchor=.6).rgb)
            self.assertEqual(working is native,edge==1440)

    @patch('filmcomputer.metal.available', lambda: False)
    def test_no_compiler_fallback(self):
        for choice in ({}, {'area_grain':False}, {'stock_grain':True}):
            with self.subTest(settings=choice), patch('filmcomputer.fast._library',side_effect=RuntimeError("compiler unavailable")):
                desk=Workspace(self.root)
                settings=dict(material='reversal',assist=False,**choice)
                d=desk.execute({'source':str(self.src),'settings':settings})
                self.assertFalse(d['preview_accelerated'])
                self.assertTrue(Path(d['paths'][0]).exists())

    def test_fast_replay(self):
        out=self.root/'accelerated.png'
        r=self.room.resolve(self.cfg)
        export(r,self.room.photo,out,accelerated=True)
        data=json.loads((self.root/'accelerated.png.film.json').read_text())
        self.assertTrue(data['export']['accelerated'])
        self.assertNotEqual(data['export']['implementation_sha256'],r.model)
        again=Recipe.parse(data)
        dst=self.root/'second.png'
        export(again,self.room.photo,dst,accelerated=data['export']['accelerated'])
        self.assertEqual(sha256(out),sha256(dst))

    def test_different_recipe_refused(self):
        out=self.root/'custom.png'
        r=self.room.resolve(self.cfg)
        export(r,self.room.photo,out)
        with self.assertRaises(ValueError):
            Workspace(self.root).execute({'source':str(out),'recipe':str(out)+'.film.json','mode':'load'})

    def test_accelerated_jpeg_export_caches_native_and_replays(self):
        from PIL import ImageCms
        self.enterContext(patch.object(ImageCms, 'createProfile', return_value=ImageCms.createProfile('sRGB')))
        large = self.root/'large.png'
        write_image(large, np.random.default_rng(51).uniform(.05, .9, (320, 480, 3)).astype('f'))
        desk = Workspace(self.root)
        # Open via contact sheet (with_native=False) so self.full starts as None.
        desk.execute(dict(source=str(large), mode='current', contact=True, edge=240, settings=dict(assist=False)))
        self.assertIsNone(desk.full)
        out1 = self.root/'fast-1.jpg'
        out2 = self.root/'fast-2.jpg'
        reply = desk.execute(dict(source=str(large), mode='export', settings=dict(assist=False),
                                  target=str(out1), accelerated=True))
        self.assertTrue(reply['export']['accelerated'])
        self.assertIsNotNone(desk.full)
        self.assertEqual(desk.full.rgb.shape[:2], (320, 480))
        saved = json.loads(Path(str(out1)+'.film.json').read_text())
        self.assertTrue(saved['export']['accelerated'])
        # Second export reuses cached native decode without reloading from disk.
        with patch('filmcomputer.darkroom.load', side_effect=AssertionError('unexpected native reload')):
            desk.execute(dict(source=str(large), mode='export', settings=dict(assist=False),
                              target=str(out2), accelerated=True))
        self.assertEqual(sha256(out1), sha256(out2))
