"""Tests for clean-room HNCS-inspired RAW color, Natural 2D finish, SubIFD BlackLevel recovery, and lens shading."""
from __future__ import annotations

import json
import math
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy as np

from filmcomputer import (
    camera_exposure,
    darkroom,
    lens_shading,
    material,
    natural,
    photo,
    raw_color,
)
from filmcomputer.__main__ import main as cli_main
from filmcomputer.types import Controls


def _build_minimal_tiff_with_blacklevel(path: Path, black_level: int, fnumber: tuple[int, int] | None = None,
                                        vignette_params: tuple[float, ...] | None = None) -> None:
    """Write a minimal little-endian TIFF/DNG file containing SubIFD BlackLevel (50714), optional EXIF FNumber, and OpcodeList3."""
    entries_ifd0: list[tuple[int, int, int, bytes]] = []
    extra_blobs: list[tuple[int, bytes]] = []

    # Build SubIFD0 containing BlackLevel (tag 50714, LONG=4, count=1)
    sub_ifd = struct.pack('<H', 1) + struct.pack('<HHII', 50714, 4, 1, black_level) + struct.pack('<I', 0)

    # Optional EXIF IFD containing FNumber (tag 33437, RATIONAL=5, count=1)
    exif_ifd = b''
    exif_val_blob = b''
    if fnumber is not None:
        exif_val_blob = struct.pack('<II', fnumber[0], fnumber[1])

    # Optional OpcodeList3 (tag 51022, UNDEFINED=7) with FixVignetteRadial (opcode=3)
    op3_blob = b''
    if vignette_params is not None:
        assert len(vignette_params) == 7
        payload = struct.pack('>7d', *vignette_params)
        op3_blob = struct.pack('>IIII', 1, 3, 0x01030000, 0) + struct.pack('>I', len(payload)) + payload

    # Layout:
    # 0..8: header ("II", 42, offset=8)
    # 8..: IFD0
    num_ifd0 = 1 + (1 if fnumber is not None else 0) + (1 if vignette_params is not None else 0)
    ifd0_size = 2 + num_ifd0 * 12 + 4
    cursor = 8 + ifd0_size

    sub_ifd_off = cursor
    cursor += len(sub_ifd)

    exif_ifd_off = 0
    if fnumber is not None:
        exif_ifd_off = cursor
        exif_val_off = exif_ifd_off + (2 + 12 + 4)
        exif_ifd = struct.pack('<H', 1) + struct.pack('<HHII', 33437, 5, 1, exif_val_off) + struct.pack('<I', 0) + exif_val_blob
        cursor += len(exif_ifd)

    op3_off = 0
    if vignette_params is not None:
        op3_off = cursor
        cursor += len(op3_blob)

    ifd_entries = [(330, 4, 1, sub_ifd_off)]
    if fnumber is not None:
        ifd_entries.append((34665, 4, 1, exif_ifd_off))
    if vignette_params is not None:
        ifd_entries.append((51022, 7, len(op3_blob), op3_off))
    ifd_entries.sort(key=lambda e: e[0])

    out = bytearray(struct.pack('<2sHI', b'II', 42, 8))
    out += struct.pack('<H', len(ifd_entries))
    for tag, typ, cnt, val in ifd_entries:
        out += struct.pack('<HHII', tag, typ, cnt, val)
    out += struct.pack('<I', 0)
    out += sub_ifd
    out += exif_ifd
    out += op3_blob
    path.write_bytes(bytes(out))


class CleanRoomHNCSColorTests(unittest.TestCase):
    def test_planckian_round_trip_and_monotone(self):
        for cct in (2400.0, 2856.0, 3200.0, 4200.0, 5500.0, 6504.0, 8000.0, 12000.0):
            for duv in (-0.015, 0.0, 0.012):
                u, v = raw_color.cct_tint_to_uv(cct, duv)
                cct2, duv2 = raw_color.uv_to_cct_tint(u, v)
                self.assertAlmostEqual(cct2, cct, delta=max(1.5, cct * 3e-4))
                self.assertAlmostEqual(duv2, duv, delta=1e-4)

    def test_bradford_smart_gate_blocks_d50_capped_over_extrapolation(self):
        base_kw = dict(
            make='Test', model='Cam', duv=0.0, dual_illuminant=True, interp_weight=0.5,
            black_level_tag=None, fnumber=2.8, focal_length=35.0, lens_model='',
            wb_gains=np.ones(3), cam_wb_to_rec2020=np.eye(3), xyz_to_cam=np.eye(3),
        )
        d50_capped = raw_color.DNGColorInfo(cct=6200.0, cal_kelvin_range=(2856.0, 5000.0), **base_kw)
        self.assertFalse(d50_capped.bradford_recommended())

        d65_dual = raw_color.DNGColorInfo(cct=6200.0, cal_kelvin_range=(2856.0, 6504.0), **base_kw)
        self.assertTrue(d65_dual.bradford_recommended())

        # Below cal_hi + 600 K, D50-capped dual-illuminant tungsten IS recommended
        d50_tungsten = raw_color.DNGColorInfo(cct=3000.0, cal_kelvin_range=(2856.0, 5000.0), **base_kw)
        self.assertTrue(d50_tungsten.bradford_recommended())

    def test_subifd_black_level_fix_triggers_only_when_libraw_zero(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / 'denoised.dng'
            _build_minimal_tiff_with_blacklevel(p, black_level=256)

            class MockZeroBlack:
                black_level_per_channel = [0, 0, 0, 0]

            class MockValidBlack:
                black_level_per_channel = [256, 256, 256, 256]

            class MockEmptyBlack:
                black_level_per_channel = []

            self.assertEqual(raw_color.subifd_zero_black_fix(p, MockZeroBlack()), 256)
            self.assertIsNone(raw_color.subifd_zero_black_fix(p, MockValidBlack()))
            self.assertIsNone(raw_color.subifd_zero_black_fix(p, MockEmptyBlack()))

    def test_opcode_list3_vignette_parsing_and_aperture_scaling(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / 'lens.dng'
            _build_minimal_tiff_with_blacklevel(
                p, black_level=64, fnumber=(28, 10),
                vignette_params=(0.6, 0.3, 0.0, 0.0, 0.0, 0.5, 0.5),
            )
            vig = lens_shading.parse_dng_fix_vignette_radial(p)
            self.assertIsNotNone(vig)
            img = np.full((32, 48, 3), 0.25, dtype=np.float32)
            out_on = vig.apply(img, strength=1.0)
            out_off = vig.apply(img, strength=0.0)
            np.testing.assert_allclose(out_off, img, atol=1e-6)
            self.assertAlmostEqual(float(out_on[16, 24, 1]), 0.25, delta=0.005)
            self.assertGreater(float(out_on[0, 0, 1]), float(out_on[16, 24, 1]))
            # Aperture-scaled reference model reduces corner boost when stopped down
            ap_model = lens_shading.RadialVignetteModel(k2=0.6, k4=0.3, reference_fnumber=2.5)
            out_wide = ap_model.apply(img, strength=1.0, fnumber=2.5)
            out_stopped = ap_model.apply(img, strength=1.0, fnumber=8.0)
            self.assertGreater(float(out_wide[0, 0, 1]), float(out_stopped[0, 0, 1]))

    def test_natural_neutral_axis_exposure_invariance_and_hdr(self):
        lut = natural.build_chroma_lut('natural_standard')
        # Exact neutral pin (0, 0) lands on an exact integer LUT node
        mcb, mcr = lut.lookup(np.array([0.0]), np.array([0.0]))
        self.assertAlmostEqual(float(mcb[0]), 0.0, places=7)
        self.assertAlmostEqual(float(mcr[0]), 0.0, places=7)

        # Neutral gray ramp has zero color drift
        grays = np.linspace(0.01, 2.0, 32, dtype=np.float32)[:, None] * np.ones((1, 3), dtype=np.float32)
        out_srgb = natural.forward(grays[None, :, :])[0]
        self.assertLess(float(np.max(np.abs(out_srgb[:, 0] - out_srgb[:, 1]))), 1e-5)
        self.assertLess(float(np.max(np.abs(out_srgb[:, 1] - out_srgb[:, 2]))), 1e-5)
        # Middle gray (0.18) stays anchored at 0.18, diffuse white (1.0) lifts to ~0.74
        mid = natural.forward(np.array([[[0.18, 0.18, 0.18]]], dtype=np.float32))[0, 0, 1]
        white = natural.forward(np.array([[[1.0, 1.0, 1.0]]], dtype=np.float32))[0, 0, 1]
        self.assertAlmostEqual(float(mid), 0.18, delta=0.005)
        self.assertAlmostEqual(float(white), 0.74, delta=0.02)

        # Display P3 and EDR 2.5x/4.0x headroom preserve speculars above 1.0
        bright = np.array([[[3.0, 3.0, 3.0], [0.5, 0.2, 0.1]]], dtype=np.float32)
        out_p3 = natural.forward(bright, output_space='display_p3')
        out_edr25 = natural.forward(bright, output_space='edr_2_5')
        out_edr40 = natural.forward(bright, output_space='edr_4_0')
        self.assertLessEqual(float(out_p3.max()), 1.0001)
        self.assertGreater(float(out_edr25[0, 0, 1]), 1.5)
        self.assertLessEqual(float(out_edr25.max()), 2.5001)
        self.assertLessEqual(float(out_edr40.max()), 4.0001)

        # Gain map reports positive HDR headroom on bright pixels
        hdr_rec = natural.forward(bright, return_hdr_rec2020=True)
        sdr = natural.forward(bright)
        gm = natural.build_hdr_gain_map(sdr, hdr_rec)
        self.assertGreater(gm['gain_max_ev'], 0.5)

    def test_natural_cli_recipe_replay_and_raw_profile_version_stays_v2(self):
        self.assertEqual(camera_exposure.CURRENT_VERSION, 2)
        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            src = tdp / 'patch.png'
            rng = np.random.default_rng(7)
            img = np.clip(rng.uniform(0.02, 0.92, (24, 32, 3)), 0.0, 1.0).astype(np.float32)
            photo.write_image(src, img)

            out1 = tdp / 'natural_out.png'
            with mock.patch.object(sys, 'argv', ['fc', str(src), str(out1), '--material', 'natural', '--output-space', 'display_p3']):
                cli_main()
            sidecar = out1.with_name(out1.name + '.film.json')
            self.assertTrue(out1.is_file())
            self.assertTrue(sidecar.is_file())
            data = json.loads(sidecar.read_text())
            self.assertEqual(data['settings']['material'], 'natural')
            self.assertEqual(data['settings']['output_space'], 'display_p3')
            self.assertEqual(data['export']['space'], 'Display P3')

            # Replay produces identical output
            out2 = tdp / 'natural_replay.png'
            with mock.patch.object(sys, 'argv', ['fc', str(src), str(out2), '--replay', str(sidecar)]):
                cli_main()
            self.assertTrue(out2.is_file())
            replayed_recipe = darkroom.Recipe.parse(data)
            self.assertEqual(replayed_recipe.settings.material, 'natural')
            self.assertEqual(replayed_recipe.settings.output_space, 'display_p3')

    def test_natural_python_matches_native_cpp_fcp_pack(self):
        """Compile a tiny C++ harness against native/iPad/Core/Render.cpp + natural.fcp to prove exact Python<->C++ parity."""
        repo = Path(__file__).resolve().parent.parent
        fcp = repo / '.work/ipad/Materials/natural.fcp'
        core_lib = repo / '.work/mac/libFilmComputerCore.a'
        if not fcp.is_file() or not core_lib.is_file():
            self.skipTest('Run native/iPad/prepare.py and native/build-mac-core.sh first')

        rng = np.random.default_rng(42)
        patches = rng.uniform(0.002, 2.5, (4, 8, 3)).astype(np.float32)
        patches[0, 0] = [0.0, 0.0, 0.0]
        patches[0, 1] = [0.18, 0.18, 0.18]
        patches[0, 2] = [1.0, 1.0, 1.0]
        patches[0, 3] = [2.2, 0.4, 0.1]

        ctl = Controls(film_ev=0.25, print_ev=0.0, warmth=0.08, tint=-0.04)
        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            inp = tdp / 'in.bin'
            out_srgb = tdp / 'out_srgb.bin'
            out_p3 = tdp / 'out_p3.bin'
            out_edr = tdp / 'out_edr.bin'
            patches.tofile(inp)

            harness_cpp = tdp / 'check_nat.cpp'
            harness_bin = tdp / 'check_nat'
            harness_cpp.write_text(r'''
#include <cstdio>
#include <vector>
extern "C" {
void *pad_stock(const char *path);
void pad_close(void *stock);
int pad_stock_set_output_space(void *stock, int outputSpace, const float *lightboxMat);
int pad_render(void *stock, const float *in, int w, int h, const double *x, unsigned seed, int filter, float *out);
}
int main(int argc, char **argv) {
    void *s = pad_stock(argv[1]);
    if (!s) return 2;
    const int w = 8, h = 4;
    std::vector<float> in(w * h * 3), out(w * h * 3);
    FILE *fi = fopen(argv[2], "rb");
    fread(in.data(), sizeof(float), in.size(), fi);
    fclose(fi);
    double x[9] = {0.25, 0.0, 0.08, -0.04, 0.0, 0.0, 0.0, 36.0, 0.0};
    for (int k = 0; k < 3; ++k) {
        int space = (k == 0 ? 0 : (k == 1 ? 1 : 2));
        pad_stock_set_output_space(s, space, nullptr);
        if (!pad_render(s, in.data(), w, h, x, 137, 0, out.data())) return 3 + k;
        FILE *fo = fopen(argv[3 + k], "wb");
        fwrite(out.data(), sizeof(float), out.size(), fo);
        fclose(fo);
    }
    pad_close(s);
    return 0;
}
''')
            libraw = repo / '.work/mac/libLibRaw.a'
            cmd = [
                'clang++', '-std=c++17', '-O2', str(harness_cpp),
                str(core_lib), str(libraw), '-lc++', '-lz',
                '-framework', 'Metal', '-framework', 'Foundation', '-framework', 'Accelerate',
                '-o', str(harness_bin),
            ]
            subprocess.run(cmd, check=True)
            subprocess.run([str(harness_bin), str(fcp), str(inp), str(out_srgb), str(out_p3), str(out_edr)], check=True)

            for space_name, bin_path in ((None, out_srgb), ('display_p3', out_p3), ('edr_2_5', out_edr)):
                cpp_arr = np.fromfile(bin_path, dtype=np.float32).reshape(4, 8, 3)
                py_arr = natural.render(patches, ctl, output_space=space_name)
                max_err = float(np.max(np.abs(cpp_arr - py_arr)))
                self.assertLess(max_err, 5e-5, f'Python vs C++ mismatch for {space_name}: {max_err}')


if __name__ == '__main__':
    unittest.main()
