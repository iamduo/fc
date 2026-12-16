from dataclasses import replace
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image, ImageCms
import OpenImageIO as oiio
from filmcomputer.types import Controls, MATERIALS
from filmcomputer.photo import load, sha256, meter_ev, write_image, encode_srgb, decode_srgb
from filmcomputer.darkroom import Recipe, Darkroom, Settings, Finish, PLAIN, export, freeze
from filmcomputer.detail import native_crop
from filmcomputer.worker import Workspace

class Integration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp=TemporaryDirectory()
        cls.tmp=Path(cls.temp.name)
        a=np.random.default_rng(13).uniform(.1,.9,(317,483,3)).astype('f')
        a*=np.linspace(.001,1.,a.shape[1]).astype('f')[None,:,None]
        cls.path=cls.tmp/'image.png'
        write_image(cls.path,a)
        cls.photo=load(cls.path)
        cls.room=Darkroom(cls.photo)
    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_crop_replay_and_inspection(self):
        crop=(.25,.125,.5,.5)
        base=self.room.resolve(Settings(assist=False))
        recipe=self.room.resolve(replace(base.settings,crop=crop))
        replay=Recipe.parse(json.loads(freeze(recipe.as_dict())))
        self.assertEqual(replay,recipe)
        self.assertNotIn('crop',base.as_dict()['settings'])
        for accelerated in (False,True):
            full=base.render(self.photo,accelerated=accelerated)
            result=replay.render(self.photo,accelerated=accelerated)
            np.testing.assert_array_equal(result,full[40:199,121:363])
        worker=Workspace(self.tmp)
        req=dict(source=str(self.path),settings=recipe.as_dict()['settings'],linear_surface=True)
        self.assertEqual(worker.execute(req)['surface_sizes'],[[242,159]])
        self.assertEqual(worker.execute(dict(req,uncropped=True))['surface_sizes'],[[483,317]])
        detail=worker.execute(dict(req,mode='detail',viewport=[40,30],point=[0,0]))
        self.assertEqual(detail['region'],[0,0,40,30])
        tile=np.fromfile(detail['paths'][0],dtype='<u2').reshape(30,40,4)
        expected=recipe.render(self.photo)[:30,:40]
        np.testing.assert_allclose(tile[:,:,:3],np.rint(np.clip(expected,0,1)*65535),atol=1)
        path=self.tmp/'cropped.tif'
        worker.execute(dict(req,mode='export',target=str(path)))
        with Image.open(path) as image:self.assertEqual(image.size,(242,159))
        loaded=worker.execute(dict(req,mode='load',recipe=str(path)+'.film.json'))
        self.assertEqual(loaded['settings']['crop'],crop)
        for bad in ([0,0,0,1],[0,0,1],[0.5,0,1,1],[0,0,True,1]):
            with self.assertRaises(ValueError):Settings.parse(dict(crop=bad))

    def test_controls_round_trip(self):
        manual=Controls(.3,.24,.055,-.09)
        cfg=Settings(subject=(.4,.2,.25,.4),manual=manual,locks=('warmth','film_ev'))
        for m in MATERIALS:
            r=self.room.resolve(replace(cfg,material=m))
            self.assertEqual(r.final.warmth,manual.warmth)
            self.assertEqual(r.final.film_ev,.3)
            if m!='negative':self.assertEqual(r.final.print_ev,0.)
            self.assertEqual(r.settings.manual,manual)
            self.assertEqual(Recipe.parse(json.loads(freeze(r.as_dict()))),r)
        self.assertIs(self.room.scene(cfg.subject),self.room.scene(cfg.subject))

    def test_manual_deltas_do_not_cause_automatic_counteredit(self):
        cfg=Settings(intent='portrait',subject=(.12,.3,.2,.2))
        r=self.room.resolve(cfg)
        manual=Controls(.22,-.12,-.1,.01)
        second=self.room.resolve(replace(cfg,manual=manual))
        self.assertEqual(second.suggested,r.suggested)
        self.assertEqual(second.final,r.suggested+manual)
        for intent in ['preserve','silhouette']:
            self.assertEqual(self.room.resolve(replace(cfg,intent=intent,manual=manual)).final,manual)

    def test_native_crops_match_original_grain_and_edges(self):
        for m in MATERIALS:
            cfg=Settings(m,False,manual=Controls(.45,-.03,.11,-.08),finish=Finish(.9,.8,1.,14.,42))
            recipe=self.room.resolve(cfg)
            whole=recipe.render(self.photo)
            for x,y in ((0,0),(186,141),(382,238)):
                fragment=native_crop(self.photo,recipe,x,y,101,79)
                np.testing.assert_allclose(fragment,whole[y:y+79,x:x+101],atol=2e-7,rtol=0)

    def test_replay_independent_of_analysis_and_preview_resolution(self):
        initial=load(self.path,edge=204)
        r=Darkroom(initial).resolve(Settings(subject=(.3,.1,.5,.3)))
        f=self.tmp/'first.png'
        export(r,initial,f,edge=113)
        saved=json.loads((self.tmp/'first.png.film.json').read_text())
        other=self.tmp/'second.png'
        with patch('filmcomputer.darkroom.recommend',side_effect=RuntimeError('unexpected inference')):
            export(Recipe.parse(saved),load(self.path,edge=113,anchor=r.anchor),other,edge=113)
        self.assertEqual(sha256(f),sha256(other))
        self.assertEqual(saved['export']['sha256'],sha256(f))
        with Image.open(f) as proof:self.assertEqual(max(proof.size),113)

    def test_ipad_raw_anchor_roundoff(self):
        raw=replace(self.photo,info={**self.photo.info,'latitude':'raw'},anchor=.1)
        workspace=Workspace(self.tmp)
        saved=Darkroom(raw).resolve(Settings(assist=False)).as_dict()
        saved.update(platform='ipad',anchor_ev=.1+1e-9)
        side=self.tmp/'ipad.film.json'
        def reopen():
            side.write_text(freeze(saved))
            with patch.object(workspace,'_open',return_value=Darkroom(raw)):
                return workspace.execute(dict(mode='load',source=str(self.path),recipe=str(side)))
        self.assertEqual(reopen()['frozen']['anchor_ev'],raw.anchor)
        for key,val in [('source_sha256','wrong'),('platform','mac'),('anchor_ev',.1001)]:
            previous=saved[key]
            saved[key]=val
            with self.assertRaises(ValueError):
                reopen()
            saved[key]=previous

    def test_invalid_and_unsafe_recipes(self):
        r=self.room.resolve(Settings(assist=False))
        for key,new in [('renderer_sha256','bad'),('input_version','fiction'),('schema','wrong')]:
            data=r.as_dict();data[key]=new
            with self.assertRaises(ValueError):Recipe.parse(data)
        data=r.as_dict();data['resolved']['film_ev']=.1
        with self.assertRaises(ValueError):Recipe.parse(data)
        with self.assertRaises(ValueError):Settings(intent='rewrite')
        with self.assertRaises(ValueError):Settings(subject=(.8,.1,.9,.3))
        with self.assertRaises(ValueError):Finish(grain=-1)
        with self.assertRaises(ValueError):load(self.path,expected='wrong')
        with self.assertRaises(ValueError):Controls(film_ev=float('nan'))

    def test_stock_revision_is_frozen_and_legacy_recipes_still_work(self):
        cfg=Settings(material='reversal',assist=False,slide_stock='ektachrome100',area_grain=False)
        recipe=self.room.resolve(cfg)
        data=recipe.as_dict()
        self.assertEqual(data['stock_revision'],'ektachrome100-v1')
        self.assertEqual(self.room.resolve(replace(cfg,filter_81c=True)).as_dict()['stock_revision'],
                         data['stock_revision'])
        with self.assertRaisesRegex(ValueError,'Stock revision'):
            Recipe.parse(dict(data,stock_revision='velvia100-v1'))
        data.pop('stock_revision')
        data['settings'].pop('area_grain')
        self.assertEqual(Recipe.parse(data),recipe)

    def test_frozen_legacy_sampling_is_preserved(self):
        worker=Workspace(self.tmp)
        prior=self.room.resolve(Settings(assist=False,area_grain=False)).as_dict()
        prior['settings'].pop('area_grain')
        request=dict(source=str(self.path),settings=prior['settings'],frozen=prior)
        self.assertFalse(worker.execute(request)['settings']['area_grain'])
        with self.assertRaisesRegex(ValueError,'Settings differ'):
            worker.execute(dict(request,settings=dict(prior['settings'],area_grain=True)))

    def test_registered_profiles_and_compiled_renderer(self):
        from filmcomputer.versions import stock_revision
        from research.stock_versions import check
        self.assertIn('kodak_portra_endura',check())
        self.assertIn('unregistered',stock_revision('reversal','a'*64))
        with patch('filmcomputer.fast.fingerprint',return_value='b'*64):
            with self.assertRaisesRegex(ValueError,'renderer differs'):
                check()

    def test_rollback_keeps_later_stock_history(self):
        from filmcomputer.versions import history
        from research.stock_versions import check
        records=history()['reversal']
        later=dict(records[-1],revision='test-only',reference_sha256='a'*64,profiles={})
        with patch('research.stock_versions.history',return_value=dict(history(),reversal=[*records,later])):
            self.assertIn('kodak_ektachrome_100',check())

    def test_no_clobber_and_rollback(self):
        r=self.room.resolve(Settings(assist=False))
        dst=self.tmp/'target.png'
        dst.write_bytes(b'previous')
        with self.assertRaises(FileExistsError):export(r,self.photo,dst)
        with self.assertRaises(ValueError):export(r,self.photo,self.path,replace_output=True)
        with patch('filmcomputer.darkroom.os.link',side_effect=OSError('unwritable')):
            with self.assertRaises(OSError):export(r,self.photo,dst,replace_output=True)
        self.assertEqual(dst.read_bytes(),b'previous')
        self.assertFalse((self.tmp/'target.png.film.json').exists())
        self.assertEqual(sha256(self.path),self.photo.digest)

    def test_output_formats(self):
        import tifffile
        for suffix in ('png','tiff','jpg'):
            path=self.tmp/('developed.'+suffix)
            write_image(path,self.photo.rgb)
            with Image.open(path) as im:
                self.assertEqual(im.size,(483,317))
                self.assertTrue(('icc_profile' in im.info) or ('srgb' in im.info))
                im.load()
            if suffix=='tiff':
                a=tifffile.imread(path)
                self.assertEqual(a.dtype,np.uint16)
                expected=encode_srgb(self.photo.rgb[-1])*65535
                np.testing.assert_allclose(a[-1],expected,atol=.51,rtol=0.)
            if suffix=='png':
                self.assertEqual(oiio.ImageBuf(str(path)).spec().format,oiio.UINT16)
        linear=np.linspace(0.,1.,1207)
        np.testing.assert_allclose(decode_srgb(encode_srgb(linear)),linear,atol=1e-7)

    def test_controls_are_local_to_original(self):
        q=self.tmp/'different.jpg'
        write_image(q,self.photo.rgb)
        r=self.room.resolve(Settings(assist=False))
        with self.assertRaises(ValueError):r.render(load(q))
        self.assertFalse(self.photo.rgb.flags.writeable)
        self.assertEqual(meter_ev(np.zeros((3,3,3))),0.)

    def test_desktop_commands(self):
        w=Workspace(self.tmp)
        req=dict(source=str(self.path),settings=dict(assist=False,material='original'))
        d=w.execute(req)
        self.assertEqual(d['decision']['status'],'manual')
        cmp=w.execute(dict(req,mode='compare'))
        self.assertEqual(len(cmp['paths']),4)
        for i in ('detail','proof','unassisted'):
            self.assertEqual(w.execute(dict(req,mode=i))['resolved'],d['resolved'])
        dst=self.tmp/'command.tiff'
        w.execute(dict(req,mode='export',target=str(dst)))
        replay=w.execute(dict(req,mode='load',recipe=str(dst)+'.film.json'))
        self.assertEqual(replay['resolved'],d['resolved'])
        self.assertEqual(replay['settings']['material'],'original')

if __name__=='__main__':unittest.main()
