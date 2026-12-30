"""Tests for opt-in Display P3 wide-gamut and Optical EDR Lightbox (Rec.2100 PQ) output."""
from __future__ import annotations

import ctypes as C
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import numpy as np

from filmcomputer import darkroom, display_output, photo
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings
from filmcomputer.material import _MID

ROOT = Path(__file__).resolve().parents[1]
MATERIALS = ROOT / ".work/ipad/Materials"


def _load_core_lib():
    dylib = ROOT / ".work/mac/test_display_output_core.dylib"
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
    lib.pad_stock_set_output_space.argtypes = [C.c_void_p, C.c_int, C.POINTER(C.c_float)]
    lib.pad_stock_set_output_space.restype = C.c_int
    lib.pad_close.argtypes = [C.c_void_p]
    lib.pad_render.argtypes = [
        C.c_void_p, C.POINTER(C.c_float), C.c_int, C.c_int,
        C.POINTER(C.c_double), C.c_uint32, C.c_int, C.POINTER(C.c_float),
    ]
    lib.pad_render.restype = C.c_int
    lib.pad_render_scan.argtypes = [
        C.c_void_p, C.POINTER(C.c_float), C.c_int, C.c_int,
        C.POINTER(C.c_double), C.c_uint32, C.c_int, C.POINTER(C.c_float), C.POINTER(C.c_float),
    ]
    lib.pad_render_scan.restype = C.c_int
    lib.pad_encode_space.argtypes = [C.POINTER(C.c_float), C.c_int, C.c_int, C.POINTER(C.c_uint16)]
    lib.pad_encode_space.restype = None
    lib.pad_gpu_create.argtypes = [C.POINTER(C.c_float), C.c_int, C.c_int]
    lib.pad_gpu_create.restype = C.c_void_p
    lib.pad_gpu_render.argtypes = [
        C.c_void_p, C.c_void_p, C.POINTER(C.c_double), C.c_uint32, C.c_int,
        C.POINTER(C.POINTER(C.c_uint16)),
    ]
    lib.pad_gpu_render.restype = C.c_void_p
    lib.pad_gpu_render_scan.argtypes = [
        C.c_void_p, C.c_void_p, C.POINTER(C.c_double), C.c_uint32, C.c_int,
        C.POINTER(C.c_float), C.POINTER(C.POINTER(C.c_uint16)),
    ]
    lib.pad_gpu_render_scan.restype = C.c_void_p
    lib.pad_gpu_release.argtypes = [C.c_void_p]
    lib.pad_gpu_close.argtypes = [C.c_void_p]
    return lib


def _synthetic_scene(h=48, w=64):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / max(1, w - 1)
    rgb = np.zeros((h, w, 3), dtype=np.float32)
    # Top half: exposure ramp from 0.01 to 3.5 (linear Rec.2020)
    ramp = (0.01 * (350.0 ** u)).astype(np.float32)
    rgb[: h // 2, :, :] = ramp[: h // 2, :, None]
    # Bottom-left: exact 18% neutral gray patch
    rgb[h // 2 :, : w // 3, :] = np.float32(_MID)
    # Bottom-middle: saturated wide-gamut crimson & emerald
    rgb[h // 2 : (3 * h) // 4, w // 3 : (2 * w) // 3, :] = np.array([0.85, 0.04, 0.02], dtype=np.float32)
    rgb[(3 * h) // 4 :, w // 3 : (2 * w) // 3, :] = np.array([0.03, 0.72, 0.05], dtype=np.float32)
    # Bottom-right: glowing +3.5 EV specular highlight
    rgb[h // 2 :, (2 * w) // 3 :, :] = np.array([2.4, 2.2, 1.9], dtype=np.float32)
    return np.ascontiguousarray(rgb, dtype=np.float32)


def _make_photo(rgb):
    h, w = rgb.shape[:2]
    return photo.Photo(
        path=Path("synthetic.png"),
        digest="0" * 64,
        rgb=rgb,
        info={"latitude": "display-limited", "native_width": w, "native_height": h},
        anchor=0.0,
    )


def _encode_py_u16(linear_rgb, output_space):
    if output_space in ("edr_2_5", "edr_4_0"):
        enc = display_output.encode_pq_st2084(linear_rgb)
    else:
        enc = photo.encode_srgb(linear_rgb)
    return np.rint(np.clip(enc, 0.0, 1.0) * 65535.0).astype(np.uint16)


class DisplayOutputTests(unittest.TestCase):
    def test_default_omits_output_space_and_preserves_legacy_hash(self):
        s_neg = Settings(material="negative", assist=False)
        s_rev = Settings(material="reversal", assist=False, slide_view="lightbox")
        self.assertIsNone(s_neg.output_space)
        self.assertIsNone(s_rev.output_space)
        s_p3 = Settings(material="reversal", assist=False, slide_view="lightbox", output_space="display_p3")
        s_edr = Settings(material="reversal", assist=False, slide_view="lightbox", output_space="edr_2_5")
        self.assertNotEqual(s_rev.renderer, s_p3.renderer)
        self.assertNotEqual(s_p3.renderer, s_edr.renderer)
        self.assertEqual(s_p3.renderer, display_output.model(s_rev.renderer, "display_p3"))

        ph = _make_photo(np.full((8, 8, 3), 0.18, np.float32))
        dr = Darkroom(ph)
        r_def = dr.resolve(s_rev)
        d_def = r_def.as_dict()
        self.assertNotIn("output_space", d_def["settings"])
        self.assertEqual(Recipe.parse(d_def).model, r_def.model)

        r_edr = dr.resolve(s_edr)
        d_edr = r_edr.as_dict()
        self.assertEqual(d_edr["settings"]["output_space"], "edr_2_5")
        self.assertEqual(Recipe.parse(d_edr).model, r_edr.model)

    def test_neutral_gray_and_edr_headroom(self):
        scene = _synthetic_scene()
        h, w = scene.shape[:2]
        ph = _make_photo(scene)
        dr = Darkroom(ph)
        gray_slice = (slice(h // 2 + 2, h - 2), slice(2, w // 3 - 2))
        hi_slice = (slice(h // 2 + 2, h - 2), slice((2 * w) // 3 + 2, w - 2))

        for sv in ("lightbox", "lab_scan"):
            outs = {}
            for sp_name in (None, "display_p3", "edr_2_5", "edr_4_0"):
                s = Settings(
                    material="reversal", slide_stock="ektachrome100", slide_view=sv,
                    assist=False, finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
                    output_space=sp_name,
                )
                out = dr.resolve(s).render(ph)
                outs[sp_name] = out
                gray = out[gray_slice].mean(axis=(0, 1))
                if sv == "lab_scan":
                    tol = 0.012 if sp_name in ("edr_2_5", "edr_4_0") else 1e-3
                    self.assertLess(float(gray.max() - gray.min()), tol, f"sv={sv} space={sp_name} gray={gray}")
                if sp_name in ("edr_2_5", "edr_4_0"):
                    y_p3 = float(gray @ display_output.P3_Y)
                    self.assertAlmostEqual(y_p3, _MID, places=3, msg=f"sv={sv} space={sp_name} Y={y_p3}")
            # Verify lightbox Display P3 preserves exact SDR lightbox chromaticity ratio
            if sv == "lightbox":
                g_p3 = outs["display_p3"][gray_slice].mean(axis=(0, 1))
                g_edr = outs["edr_2_5"][gray_slice].mean(axis=(0, 1))
                self.assertLess(float(np.abs(g_p3 / g_p3.mean() - g_edr / g_edr.mean()).max()), 0.015)

            sdr_hi = float(outs["display_p3"][hi_slice].max())
            edr25_hi = float(outs["edr_2_5"][hi_slice].max())
            edr40_hi = float(outs["edr_4_0"][hi_slice].max())
            self.assertLessEqual(sdr_hi, 1.0001)
            self.assertGreater(edr25_hi, 1.45, f"sv={sv} edr25_hi={edr25_hi}")
            self.assertGreater(edr40_hi, edr25_hi + 0.4, f"sv={sv} edr40_hi={edr40_hi}")

    @unittest.skipUnless(sys.platform == "darwin", "Core C++/Metal parity runs on macOS")
    def test_python_cpu_metal_parity(self):
        self.assertTrue((MATERIALS / "catalog.json").exists(), "Run native/iPad/prepare.py first")
        catalog = json.loads((MATERIALS / "catalog.json").read_text())
        lib = _load_core_lib()

        scene = _synthetic_scene()
        h, w = scene.shape[:2]
        ph = _make_photo(scene)
        dr = Darkroom(ph)
        gpu = lib.pad_gpu_create(scene.ctypes.data_as(C.POINTER(C.c_float)), w, h)
        self.assertTrue(gpu, "Metal preview initialization failed")

        try:
            cases = [
                ("ektachrome100", "lightbox", False),
                ("ektachrome100", "lab_scan", False),
                ("negative", None, True),
            ]
            for stock_id, sv, is_neg in cases:
                fcp = str(MATERIALS / f"{stock_id}.fcp").encode()
                stock_meta = next(s for s in catalog["stocks"] if s["id"] == stock_id)
                lb_arr = None
                if sv == "lightbox":
                    lb_vals = stock_meta["lightbox"]["matrix"]
                    lb_arr = (C.c_float * 9)(*lb_vals)

                spaces = (None, "display_p3") if is_neg else (None, "display_p3", "edr_2_5", "edr_4_0")
                for sp_name in spaces:
                    sp_code = display_output.SPACE_TO_INT[sp_name]
                    ptr = lib.pad_stock_paper_fidelity(fcp, None, 0, 0, 0)
                    self.assertTrue(ptr)
                    try:
                        ok = lib.pad_stock_set_output_space(ptr, sp_code, lb_arr)
                        self.assertEqual(ok, 1)

                        # Python reference (exact production pipeline)
                        s = Settings(
                            material="negative" if is_neg else "reversal",
                            slide_stock="ektachrome100",
                            slide_view=sv or "lab_scan",
                            assist=False,
                            finish=Finish(grain=0.0, halation=0.0, diffusion=0.0),
                            highlight_recovery=False, asymmetric_dir=False,
                            two_pop_grain=False, bayer_chroma_clean=False,
                            output_space=sp_name,
                        )
                        py_lin = dr.resolve(s).render(ph)
                        py_u16 = _encode_py_u16(py_lin, sp_name)

                        # C++ CPU
                        ctrl = (C.c_double * 9)(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 36.0, 1.0)
                        cpu_lin = np.empty((h, w, 3), dtype=np.float32)
                        ok = lib.pad_render(
                            ptr, scene.ctypes.data_as(C.POINTER(C.c_float)), w, h,
                            ctrl, 137, 0, cpu_lin.ctypes.data_as(C.POINTER(C.c_float)),
                        )
                        self.assertEqual(ok, 1)
                        cpu_rgba = np.empty((h, w, 4), dtype=np.uint16)
                        lib.pad_encode_space(
                            cpu_lin.ctypes.data_as(C.POINTER(C.c_float)),
                            w * h, sp_code, cpu_rgba.ctypes.data_as(C.POINTER(C.c_uint16)),
                        )
                        cpu_u16 = cpu_rgba[..., :3]

                        # Metal GPU
                        out_ptr = C.POINTER(C.c_uint16)()
                        surf = lib.pad_gpu_render(gpu, ptr, ctrl, 137, 0, C.byref(out_ptr))
                        self.assertTrue(surf, f"Metal render failed for {stock_id} {sv} {sp_name}")
                        try:
                            gpu_buf = np.ctypeslib.as_array(out_ptr, shape=(h, w, 4)).copy()
                        finally:
                            lib.pad_gpu_release(surf)
                        gpu_u16 = gpu_buf[..., :3]

                        py_cpu_diff = float(np.abs(py_u16.astype(np.int32) - cpu_u16.astype(np.int32)).max()) / 65535.0
                        cpu_gpu_diff = float(np.abs(cpu_u16.astype(np.int32) - gpu_u16.astype(np.int32)).max()) / 65535.0
                        self.assertLess(
                            py_cpu_diff, 0.002,
                            f"py-cpu mismatch {stock_id}/{sv}/{sp_name}: {py_cpu_diff:.5f}",
                        )
                        self.assertLess(
                            cpu_gpu_diff, 0.002,
                            f"cpu-gpu mismatch {stock_id}/{sv}/{sp_name}: {cpu_gpu_diff:.5f}",
                        )

                        # Also check Finish/Scan CPU vs GPU parity under P3/EDR
                        scan_p = (C.c_float * 28)(
                            0.15, 0.0, 10.0, 0.0, 0.0, 0.0, 100.0, 0.0, 100.0, 0.0, 0.0,
                            0.08, -0.04, 100.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.30, 0.70, 0.15,
                            0.0, 1.2, 0.02, 0.0, 0.0,
                        )
                        cpu_scan = np.empty((h, w, 3), dtype=np.float32)
                        ok = lib.pad_render_scan(
                            ptr, scene.ctypes.data_as(C.POINTER(C.c_float)), w, h,
                            ctrl, 137, 0, scan_p, cpu_scan.ctypes.data_as(C.POINTER(C.c_float)),
                        )
                        self.assertEqual(ok, 1)
                        cpu_scan_rgba = np.empty((h, w, 4), dtype=np.uint16)
                        lib.pad_encode_space(
                            cpu_scan.ctypes.data_as(C.POINTER(C.c_float)),
                            w * h, sp_code, cpu_scan_rgba.ctypes.data_as(C.POINTER(C.c_uint16)),
                        )
                        surf_s = lib.pad_gpu_render_scan(gpu, ptr, ctrl, 137, 0, scan_p, C.byref(out_ptr))
                        self.assertTrue(surf_s)
                        try:
                            gpu_scan_u16 = np.ctypeslib.as_array(out_ptr, shape=(h, w, 4))[..., :3].copy()
                        finally:
                            lib.pad_gpu_release(surf_s)
                        scan_diff = float(np.abs(cpu_scan_rgba[..., :3].astype(np.int32) - gpu_scan_u16.astype(np.int32)).max()) / 65535.0
                        self.assertLess(
                            scan_diff, 0.002,
                            f"scan cpu-gpu mismatch {stock_id}/{sv}/{sp_name}: {scan_diff:.5f}",
                        )
                    finally:
                        lib.pad_close(ptr)
        finally:
            lib.pad_gpu_close(gpu)

    @unittest.skipUnless(sys.platform == "darwin", "ExportIO P3/PQ tagging runs on macOS")
    def test_write_image_p3_and_pq_exports(self):
        scene = _synthetic_scene(16, 24)
        with tempfile.TemporaryDirectory() as tmp:
            for cs, ext in [("display_p3", ".png"), ("edr_2_5", ".png"), ("edr_4_0", ".tif"), ("edr_2_5", ".jpg")]:
                p = Path(tmp) / f"out_{cs}{ext}"
                photo.write_image(p, scene, color_space=cs, preserve_metadata=False)
                self.assertTrue(p.exists() and p.stat().st_size > 100)


if __name__ == "__main__":
    unittest.main()
