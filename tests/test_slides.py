"""The lens filter is intentional. Keep its color through metering, detail and export."""
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import unittest
from unittest.mock import patch

import numpy as np
from filmcomputer import catalog, filters, material, slide_stocks, spectra as sp
from filmcomputer.darkroom import Settings, Darkroom, Recipe, Finish, PLAIN, export
from filmcomputer.worker import Workspace
from filmcomputer.photo import load, write_image
from filmcomputer.types import SLIDES
from filmcomputer.detail import native_crop

class SlideTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp=TemporaryDirectory()
        cls.addClassCleanup(cls.tmp.cleanup)
        cls.folder=Path(cls.tmp.name)
        cls.src=cls.folder/'chart.png'
        write_image(cls.src,np.random.default_rng(73).uniform(.01,.88,(279,469,3)).astype('f'))
        cls.photo=load(cls.src)
        cls.room=Darkroom(cls.photo)
        cls.cfg=Settings(material='reversal',filter_81c=True,finish=Finish(gate_mm=90))

    def test_spectral_filter_contracts_before_film(self):
        t=sp.wratten_81c()
        self.assertEqual(len(t),81)
        self.assertTrue(np.all((t>0)&(t<1)))
        np.testing.assert_allclose(-np.log10(t[[4,24,44,64]]),[.336,.178,.121,.061],atol=1e-4)
        weights=sp._cie()[1][:,None]*material._process('reversal').film.sensitivity
        for k in range(3):
            i,j,_,s=sp.reconstruction(k)
            expected=((s*t)@weights)/weights.sum(axis=0)*2**(1/3)
            np.testing.assert_allclose(material._table('reversal',k,True)[i,j],expected,rtol=2e-12)

    def test_slide_glass(self):
        # Backlit glass uses the uncompensated D55 observer response.
        swatches = (0xEADAC9, 0xF0E9DF, 0xFDB47C, 0xD6DEEA, 0xC3D1E5, 0x6998DD, 0xECE1D3)
        observer = sp.observer(sp._cie()[1], sp.SRGB_TO_XYZ)
        for code, thirds, swatch in zip(filters.CODES, (1,1,2,1,2,6,1), swatches, strict=True):
            t = filters.transmission(code, compensated=False)
            self.assertTrue(np.all((t>0)&(t<1)))
            np.testing.assert_allclose(filters.transmission(code), t*2**(thirds/3.))
            rgb = np.rint(255*(1.055*(t@observer)**(1/2.4)-.055)).astype('uint8')
            self.assertEqual(int.from_bytes(rgb.tobytes(), 'big'), swatch)
        for name in SLIDES:
            clear = replace(self.cfg, slide_stock=name, filter_81c=False)
            base = self.room.resolve(clear)
            for code in filters.CODES[1:]:
                cfg = replace(clear, lens_filter=code)
                r = self.room.resolve(cfg)
                self.assertEqual(base.suggested, r.suggested)
                self.assertEqual(Recipe.parse(r.as_dict()), r)
                self.assertEqual(base.as_dict()['stock_revision'], r.as_dict()['stock_revision'])
                self.assertNotEqual(base.model, r.model)
                proof = r.render(self.photo, edge=96)
                np.testing.assert_allclose(proof, r.render(self.photo, edge=96, accelerated=True), atol=.003)
                self.assertFalse(replace(cfg, material='negative').filtered)
        with self.assertRaises(ValueError):
            replace(self.cfg, lens_filter='82A')
        with self.assertRaises(ValueError):
            replace(clear, lens_filter='85Z')
        with self.assertRaises(ValueError):
            Recipe.parse(dict(r.as_dict(), renderer_sha256=base.model))

    def test_filter_on_frozen_recipe(self):
        base = self.room.resolve(self.cfg)
        cfg = replace(self.cfg, filter_81c=False, lens_filter='82A')
        desk = Workspace(self.folder)
        reply = desk.execute(dict(source=str(self.src), settings=self.room.resolve(cfg).as_dict()['settings'],
                                  frozen=base.as_dict(), mode='current', edge=128))
        self.assertEqual(reply['resolved'], base.final.as_dict())
        self.assertEqual(reply['settings']['lens_filter'], '82A')
        r = desk.last
        frame = r.render(self.photo)
        np.testing.assert_array_equal(frame[12:43,17:70], native_crop(self.photo,r,17,12,53,31))
        out = self.folder/'filter.tif'
        export(r,self.photo,out,accelerated=True)
        self.assertEqual(Recipe.parse(json.loads(Path(str(out)+'.film.json').read_text())), r)

    def test_slide_variants(self):
        colors=[]
        for name,model in SLIDES.items():
            cfg=replace(self.cfg,slide_stock=name)
            warm=self.room.resolve(cfg)
            cold=self.room.resolve(replace(cfg,filter_81c=False))
            self.assertEqual(warm.suggested,cold.suggested)
            self.assertEqual(warm.final.print_ev,0.)
            self.assertEqual(warm.settings.stock,model)
            self.assertEqual(Recipe.parse(warm.as_dict()),warm)
            a=catalog.forward(np.full(3,.18),model)
            r,g,b=catalog.forward(np.full(3,.18),model,filter_81c=True)
            if slide_stocks.is_tungsten(model):
                self.assertTrue(a[2] > a[1] > a[0], (model, a))
                self.assertGreater(r / b, float(a[0] / a[2]) * 1.15, (model, a, (r, g, b)))
            else:
                np.testing.assert_allclose(a,.18,atol=1e-9)
                self.assertTrue(r>g>b)
            image=warm.render(self.photo)
            colors.append(image[101,31].tolist())
            np.testing.assert_allclose(image,warm.render(self.photo,accelerated=True),atol=.003)
            np.testing.assert_array_equal(image[87:124,98:151],native_crop(self.photo,warm,98,87,53,37))
        self.assertEqual(len({tuple(c) for c in colors}),len(SLIDES))

    def test_switching_family_and_replay(self):
        cfg=replace(self.cfg,material='neutral')
        self.assertFalse(cfg.filtered)
        self.assertIsNone(cfg.active_filter)
        np.testing.assert_array_equal(self.room.resolve(cfg).render(self.photo),
                                      self.room.resolve(replace(cfg,filter_81c=False)).render(self.photo))
        for family in ('negative','original'):
            cfg=replace(self.cfg,material=family)
            self.assertFalse(cfg.filtered)
            self.assertEqual(cfg.active_filter,'81C')
            r=self.room.resolve(cfg)
            default=self.room.resolve(replace(cfg,filter_81c=False))
            self.assertGreater(float(np.max(np.abs(r.render(self.photo)-default.render(self.photo)))),1e-2)
        with self.assertRaises(ValueError):replace(self.cfg,slide_stock='missing')
        with self.assertRaises(ValueError):replace(self.cfg,filter_81c='false')
        for accelerated in (False,True):
            r=self.room.resolve(replace(self.cfg,slide_stock='provia100f',finish=PLAIN))
            out=self.folder/f'slide-{accelerated}.tif'
            export(r,self.photo,out,accelerated=accelerated)
            restored=Recipe.parse(json.loads(Path(str(out)+'.film.json').read_text()))
            np.testing.assert_array_equal(restored.render(self.photo),r.render(self.photo))

    def test_legacy_settings(self):
        data=self.room.resolve(Settings(material='reversal',area_grain=False)).as_dict()
        data['settings'].pop('area_grain')
        data['settings'].pop('filter_81c')
        data['settings'].pop('slide_stock')
        data['renderer_sha256']='ae9efaafb294d85e8afd8fbb6f0dd24154c41ba484421bc1cca0dcae88af4fbe'
        self.assertEqual(Recipe.parse(data).settings,Settings(material='reversal',area_grain=False,raw_chroma_clean=False,raw_bradford=False))
        data['settings']['filter_81c']=True
        with self.assertRaises(ValueError):Recipe.parse(data)

    def test_inspection_coordinates_and_parity(self):
        desk=Workspace(self.folder)
        for name,finish in [('ektachrome100',PLAIN),('velvia100',Finish(gate_mm=90))]:
            recipe=self.room.resolve(replace(self.cfg,slide_stock=name,finish=finish))
            full=recipe.render(self.photo)
            req=dict(source=str(self.src),settings=recipe.as_dict()['settings'],mode='detail',linear_surface=True)
            for center in ((0,0),(1,1),(.5,.25)):
                r=desk.execute(dict(req,point=center,viewport=[109,78]))
                x,y,w,h=r['region']
                self.assertEqual((w,h),(109,78))
                self.assertEqual(x,max(0,min(469-w,round(469*center[0]-w/2))))
                self.assertEqual(y,max(0,min(279-h,round(279*center[1]-h/2))))
                shown=np.fromfile(r['paths'][0],dtype='<u2').reshape(h,w,4)[:,:,:3]
                np.testing.assert_allclose(shown,np.rint(full[y:y+h,x:x+w]*65535),rtol=0,atol=1)
            with self.assertRaises(ValueError):desk.execute(dict(req,viewport=[0,37]))
            with self.assertRaises(ValueError):desk.execute(dict(req,viewport=[4097,200]))

    def test_unassisted_inspection_preserves_active_recipe(self):
        desk=Workspace(self.folder)
        settings=replace(self.cfg,assist=True)
        manual=self.room.resolve(replace(settings,assist=False)).render(self.photo)
        req=dict(source=str(self.src),settings=self.room.resolve(settings).as_dict()['settings'],
                 mode='detail',linear_surface=True,point=[1,0],viewport=[41,27])
        assisted=desk.execute(req)
        original=desk.last
        with patch.object(desk.room,'resolve',wraps=desk.room.resolve) as resolve:
            reply=desk.execute(dict(req,unassisted=True))
            resolve.assert_called_once_with(replace(settings,assist=False,raw_chroma_clean=False,raw_bradford=False))
        self.assertIs(desk.last,original)
        self.assertEqual(reply['resolved'],assisted['resolved'])
        self.assertEqual(reply['region'],[428,0,41,27])
        pixels=np.fromfile(reply['paths'][0],dtype='<u2').reshape(27,41,4)[:,:,:3]
        np.testing.assert_allclose(pixels,np.rint(manual[:27,-41:]*65535),rtol=0,atol=1)
