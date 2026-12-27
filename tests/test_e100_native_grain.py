"""The shared native E100 grain path against the original R10 spectra."""
from io import BytesIO
from pathlib import Path
from shutil import which
import subprocess
from tempfile import TemporaryDirectory
from unittest import TestCase, skipUnless

import numpy as np

from research.e100 import emulsion, pack_grain, prepare, r6, r10_grain, spectral

READY = all((prepare.ROOT / name).exists() for name in spectral.INPUTS) and emulsion.TREND.exists()
DRIVER = """
#include "filmcomputer/IndependentGrain.hpp"
#include <cstdlib>
#include <iostream>

int main(int, char **args) {
    int w = std::atoi(args[1]), h = std::atoi(args[2]);
    fcfilm::Grain grain(std::cin);
    std::vector<float> a(w*h*3);
    if (!std::cin.read(reinterpret_cast<char *>(a.data()), a.size()*sizeof(float))) return 1;
    grain.apply(a.data(), w, h, std::atof(args[3]), std::strtoul(args[4], nullptr, 10),
                std::atoi(args[5]), std::atoi(args[6]), std::atof(args[7]));
    std::cout.write(reinterpret_cast<char *>(a.data()), a.size()*sizeof(float));
}
"""


@skipUnless(READY and which("clang++"), "Prepare independent E100 tables and clang++")
class NativeGrainTests(TestCase):
    @classmethod
    def setUpClass(cls):
        temp = TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.driver = Path(temp.name) / "grain"
        subprocess.run(["clang++", "-std=c++17", "-O3", "-I.", "-x", "c++", "-", "-o", cls.driver],
                       input=DRIVER, text=True, check=True)
        stream = BytesIO()
        pack_grain.write(stream)
        cls.record = stream.getvalue()

    def native(self, amounts, pitch, seed=137, origin=(0, 0), strength=1.):
        y, x = origin
        h, w, _ = amounts.shape
        command = [self.driver, *map(str, (w, h, pitch, seed, x, y, strength))]
        data = self.record + amounts.astype("<f4", copy=False).tobytes()
        result = subprocess.run(command, input=data, stdout=subprocess.PIPE, check=True)
        return np.frombuffer(result.stdout, dtype="<f4").reshape(amounts.shape)

    def test_resolved_and_coarse_transmission(self):
        amounts = np.random.default_rng(9).uniform(.08, 3.55, (23, 37, 3)).astype("f")
        slide = r6.slide()
        for pitch, strength in [(.5, 1.), (3.14, 2.), (12., 1.), (12.0001, 1.), (24., .7)]:
            with self.subTest(pitch=pitch):
                seed, origin = 2**32 - 1, (21, 302)
                native = self.native(amounts, pitch, seed, origin, strength)
                self.assertGreaterEqual(native.min(), 0.)
                z = r10_grain.fields(amounts.shape, pitch, seed=seed, origin=origin)
                ref = r10_grain.transmit(amounts.reshape(-1, 3), pitch, z.reshape(-1, 3), strength)
                # The runtime projects the spectral mean correction onto the
                # dyes. Compare both viewing modes before clipping or gamma.
                for mode in ("lightbox", "lab_scan"):
                    observer = slide.observer(mode)
                    diff = abs(slide.transmittance(native.reshape(-1, 3)) @ observer - ref @ observer)
                    self.assertLess(diff.mean(), 2.e-5 * strength**2)
                    self.assertLess(diff.max(), 2.5e-4 * strength**2)

    def test_zero_and_crops_across_tile_boundaries(self):
        a = np.random.default_rng(81).random((143, 197, 3), dtype="f")
        np.testing.assert_array_equal(self.native(a, 3., strength=0.), a)
        for pitch in (3.173, 29.):
            full = self.native(a, pitch)
            crop = self.native(a[19:, 27:175], pitch, origin=(19, 27))
            np.testing.assert_array_equal(full[19:, 27:175], crop)
