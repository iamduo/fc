"""Offline tests for the fall-back subject detector. No identity labels used."""
import os
from pathlib import Path
import unittest
from unittest.mock import patch
import numpy as np
from PIL import Image
import skimage
from filmcomputer import faces


class FaceTest(unittest.TestCase):
    def test_fallback_rejects_unstructured_contenders(self):
        y,x = np.mgrid[:128,:128]
        fixtures = (np.ones(x.shape), np.exp(x/64.), x//12%2, np.abs(y-x)<6,
                    np.random.default_rng(3).random(x.shape))
        for m in fixtures:
            patch = np.asarray(m,dtype=np.float32)
            self.assertFalse(faces._structure(patch,(.2,.2,.6,.6)))

    def test_local_mirror_requirement(self):
        class OneSided:
            def __init__(self):
                self.n = 0

            def detect_multi_scale(self,*args):
                self.n+=1
                return [dict(c=17,r=17,width=54,height=54)] if self.n%2 else []

        with patch('filmcomputer.faces._structure',return_value=True):
            result = faces._verify(np.ones((128,128)),(.2,.2,.6,.6),OneSided())
        self.assertEqual(result,0.)

    def test_adjacent_pyramid_level_cannot_suppress_verified_location(self):
        class Overlapping:
            def detect_multi_scale(self,*args):
                return [dict(c=30,r=30,width=40,height=40),
                        dict(c=20,r=20,width=60,height=60)]
        def supported(image,box,detector):
            return .92 if abs(box[2]-.40)<.01 else 0.
        with patch('filmcomputer.faces._cascade',return_value=Overlapping()), \
             patch('filmcomputer.faces._verify',side_effect=supported):
            boxes = faces._consensus(np.linspace(0.,1.,10000).reshape(100,100))
        self.assertEqual(len(boxes),1)
        self.assertAlmostEqual(boxes[0][2],.40)

    def test_native_empty_is_distinct_from_unavailable(self):
        rgb = np.random.default_rng(12).random((120,128,3))
        with patch('filmcomputer.faces._vision',return_value=[]), patch('filmcomputer.faces._consensus') as fallback:
            self.assertEqual(faces.detect(rgb),[])
            fallback.assert_not_called()

    @patch.dict(os.environ,FC_DETECTOR='cascade')
    def test_bundled_photograph(self):
        resource=Path(skimage.__file__).parent/'data/astronaut.png'
        if not resource.is_file():
            self.skipTest('Bundled photograph unavailable offline')
        with Image.open(resource) as im:
            rgb=(np.asarray(im.convert('RGB'),dtype=np.float32)/255.)**2
        boxes=faces.detect(rgb)
        self.assertEqual(len(boxes),1)
        self.assertGreater(faces._overlap(boxes[0],(.34,.12,.20,.20)),.6)
        boxes.clear()
        self.assertEqual(len(faces.detect(rgb)),1)


if __name__=='__main__':
    unittest.main()
