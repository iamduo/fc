"""Non-destructive Stock Lab drafts, parent fidelity and export replay."""
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch
import json

import numpy as np

from filmcomputer import catalog, material, stock_lab
from filmcomputer.darkroom import Darkroom, Recipe, Settings, PLAIN, export
from filmcomputer.detail import native_crop
from filmcomputer.photo import load, write_image
from filmcomputer.stock_lab import VirtualStock
from filmcomputer.types import SLIDES
from filmcomputer.worker import Workspace


class LabTest(TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.source = self.root/'source.png'
        write_image(self.source, np.random.default_rng(100).uniform(.01, .8, (89, 134, 3)))
        self.room = Darkroom(load(self.source))
        self.photo = self.room.photo

    def test_identity_and_crops_for_every_parent(self):
        settings = [Settings(assist=False), Settings(material='original', assist=False)]
        settings += [Settings(material='reversal', slide_stock=s, assist=False, filter_81c=True) for s in SLIDES]
        for base in settings:
            stock = base.stock
            before = catalog.process(stock)
            original = before.film.sensitivity.copy()
            for finish in (base.finish, PLAIN):
                parent = replace(base, finish=finish)
                unedited = self.room.resolve(parent)
                self.assertNotIn('virtual', unedited.as_dict()['settings'])
                blank = VirtualStock.draft(stock, {})
                virtual = self.room.resolve(replace(parent, virtual=blank))
                np.testing.assert_allclose(virtual.render(self.photo), unedited.render(self.photo), atol=1e-7)
                draft = replace(blank, changes={'g.peak': 15, 'r.contrast': -5, 'b.strength': -10, 'interaction': -.1})
                edited = self.room.resolve(replace(parent, virtual=draft))
                rendered = edited.render(self.photo)
                self.assertFalse(np.allclose(virtual.render(self.photo), rendered))
                np.testing.assert_allclose(native_crop(self.photo, edited, 13, 27, 51, 31),
                                           rendered[27:58, 13:64], atol=1e-6)
                self.assertIs(catalog.process(stock), before)
                np.testing.assert_array_equal(before.film.sensitivity, original)
                self.assertEqual(Recipe.parse(edited.as_dict()).settings, edited.settings)

    def test_bounds_scale_and_combined_transmission(self):
        for parent in ['negative', 'original', *SLIDES.values()]:
            for key, axis in stock_lab.axes(parent).items():
                for value in (axis['lo'], axis['hi'], 0, axis['step']):
                    stock = VirtualStock.draft(parent, {key:value})
                    series = [x for x,_ in stock_lab.scale(stock,key)]
                    self.assertEqual(len(set(series)), 5)
                    self.assertIn(value, series)
                    self.assertEqual(sorted(series), series)
            p = stock_lab.profile(VirtualStock.draft(parent, {}))
            density = np.array(p['curves']).T @ p['dyes'] + p['base']
            self.assertTrue(np.all(density >= 0))
            self.assertEqual(p['interaction'],catalog.process(parent).strength)
            np.testing.assert_allclose(np.max(p['sensitivity'], axis=1), 1)
        self.assertEqual(stock_lab.axes('negative')['g.peak']['origin'], 545)
        for changes in ({'unknown':0}, {'interaction':float('nan')}, {'b.width':-100}, {'r.shift':True}):
            with self.assertRaises(ValueError):
                VirtualStock.draft('negative',changes)
        with self.assertRaises(ValueError):
            VirtualStock.draft('neutral',{})

    def test_lab_uses_current_recipe_and_does_not_commit(self):
        desk = Workspace(self.root)
        request = dict(source=str(self.source), settings={'manual':{'film_ev':.15}},linear_surface=True)
        desk.execute(request)
        original = desk.last
        request.update(frozen=original.as_dict())
        with patch.object(desk.room, 'resolve', side_effect=AssertionError('remetered')):
            reply = desk.execute(dict(request, mode='lab', axis='g.peak', changes={}, include_source=True))
            frames = [Path(p).read_bytes() for p in reply['paths']]
            self.assertEqual(frames[2],frames[-1])
            self.assertNotEqual(frames[4],frames[-1])
            selected = reply['values'][4]
            change = desk.execute(dict(request, mode='lab', axis='g.peak', changes={'g.peak':selected}))
            item = Recipe.parse(change['frozen'])
            self.assertEqual(item.evidence,original.evidence)
            self.assertEqual(item.final,original.final)
            self.assertIs(desk.last,original)
            self.assertEqual(change['values'].count(selected), 1)
            image = Path(change['paths'][change['values'].index(selected)]).read_bytes()
            self.assertEqual(frames[4], image)
            committed = desk.execute(dict(request,frozen=item.as_dict(),settings=item.as_dict()['settings']))
            self.assertEqual(Path(committed['paths'][0]).read_bytes(),image)

    def test_recipe_replays_without_library_and_rejects_drift(self):
        stock = replace(VirtualStock.draft('negative', {'r.width':25,'interaction':.14}),name='Sun')
        cfg = Settings(virtual=stock)
        recipe = self.room.resolve(cfg)
        self.assertTrue(recipe.as_dict()['stock_revision'].startswith(stock.revision+'-virtual-'))
        dest = self.root/'draft.tiff'
        export(recipe,self.photo,dest)
        data = json.loads(Path(str(dest)+'.film.json').read_text())
        loaded = Recipe.parse(data)
        np.testing.assert_array_equal(loaded.render(self.photo),recipe.render(self.photo))
        pairs = dict(self.room.comparisons(cfg))
        self.assertIsNone(pairs['A'].settings.virtual)
        self.assertEqual(pairs['D'].settings.virtual,stock)
        for key, value in [('renderer','changed'),('transform','changed'),('revision','v0'),
                           ('changes',{'r.width':10})]:
            edited = recipe.as_dict()
            edited['settings']['virtual'][key] = value
            with self.assertRaises(ValueError):
                Recipe.parse(edited)
        with self.assertRaises(ValueError):
            export(recipe,self.photo,self.root/'fast.tiff',accelerated=True)
