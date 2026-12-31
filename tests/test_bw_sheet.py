"""Tests for opt-in 81-band Spectral B&W Sheet Film (MF3), Wratten Filters, and Multigrade Baryta Fiber Paper."""
from __future__ import annotations

import ctypes as C
from pathlib import Path
import subprocess
import sys
import unittest

import numpy as np

from filmcomputer import bw_stocks, darkroom, photo, spectra as sp
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.enlarger_burn import EnlargerBurn
from filmcomputer.material import _MID

ROOT = Path(__file__).resolve().parents[1]
MATERIALS = ROOT / ".work/ipad/Materials"


def _load_core_lib():
    dylib = ROOT / ".work/mac/test_bw_sheet_core.dylib"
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
    lib.pad_stock_set_bw_paper.argtypes = [C.c_void_p, C.c_double, C.c_int]
    lib.pad_stock_set_bw_paper.restype = C.c_int
    lib.pad_stock_set_bw_paper_split.argtypes = [C.c_void_p, C.c_double, C.c_int, C.c_int, C.c_double, C.c_double]
    lib.pad_stock_set_bw_paper_split.restype = C.c_int
    lib.pad_stock_set_optical_lab.argtypes = [C.c_void_p, C.c_char_p, C.c_int, C.c_int, C.c_int, C.c_int]
    lib.pad_stock_set_optical_lab.restype = C.c_int
    lib.pad_stock_set_enlarger_burn.argtypes = [C.c_void_p, C.POINTER(C.c_float)]
    lib.pad_stock_set_enlarger_burn.restype = C.c_int
    lib.pad_close.argtypes = [C.c_void_p]
    lib.pad_render.argtypes = [
        C.c_void_p, C.POINTER(C.c_float), C.c_int, C.c_int,
        C.POINTER(C.c_double), C.c_uint32, C.c_int, C.POINTER(C.c_float),
    ]
    lib.pad_render.restype = C.c_int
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


def _srgb_to_lab(rgb):
    xyz = np.asarray(rgb, dtype=float) @ sp.SRGB_TO_XYZ.T
    wp = np.array([0.95047, 1.0, 1.08883])
    t = xyz / wp
    f = np.where(t > 0.008856, np.cbrt(np.maximum(t, 0.0)), 7.787 * t + 16.0 / 116.0)
    L = 116.0 * f[..., 1] - 16.0
    a = 500.0 * (f[..., 0] - f[..., 1])
    b = 200.0 * (f[..., 1] - f[..., 2])
    return np.stack([L, a, b], axis=-1)


def _color_patch_scene(h=48, w=64):
    rgb = np.zeros((h, w, 3), dtype=np.float32)
    # Row 0: pure blue sky (darkens dramatically with W25 Red)
    rgb[:12, :, :] = np.array([0.08, 0.22, 0.62], dtype=np.float32)
    # Row 1: red lips / crimson brick (darkens on Acros orthopan vs Tri-X, brightens under W25)
    rgb[12:24, :, :] = np.array([0.52, 0.07, 0.06], dtype=np.float32)
    # Row 2: foliage green (brightens under W11 Green)
    rgb[24:36, :, :] = np.array([0.09, 0.34, 0.08], dtype=np.float32)
    # Row 3 left: exact 18% neutral gray; middle: deep shadow; right: bright highlight
    rgb[36:, :22, :] = np.float32(_MID)
    rgb[36:, 22:44, :] = np.float32(0.015)
    rgb[36:, 44:, :] = np.float32(1.40)
    return np.ascontiguousarray(rgb, dtype=np.float32)


def _make_photo(rgb):
    h, w = rgb.shape[:2]
    return photo.Photo(
        path=Path("bw_test.png"), digest="0" * 64, rgb=rgb,
        info={"latitude": "display-limited", "native_width": w, "native_height": h},
        anchor=0.0,
    )


class BWSheetFilmTests(unittest.TestCase):
    def test_wratten_filter_factors_and_neutral_gray_invariance(self):
        # Verify real physical Kodak Wratten filter factors
        f_w8 = bw_stocks.filter_factor_stops("trix400", "W8")
        f_w25_trix = bw_stocks.filter_factor_stops("trix400", "W25")
        f_w25_acros = bw_stocks.filter_factor_stops("acros100", "W25")
        self.assertTrue(0.6 < f_w8 < 1.6, f"W8 factor={f_w8}")
        self.assertTrue(2.4 < f_w25_trix < 3.8, f"Tri-X W25 factor={f_w25_trix}")
        self.assertGreater(f_w25_acros, f_w25_trix + 0.5, "Orthopanchromatic Acros must have steeper W25 red factor")

        # Verify exact 0.1800 luminance (L* == 49.50) across all emulsions, filters, grades, tones!
        gray_ph = _make_photo(np.full((4, 4, 3), _MID, np.float32))
        dr = Darkroom(gray_ph)
        for stock in bw_stocks.BW_CODES:
            for flt in (None, "W8", "W21", "W25", "W11"):
                for grade in (0.5, 2.0, 3.5, 4.5):
                    for tone in (None, "warmtone_fb", "selenium_fb"):
                        s = Settings(
                            material="bw", bw_stock=stock, bw_filter=flt, bw_grade=grade, bw_tone=tone,
                            assist=False, finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
                        )
                        out = dr.resolve(s).render(gray_ph).mean(axis=(0, 1))
                        y = float(out @ sp.SRGB_TO_XYZ[1])
                        self.assertAlmostEqual(
                            y, _MID, places=3,
                            msg=f"Mid-gray drift {stock}/{flt}/G{grade}/{tone}: Y={y:.5f}",
                        )

    def test_orthopan_red_separation_wratten_sky_and_selenium_split_tone(self):
        scene = _color_patch_scene()
        ph = _make_photo(scene)
        dr = Darkroom(ph)
        no_fin = Finish(grain=0.0, halation=0.0, diffusion=0.0)

        # 1. Orthochromatic Ortho 80 < Orthopan Acros < Panchromatic Tri-X on deep red
        ortho = dr.resolve(Settings(material="bw", bw_stock="ortho80", assist=False, finish=no_fin)).render(ph)
        acros = dr.resolve(Settings(material="bw", bw_stock="acros100", assist=False, finish=no_fin)).render(ph)
        trix = dr.resolve(Settings(material="bw", bw_stock="trix400", assist=False, finish=no_fin)).render(ph)
        y_w = sp.SRGB_TO_XYZ[1]
        red_ortho = float((ortho[14:22, 10:50] @ y_w).mean())
        red_acros = float((acros[14:22, 10:50] @ y_w).mean())
        red_trix = float((trix[14:22, 10:50] @ y_w).mean())
        self.assertLess(red_ortho, red_acros - 0.04, f"Ortho 80 red ({red_ortho:.3f}) should be much darker than Acros ({red_acros:.3f})")
        self.assertLess(red_acros, red_trix - 0.015, f"Acros red ({red_acros:.3f}) should be darker than Tri-X ({red_trix:.3f})")

        # 1b. Split-Grade physical behavior: 0/0 hits Y=0.1800; +Soft controls highlights, +Hard drives Zone III shadows deeply
        sp_scene = _color_patch_scene()
        sp_scene[36:, 22:44, :] = np.float32(0.065)  # Zone III shadow (-1.5 EV)
        sp_ph = _make_photo(sp_scene)
        sp_dr = Darkroom(sp_ph)
        sp0 = sp_dr.resolve(Settings(material="bw", bw_stock="hp5plus", bw_split_soft=0.0, bw_split_hard=0.0, assist=False, finish=no_fin)).render(sp_ph)
        sp_soft = sp_dr.resolve(Settings(material="bw", bw_stock="hp5plus", bw_split_soft=0.8, bw_split_hard=0.0, assist=False, finish=no_fin)).render(sp_ph)
        sp_hard = sp_dr.resolve(Settings(material="bw", bw_stock="hp5plus", bw_split_soft=0.0, bw_split_hard=0.8, assist=False, finish=no_fin)).render(sp_ph)
        mid_y = float((sp0[38:46, 2:18] @ y_w).mean())
        self.assertAlmostEqual(mid_y, _MID, places=3, msg=f"Split-grade 0/0 mid-gray drift: {mid_y:.5f}")
        hi_drop_soft = float((sp0[38:46, 46:] @ y_w).mean() - (sp_soft[38:46, 46:] @ y_w).mean())
        hi_drop_hard = float((sp0[38:46, 46:] @ y_w).mean() - (sp_hard[38:46, 46:] @ y_w).mean())
        sh_drop_soft = float((sp0[38:46, 24:42] @ y_w).mean() - (sp_soft[38:46, 24:42] @ y_w).mean())
        sh_drop_hard = float((sp0[38:46, 24:42] @ y_w).mean() - (sp_hard[38:46, 24:42] @ y_w).mean())
        self.assertGreater(hi_drop_soft, hi_drop_hard + 0.02, "Soft G0 exposure must control highlights more than Hard G5")
        self.assertGreater(sh_drop_hard, sh_drop_soft + 0.008, "Hard G5 exposure must deepen Zone III shadows more than Soft G0")

        # 2. Wratten #25 Red dramatically darkens blue sky vs bare lens
        trix_w25 = dr.resolve(Settings(material="bw", bw_stock="trix400", bw_filter="W25", assist=False, finish=no_fin)).render(ph)
        sky_bare = float((trix[2:10, 10:50] @ y_w).mean())
        sky_w25 = float((trix_w25[2:10, 10:50] @ y_w).mean())
        self.assertLess(sky_w25, sky_bare - 0.12, f"W25 should cut sky: {sky_bare:.3f} -> {sky_w25:.3f}")

        # 3. Warmtone Selenium FB produces authentic warm highlights/midtones -> cool-plum deep shadows split!
        d_hi = bw_stocks.baryta_reflectance_srgb(0.35, "selenium_fb")
        d_sh = bw_stocks.baryta_reflectance_srgb(1.70, "selenium_fb")
        lab_hi = _srgb_to_lab(d_hi)
        lab_sh = _srgb_to_lab(d_sh)
        self.assertGreater(lab_hi[2], 2.0, f"Selenium highlights should stay creamy warm: b*={lab_hi[2]:.2f}")
        self.assertLess(lab_sh[2], -1.0, f"Selenium deep shadows should swing cool-plum: b*={lab_sh[2]:.2f}")
        self.assertGreater(lab_hi[2] - lab_sh[2], 5.0, f"Split-tone Δb* too weak: {lab_hi[2] - lab_sh[2]:.2f}")

        # 4. Recipe round-trip preserves exact hash (including Split-Grade)
        s_full = Settings(
            material="bw", bw_stock="doublex5222", bw_filter="W25", bw_grade=3.5, bw_tone="selenium_fb",
            bw_split_soft=0.4, bw_split_hard=-0.25,
            assist=False, finish=no_fin,
            enlarger_burn=EnlargerBurn(grad_ev=0.60, grad_y=0.30, grad_feather=0.20),
        )
        r = dr.resolve(s_full)
        d = r.as_dict()
        self.assertEqual(d["settings"]["material"], "bw")
        self.assertEqual(d["settings"]["bw_stock"], "doublex5222")
        self.assertEqual(d["settings"]["bw_filter"], "W25")
        self.assertEqual(d["settings"]["bw_grade"], 3.5)
        self.assertEqual(d["settings"]["bw_tone"], "selenium_fb")
        self.assertEqual(d["settings"]["bw_split_soft"], 0.4)
        self.assertEqual(d["settings"]["bw_split_hard"], -0.25)
        self.assertEqual(Recipe.parse(d).model, r.model)

    @unittest.skipUnless(sys.platform == "darwin", "Core C++/Metal parity runs on macOS")
    def test_python_cpu_metal_parity(self):
        self.assertTrue((MATERIALS / "catalog.json").exists(), "Run native/iPad/prepare.py first")
        lib = _load_core_lib()
        scene = _color_patch_scene()
        h, w = scene.shape[:2]
        ph = _make_photo(scene)
        dr = Darkroom(ph)
        gpu = lib.pad_gpu_create(scene.ctypes.data_as(C.POINTER(C.c_float)), w, h)
        self.assertTrue(gpu)

        try:
            cases = [
                ("acros100", None, 2.0, None, None, None, None),
                ("trix400", "W25", 3.5, "selenium_fb", None, None, None),
                ("delta100", "W11", 1.0, "warmtone_fb", "pull_1", EnlargerBurn(grad_ev=0.70, grad_y=0.30, grad_feather=0.20), None),
                ("hp5plus", "W21", 2.0, "selenium_fb", "push_1", None, (0.55, -0.35)),
                ("doublex5222", "W8", 2.0, "warmtone_fb", None, None, (-0.30, 0.70)),
                ("ortho80", "W11", 3.0, None, None, None, None),
            ]
            dev_map = {None: 0, "pull_1": -1, "push_1": 1, "push_2": 2}
            for stock_id, flt, grade, tone, dev_proc, burn_cfg, split_pair in cases:
                fcp = str(MATERIALS / f"{stock_id}.fcp").encode()
                ptr = lib.pad_stock_paper_fidelity(fcp, None, 0, 0, 0)
                self.assertTrue(ptr, f"Failed to open {stock_id}.fcp")
                try:
                    if split_pair is not None:
                        self.assertEqual(
                            lib.pad_stock_set_bw_paper_split(
                                ptr, float(grade), bw_stocks.BW_TONE_TO_INT[tone],
                                1, float(split_pair[0]), float(split_pair[1]),
                            ),
                            1,
                        )
                    else:
                        self.assertEqual(lib.pad_stock_set_bw_paper(ptr, float(grade), bw_stocks.BW_TONE_TO_INT[tone]), 1)
                    if dev_proc is not None:
                        self.assertEqual(lib.pad_stock_set_optical_lab(ptr, fcp, 0, 0, dev_map[dev_proc], 0), 1)
                    if burn_cfg is not None:
                        b10 = (C.c_float * 10)(*burn_cfg.params10())
                        self.assertEqual(lib.pad_stock_set_enlarger_burn(ptr, b10), 1)

                    s = Settings(
                        material="bw", bw_stock=stock_id, bw_filter=flt, bw_grade=grade, bw_tone=tone,
                        bw_split_soft=(split_pair[0] if split_pair else None),
                        bw_split_hard=(split_pair[1] if split_pair else None),
                        dev_process=dev_proc, enlarger_burn=burn_cfg,
                        assist=False, finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
                    )
                    py_lin = dr.resolve(s).render(ph)
                    py_u16 = np.rint(photo.encode_srgb(py_lin) * 65535.0).astype(np.uint16)

                    flt_slot = bw_stocks.WRATTEN_SLOT[flt] if flt else 0
                    ctrl = (C.c_double * 9)(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 120.0, 1.0)
                    cpu_lin = np.empty((h, w, 3), dtype=np.float32)
                    self.assertEqual(
                        lib.pad_render(ptr, scene.ctypes.data_as(C.POINTER(C.c_float)), w, h,
                                       ctrl, 137, flt_slot, cpu_lin.ctypes.data_as(C.POINTER(C.c_float))),
                        1,
                    )
                    cpu_u16 = np.rint(photo.encode_srgb(cpu_lin) * 65535.0).astype(np.uint16)

                    out_ptr = C.POINTER(C.c_uint16)()
                    surf = lib.pad_gpu_render(gpu, ptr, ctrl, 137, flt_slot, C.byref(out_ptr))
                    self.assertTrue(surf)
                    try:
                        gpu_u16 = np.ctypeslib.as_array(out_ptr, shape=(h, w, 4))[..., :3].copy()
                    finally:
                        lib.pad_gpu_release(surf)

                    py_cpu = float(np.abs(py_u16.astype(np.int32) - cpu_u16.astype(np.int32)).max()) / 65535.0
                    cpu_gpu = float(np.abs(cpu_u16.astype(np.int32) - gpu_u16.astype(np.int32)).max()) / 65535.0
                    self.assertLess(py_cpu, 0.004, f"py-cpu mismatch {stock_id}/{flt}/G{grade}/{tone}/{dev_proc}: {py_cpu:.5f}")
                    self.assertLess(cpu_gpu, 0.002, f"cpu-gpu mismatch {stock_id}/{flt}/G{grade}/{tone}/{dev_proc}: {cpu_gpu:.5f}")

                    # Verify default spatial finish (grain=1, halation=1, diffusion=1) also renders cleanly in Python + CPU + Metal
                    if stock_id == "trix400":
                        s_gr = Settings(
                            material="bw", bw_stock=stock_id, bw_filter=flt, bw_grade=grade, bw_tone=tone,
                            assist=False, finish=Finish(grain=1.0, halation=1.0, diffusion=1.0, gate_mm=36.0, seed=137),
                        )
                        py_gr = dr.resolve(s_gr).render(ph)
                        py_gr_u16 = np.rint(photo.encode_srgb(py_gr) * 65535.0).astype(np.uint16)
                        ctrl_gr = (C.c_double * 9)(0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 36.0, 1.0)
                        cpu_gr = np.empty((h, w, 3), dtype=np.float32)
                        self.assertEqual(
                            lib.pad_render(ptr, scene.ctypes.data_as(C.POINTER(C.c_float)), w, h,
                                           ctrl_gr, 137, flt_slot, cpu_gr.ctypes.data_as(C.POINTER(C.c_float))),
                            1,
                        )
                        cpu_gr_u16 = np.rint(photo.encode_srgb(cpu_gr) * 65535.0).astype(np.uint16)
                        gr_diff = float(np.abs(py_gr_u16.astype(np.int32) - cpu_gr_u16.astype(np.int32)).max()) / 65535.0
                        self.assertLess(gr_diff, 0.005, f"grain py-cpu mismatch {stock_id}: {gr_diff:.5f}")
                finally:
                    lib.pad_close(ptr)
        finally:
            lib.pad_gpu_close(gpu)


if __name__ == "__main__":
    unittest.main()
