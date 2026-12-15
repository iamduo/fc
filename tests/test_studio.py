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

    def test_no_compiler_fallback(self):
        with patch('filmcomputer.fast.render',side_effect=RuntimeError("compiler unavailable")):
            desk=Workspace(self.root)
            d=desk.execute({'source':str(self.src),'settings':{'assist':False}})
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
