"""Tests for opt-in 4x5 PMT Drum Scan (MF4B) and Enlarger-Space Optical Dodge & Burn (MF4C)."""
from __future__ import annotations

import ctypes as C
import math
from pathlib import Path
import subprocess
import sys
import unittest

import numpy as np

from filmcomputer import darkroom, detail, drum_scan, enlarger_burn, photo
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.enlarger_burn import EnlargerBurn
from filmcomputer.material import _MID

ROOT = Path(__file__).resolve().parents[1]
MATERIALS = ROOT / ".work/ipad/Materials"


def _load_core_lib():
    dylib = ROOT / ".work/mac/test_enlarger_drum_core.dylib"
    core_a = ROOT / ".work/mac/libFilmComputerCore.a"
    libraw_a = ROOT / ".work/mac/libLibRaw.a"
    if not core_a.exists() or not libraw_a.exists():
        subprocess.run(["bash", str(ROOT / "native/build-mac-core.sh")], cwd=str(ROOT), check=True)
    if not dylib.exists() or dylib.stat().st_mtime < core_a.stat().st_mtime:
        subprocess.run([
            "clang++", "-dynamiclib", "-Wl,-all_load", str(core_a), str(libraw_a),
            "-lc++", "-lz", "-framework", "Metal", "-framework", "Foundation",
            "-framework", "Accelerate", "-framework", "ImageIO", "-framework", "CoreGraphics",
            "-o", str(dylib),
        ], check=True)
    lib = C.CDLL(str(dylib))
    lib.pad_stock_paper_fidelity.argtypes = [C.c_char_p, C.c_char_p, C.c_int, C.c_int, C.c_int]
    lib.pad_stock_paper_fidelity.restype = C.c_void_p
    lib.pad_stock_set_enlarger_burn.argtypes = [C.c_void_p, C.POINTER(C.c_float)]
    lib.pad_stock_set_enlarger_burn.restype = C.c_int
    lib.pad_close.argtypes = [C.c_void_p]
    lib.pad_render.argtypes = [
        C.c_void_p, C.POINTER(C.c_float), C.c_int, C.c_int,
        C.POINTER(C.c_double), C.c_uint32, C.c_int, C.POINTER(C.c_float),
    ]
    lib.pad_render.restype = C.c_int
    lib.pad_render_scan_tile.argtypes = [
        C.c_void_p, C.POINTER(C.c_float), C.c_int, C.c_int,
        C.c_int, C.c_int, C.c_int, C.c_int,
        C.POINTER(C.c_double), C.c_uint32, C.c_int, C.POINTER(C.c_float), C.POINTER(C.c_float),
    ]
    lib.pad_render_scan_tile.restype = C.c_int
    lib.pad_gpu_create.argtypes = [C.POINTER(C.c_float), C.c_int, C.c_int]
    lib.pad_gpu_create.restype = C.c_void_p
    lib.pad_gpu_render.argtypes = [
        C.c_void_p, C.c_void_p, C.POINTER(C.c_double), C.c_uint32, C.c_int,
        C.POINTER(C.POINTER(C.c_uint16)),
    ]
    lib.pad_gpu_render.restype = C.c_void_p
    lib.pad_gpu_release.argtypes = [C.c_void_p]
    lib.pad_gpu_close.argtypes = [C.c_void_p]
    return lib


def _synthetic_landscape(h=64, w=80):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / max(1, w - 1)
    v = yy / max(1, h - 1)
    rgb = np.zeros((h, w, 3), dtype=np.float32)
    # Upper 40%: bright azure sky (linear Rec.2020)
    sky = v < 0.40
    rgb[sky] = np.array([0.45, 0.72, 1.35], dtype=np.float32)
    # Lower 60%: mid-gray + warm brick ground
    rgb[~sky] = np.array([0.24, 0.16, 0.11], dtype=np.float32)
    # Lower-left exact 18% neutral patch
    rgb[h - 16 : h - 2, 4:24, :] = np.float32(_MID)
    # Lower-right 14-stop wedge row (for latitude check)
    wedge = (0.002 * (2000.0 ** u[0])).astype(np.float32)
    rgb[h - 12 : h - 4, :, :] = wedge[None, :, None]
    return np.ascontiguousarray(rgb, dtype=np.float32)


def _make_photo(rgb):
    h, w = rgb.shape[:2]
    return photo.Photo(
        path=Path("synthetic.png"), digest="0" * 64, rgb=rgb,
        info={"latitude": "display-limited", "native_width": w, "native_height": h},
        anchor=0.0,
    )


class EnlargerAndDrumScanTests(unittest.TestCase):
    def test_defaults_and_recipe_roundtrip(self):
        ph = _make_photo(_synthetic_landscape(16, 20))
        dr = Darkroom(ph)

        s_def = Settings(material="negative", assist=False)
        r_def = dr.resolve(s_def)
        d_def = r_def.as_dict()
        self.assertNotIn("enlarger_burn", d_def["settings"])
        self.assertNotIn("paper", d_def["settings"])

        s_drum = Settings(material="negative", assist=False, paper="drum_scan")
        r_drum = dr.resolve(s_drum)
        d_drum = r_drum.as_dict()
        self.assertEqual(d_drum["settings"]["paper"], "drum_scan")
        self.assertEqual(Recipe.parse(d_drum).model, r_drum.model)
        self.assertNotEqual(r_drum.model, r_def.model)

        burn = EnlargerBurn(grad_ev=0.80, grad_y=0.32, grad_feather=0.22, rad_ev=-0.40, rad_radius=0.25)
        s_burn = Settings(material="negative", assist=False, enlarger_burn=burn)
        r_burn = dr.resolve(s_burn)
        d_burn = r_burn.as_dict()
        self.assertIn("enlarger_burn", d_burn["settings"])
        self.assertEqual(Recipe.parse(d_burn).model, r_burn.model)
        self.assertNotEqual(r_burn.model, r_def.model)

    def test_drum_scan_wide_latitude_and_exact_mid_gray(self):
        # 201-step neutral exposure wedge from -6 EV to +8 EV around 0.18
        evs = np.linspace(-6.0, 8.0, 201)
        vals = (_MID * (2.0 ** evs)).astype(np.float32)
        wedge = np.repeat(vals[:, None, None], 3, axis=2)
        ph = _make_photo(wedge)
        dr = Darkroom(ph)

        out_endura = dr.resolve(Settings(
            material="negative", assist=False, paper="endura",
            finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
        )).render(ph)[:, 0, :]
        out_drum = dr.resolve(Settings(
            material="negative", assist=False, paper="drum_scan",
            finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
        )).render(ph)[:, 0, :]

        # Exact 0.18 -> 0.18 mid-gray pinning at EV = 0 (index 85.7 -> check exact 0.18 patch)
        gray_ph = _make_photo(np.full((4, 4, 3), _MID, np.float32))
        g_drum = Darkroom(gray_ph).resolve(Settings(
            material="negative", assist=False, paper="drum_scan",
            finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
        )).render(gray_ph).mean(axis=(0, 1))
        self.assertAlmostEqual(float(g_drum.mean()), _MID, places=3)
        self.assertLess(float(g_drum.max() - g_drum.min()), 2e-3)

        # Compute CIE L* usable dynamic range [L* = 8 .. L* = 96]
        def y_to_L(y):
            t = np.where(y > 0.008856, np.cbrt(np.maximum(y, 0.0)), 7.787 * y + 16.0 / 116.0)
            return 116.0 * t - 16.0

        y_w = np.array([0.212639, 0.715169, 0.072192])
        L_end = y_to_L(out_endura @ y_w)
        L_drm = y_to_L(out_drum @ y_w)
        dr_end = float(evs[L_end <= 96.0][-1] - evs[L_end >= 8.0][0])
        dr_drm = float(evs[L_drm <= 96.0][-1] - evs[L_drm >= 8.0][0])
        # Drum scan must substantially exceed Endura RA-4 DR and exceed 9.5 stops
        self.assertGreater(dr_drm, 9.5, f"Drum scan DR too narrow: {dr_drm:.2f} stops")
        self.assertGreater(dr_drm, dr_end + 1.5, f"Drum ({dr_drm:.2f}) should beat Endura ({dr_end:.2f})")

    def test_enlarger_sky_burn_darkens_sky_with_zero_ground_drift(self):
        scene = _synthetic_landscape(64, 80)
        ph = _make_photo(scene)
        dr = Darkroom(ph)
        base_s = Settings(
            material="negative", assist=False,
            finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
        )
        burn_s = Settings(
            material="negative", assist=False,
            finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
            enlarger_burn=EnlargerBurn(grad_ev=0.80, grad_y=0.35, grad_feather=0.20),
        )
        out_base = dr.resolve(base_s).render(ph)
        out_burn = dr.resolve(burn_s).render(ph)

        # Sky (rows 0..10) must be noticeably darker after optical sky burn
        sky_base = float(out_base[:10, :, :].mean())
        sky_burn = float(out_burn[:10, :, :].mean())
        self.assertLess(sky_burn, sky_base - 0.08, f"Sky did not burn: {sky_base:.3f} -> {sky_burn:.3f}")

        # Ground well below feather (rows 45..60) must have exact 0.0000 drift!
        ground_diff = float(np.abs(out_base[45:60, :, :] - out_burn[45:60, :, :]).max())
        self.assertLess(ground_diff, 1e-6, f"Ground drifted under sky burn: {ground_diff}")

    @unittest.skipUnless(sys.platform == "darwin", "Core C++/Metal parity runs on macOS")
    def test_python_cpu_metal_and_tile_parity(self):
        self.assertTrue((MATERIALS / "catalog.json").exists(), "Run native/iPad/prepare.py first")
        lib = _load_core_lib()
        scene = _synthetic_landscape(64, 80)
        h, w = scene.shape[:2]
        ph = _make_photo(scene)
        dr = Darkroom(ph)
        gpu = lib.pad_gpu_create(scene.ctypes.data_as(C.POINTER(C.c_float)), w, h)
        self.assertTrue(gpu)

        try:
            fcp = str(MATERIALS / "negative.fcp").encode()
            cases = [
                ("drum_scan", None, False),
                ("drum_scan", None, True),
                (None, EnlargerBurn(grad_ev=0.80, grad_y=0.35, grad_feather=0.22, grad_angle=15.0,
                                    rad_ev=-0.45, rad_x=0.55, rad_y=0.60, rad_radius=0.25, rad_feather=0.20, rad_invert=False), True),
                ("drum_scan", EnlargerBurn(grad_ev=0.60, grad_y=0.30, grad_feather=0.20,
                                           rad_ev=0.50, rad_radius=0.30, rad_invert=True), True),
            ]
            for paper_code, burn_cfg, use_asym in cases:
                ptr = lib.pad_stock_paper_fidelity(
                    fcp, paper_code.encode() if paper_code else None,
                    0, 1 if use_asym else 0, 0,
                )
                self.assertTrue(ptr, f"Failed to open negative with paper={paper_code}")
                try:
                    if burn_cfg is not None:
                        b10 = (C.c_float * 10)(*burn_cfg.params10())
                        self.assertEqual(lib.pad_stock_set_enlarger_burn(ptr, b10), 1)
                    else:
                        self.assertEqual(lib.pad_stock_set_enlarger_burn(ptr, None), 1)

                    s = Settings(
                        material="negative", assist=False, paper=paper_code,
                        finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
                        highlight_recovery=False, asymmetric_dir=use_asym,
                        two_pop_grain=False, bayer_chroma_clean=False,
                        enlarger_burn=burn_cfg,
                    )
                    py_lin = dr.resolve(s).render(ph)
                    py_u16 = np.rint(photo.encode_srgb(py_lin) * 65535.0).astype(np.uint16)

                    ctrl = (C.c_double * 9)(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 36.0, 1.0)
                    cpu_lin = np.empty((h, w, 3), dtype=np.float32)
                    self.assertEqual(
                        lib.pad_render(ptr, scene.ctypes.data_as(C.POINTER(C.c_float)), w, h,
                                       ctrl, 137, 0, cpu_lin.ctypes.data_as(C.POINTER(C.c_float))),
                        1,
                    )
                    cpu_u16 = np.rint(photo.encode_srgb(cpu_lin) * 65535.0).astype(np.uint16)

                    out_ptr = C.POINTER(C.c_uint16)()
                    surf = lib.pad_gpu_render(gpu, ptr, ctrl, 137, 0, C.byref(out_ptr))
                    self.assertTrue(surf)
                    try:
                        gpu_u16 = np.ctypeslib.as_array(out_ptr, shape=(h, w, 4))[..., :3].copy()
                    finally:
                        lib.pad_gpu_release(surf)

                    py_cpu = float(np.abs(py_u16.astype(np.int32) - cpu_u16.astype(np.int32)).max()) / 65535.0
                    cpu_gpu = float(np.abs(cpu_u16.astype(np.int32) - gpu_u16.astype(np.int32)).max()) / 65535.0
                    self.assertLess(py_cpu, 0.0025, f"py-cpu mismatch paper={paper_code} burn={burn_cfg}: {py_cpu:.5f}")
                    self.assertLess(cpu_gpu, 0.0020, f"cpu-gpu mismatch paper={paper_code} burn={burn_cfg}: {cpu_gpu:.5f}")

                    # Verify subregion tile coordinates match full-frame pixel-for-pixel!
                    if burn_cfg is not None:
                        ox, oy, tw, th = 16, 12, 32, 28
                        tile_in = np.ascontiguousarray(scene[oy : oy + th, ox : ox + tw], dtype=np.float32)
                        tile_out = np.empty((th, tw, 3), dtype=np.float32)
                        self.assertEqual(
                            lib.pad_render_scan_tile(
                                ptr, tile_in.ctypes.data_as(C.POINTER(C.c_float)), tw, th,
                                ox, oy, w, h, ctrl, 137, 0, None,
                                tile_out.ctypes.data_as(C.POINTER(C.c_float)),
                            ),
                            1,
                        )
                        tile_diff = float(np.abs(tile_out - cpu_lin[oy : oy + th, ox : ox + tw]).max())
                        self.assertLess(tile_diff, 1e-5, f"Tile vs full-frame burn mismatch: {tile_diff}")
                finally:
                    lib.pad_close(ptr)
        finally:
            lib.pad_gpu_close(gpu)


if __name__ == "__main__":
    unittest.main()
