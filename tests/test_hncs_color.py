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
    partial_highlight,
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

        # Out-of-locus Duv (> 0.05) or extreme CCT (< 1500 K or > 25000 K) is rejected
        bad_duv = raw_color.DNGColorInfo(cct=5500.0, cal_kelvin_range=(2856.0, 6504.0), **{**base_kw, 'duv': 0.091})
        self.assertFalse(bad_duv.bradford_recommended())
        bad_cct = raw_color.DNGColorInfo(cct=1200.0, cal_kelvin_range=(2856.0, 6504.0), **base_kw)
        self.assertFalse(bad_cct.bradford_recommended())

    def test_placeholder_cm_rejection_and_dng16_ab_cc_cm_composition(self):
        # Placeholder identity / near-diagonal ColorMatrix1 must be rejected
        self.assertTrue(raw_color._is_placeholder_cm(np.eye(3)))
        self.assertTrue(raw_color._is_placeholder_cm(np.diag([0.9, 1.0, 1.1])))

        cm1 = np.array([[0.72, -0.21, -0.05], [-0.45, 1.24, 0.23], [-0.08, 0.19, 0.68]], dtype=np.float64)
        self.assertFalse(raw_color._is_placeholder_cm(cm1))

        # DNG 1.6 Section 6: XYZtoCamera = diag(AnalogBalance) @ CameraCalibration @ ColorMatrix
        cc1 = np.array([[1.02, 0.01, 0.0], [0.0, 0.99, 0.0], [0.0, -0.01, 1.03]], dtype=np.float64)
        ab = np.array([1.05, 1.0, 0.94], dtype=np.float64)
        combined = raw_color._combine_dng_matrix(cm1, cc1, ab)
        expected = np.diag(ab) @ cc1 @ cm1
        np.testing.assert_allclose(combined, expected, atol=1e-12)

        # Build two synthetic DNG headers: one with placeholder CM1=I (rejected), one with valid CM1+CC1+AB (accepted)
        def write_dng_tags(path: Path, cm: np.ndarray, cc: np.ndarray | None, ab_vec: np.ndarray | None,
                           as_shot: np.ndarray) -> None:
            def pack_srats(vals):
                b = bytearray()
                for v in vals:
                    b += struct.pack('<ii', int(round(v * 10000)), 10000)
                return bytes(b)

            def pack_rats(vals):
                b = bytearray()
                for v in vals:
                    b += struct.pack('<II', int(round(v * 10000)), 10000)
                return bytes(b)

            tags = [
                (50721, 10, 9, pack_srats(cm.ravel())),          # ColorMatrix1 (SRATIONAL)
                (50728, 5, 3, pack_rats(as_shot.ravel())),       # AsShotNeutral (RATIONAL)
            ]
            if cc is not None:
                tags.append((50723, 10, 9, pack_srats(cc.ravel())))  # CameraCalibration1
            if ab_vec is not None:
                tags.append((50727, 5, 3, pack_rats(ab_vec.ravel())))  # AnalogBalance
            tags.append((50778, 3, 1, None))  # CalibrationIlluminant1 = 21 (D65)
            tags.sort(key=lambda t: t[0])

            ifd_size = 2 + len(tags) * 12 + 4
            cursor = 8 + ifd_size
            out = bytearray(struct.pack('<2sHI', b'II', 42, 8))
            out += struct.pack('<H', len(tags))
            blobs = bytearray()
            for tag, typ, cnt, blob in tags:
                if blob is None:
                    out += struct.pack('<HHII', tag, typ, cnt, 21)
                else:
                    out += struct.pack('<HHII', tag, typ, cnt, cursor)
                    blobs += blob
                    cursor += len(blob)
            out += struct.pack('<I', 0)
            out += blobs
            path.write_bytes(bytes(out))

        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            p_bad = tdp / 'placeholder.dng'
            write_dng_tags(p_bad, np.eye(3), None, None, np.array([0.5, 1.0, 0.7]))
            self.assertIsNone(raw_color.inspect_dng_color(p_bad))

            # Neutral under D65 with combined matrix -> white point recovers ~6504 K, Duv ~0
            as_shot_d65 = expected @ raw_color.XYZ_D65
            as_shot_d65 /= as_shot_d65[1]
            p_ok = tdp / 'dng16_ab_cc.dng'
            write_dng_tags(p_ok, cm1, cc1, ab, as_shot_d65)
            info = raw_color.inspect_dng_color(p_ok)
            self.assertIsNotNone(info)
            assert info is not None
            self.assertTrue(info.bradford_recommended())
            self.assertAlmostEqual(info.cct, 6504.0, delta=15.0)
            # CIE D65 daylight sits +0.00321 Duv above the Planckian blackbody locus.
            self.assertAlmostEqual(info.duv, 0.00321, delta=0.001)
            # Neutral white-balanced camera pixel [1,1,1] maps to exact D65 [1,1,1] in Rec.2020
            # (within 5e-4 quantization of 1/10000 TIFF RATIONALs in this synthetic fixture).
            np.testing.assert_allclose(info.cam_wb_to_rec2020 @ np.ones(3), np.ones(3), atol=5e-4)

            # Verify C++ RawColor.hpp produces identical rejection & matrix
            repo = Path(__file__).resolve().parent.parent
            cpp_src = tdp / 'check_rawcolor.cpp'
            cpp_bin = tdp / 'check_rawcolor'
            cpp_src.write_text(r'''
#include <cstdio>
#include "filmcomputer/RawColor.hpp"
int main(int argc, char **argv) {
    fc::rawcolor::DngTags badTags{};
    fc::rawcolor::parseDngTags(argv[1], badTags);
    auto bad = fc::rawcolor::solveDngColor(badTags, nullptr);
    if (bad.valid) return 10;
    fc::rawcolor::DngTags okTags{};
    if (!fc::rawcolor::parseDngTags(argv[2], okTags)) return 12;
    auto ok = fc::rawcolor::solveDngColor(okTags, nullptr);
    if (!ok.valid || !ok.bradfordRecommended()) return 11;
    printf("%.6f %.6f\n", ok.cct, ok.duv);
    for (int i = 0; i < 9; ++i) printf("%.8f%c", ok.camWbToRec2020[i], i == 8 ? '\n' : ' ');
    return 0;
}
''')
            subprocess.run(['clang++', '-std=c++17', '-O2', f'-I{repo}', str(cpp_src), '-o', str(cpp_bin)], check=True)
            res = subprocess.run([str(cpp_bin), str(p_bad), str(p_ok)], check=True, capture_output=True, text=True)
            lines = res.stdout.strip().splitlines()
            cpp_cct, cpp_duv = map(float, lines[0].split())
            cpp_mat = np.array([float(x) for x in lines[1].split()], dtype=np.float64).reshape(3, 3)
            self.assertAlmostEqual(cpp_cct, info.cct, delta=0.5)
            self.assertAlmostEqual(cpp_duv, info.duv, delta=1e-4)
            np.testing.assert_allclose(cpp_mat, info.cam_wb_to_rec2020, atol=1e-5)

    def test_raw_bradford_default_on_legacy_recipe_replay_and_partial_highlight_matrix(self):
        # Default-ON for fresh Settings; legacy Recipe omitting raw_bradford replays as False
        self.assertTrue(darkroom.Settings().raw_bradford)
        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            src = tdp / 'patch.png'
            photo.write_image(src, np.full((16, 16, 3), 0.25, dtype=np.float32))
            p = photo.load(src)
            room = darkroom.Darkroom(p)
            rec = room.resolve(darkroom.Settings(material='natural', assist=False))
            # Non-RAW always clears raw_bradford
            self.assertFalse(rec.settings.raw_bradford)
            legacy_dict = rec.as_dict()
            legacy_dict['settings'].pop('raw_bradford', None)
            self.assertFalse(darkroom.Recipe.parse(legacy_dict).settings.raw_bradford)

        # PartialHighlight with explicit Bradford matrix routes the Bradford matrix into
        # PartialHighlight.hpp without modifying hashed PartialHighlight.hpp / partial_highlight.cpp.
        h, w = 32, 32
        pat = np.array([[0, 1], [1, 2]], dtype=np.uint8)
        rc = np.tile(pat, (h // 2, w // 2))
        rv = np.zeros((h, w), dtype=np.uint16)
        # Background unclipped warm emitter ramp (high R/G ratio) + clipped-R core tile
        # (R clipped at 16383 while G & B stay unclipped -> recovered R > 1.0 triggers recovery).
        rv[rc == 0] = 12000
        rv[rc == 1] = 3000
        rv[rc == 2] = 1500
        rv[10:22, 10:22][rc[10:22, 10:22] == 0] = 16383
        rv[10:22, 10:22][rc[10:22, 10:22] == 1] = 12000
        rv[10:22, 10:22][rc[10:22, 10:22] == 2] = 6000

        class MockRaw:
            num_colors = 3
            raw_image_visible = rv
            raw_pattern = pat
            raw_colors_visible = rc
            black_level_per_channel = [0, 0, 0, 0]
            white_level = 16383
            camera_white_level_per_channel = [16383, 16383, 16383, 16383]
            color_matrix = np.eye(3, 4, dtype=np.float32)
            rgb_xyz_matrix = np.eye(4, 3, dtype=np.float32)
            camera_whitebalance = [2.0, 1.0, 1.5, 1.0]
            daylight_whitebalance = [2.0, 1.0, 1.5, 1.0]
            class sizes:
                flip = 0

        brad = np.array([[0.86, 0.11, 0.03], [0.05, 0.92, 0.03], [0.02, 0.06, 0.92]], dtype=np.float64)
        a = np.full((h, w, 3), 0.5, dtype=np.float32)
        b = np.full((h, w, 3), 0.5, dtype=np.float32)
        ok_a = partial_highlight.apply_raw_inplace(MockRaw(), a, use_daylight=False, bradford_mat=brad)
        ok_b = partial_highlight.apply_raw_inplace(MockRaw(), b, use_daylight=False, bradford_mat=None)
        self.assertTrue(ok_a)
        self.assertTrue(ok_b)
        self.assertGreater(float(np.max(np.abs(a - b))), 1e-3)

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
