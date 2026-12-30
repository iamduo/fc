import ctypes as C
from pathlib import Path
import unittest

import numpy as np

from filmcomputer import darkroom, material, optical_lab, photo
from filmcomputer.darkroom import Darkroom, Finish, Recipe, Settings


def _load_core_lib():
    root = Path(__file__).resolve().parents[1]
    dylib = root / ".work/mac/test_optical_lab_core.dylib"
    core_a = root / ".work/mac/libFilmComputerCore.a"
    libraw_a = root / ".work/mac/libLibRaw.a"
    if not core_a.exists() or not libraw_a.exists():
        return None
    if not dylib.exists() or dylib.stat().st_mtime < core_a.stat().st_mtime:
        import subprocess
        subprocess.run([
            "clang++", "-dynamiclib", "-Wl,-all_load", str(core_a), str(libraw_a),
            "-lc++", "-lz", "-framework", "Metal", "-framework", "Foundation",
            "-framework", "Accelerate", "-framework", "ImageIO", "-framework", "CoreGraphics",
            "-o", str(dylib),
        ], check=True)
    lib = C.CDLL(str(dylib))
    lib.pad_stock_paper_fidelity.argtypes = [C.c_char_p, C.c_char_p, C.c_int, C.c_int, C.c_int]
    lib.pad_stock_paper_fidelity.restype = C.c_void_p
    lib.pad_stock_set_optical_lab.argtypes = [C.c_void_p, C.c_char_p, C.c_int, C.c_int, C.c_int, C.c_int]
    lib.pad_stock_set_optical_lab.restype = C.c_int
    lib.pad_close.argtypes = [C.c_void_p]
    lib.pad_render.argtypes = [
        C.c_void_p, C.POINTER(C.c_float), C.c_int, C.c_int, C.POINTER(C.c_double),
        C.c_uint32, C.c_int, C.POINTER(C.c_float),
    ]
    lib.pad_render.restype = C.c_int
    lib.pad_gpu_create.argtypes = [C.POINTER(C.c_float), C.c_int, C.c_int]
    lib.pad_gpu_create.restype = C.c_void_p
    lib.pad_gpu_close.argtypes = [C.c_void_p]
    lib.pad_gpu_render.argtypes = [
        C.c_void_p, C.c_void_p, C.POINTER(C.c_double), C.c_uint32, C.c_int,
        C.POINTER(C.POINTER(C.c_uint16)),
    ]
    lib.pad_gpu_render.restype = C.c_void_p
    lib.pad_gpu_release.argtypes = [C.c_void_p]
    return lib


class OpticalLabTests(unittest.TestCase):
    def _synthetic_photo(self, w=96, h=72):
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        rgb = np.zeros((h, w, 3), dtype=np.float32)
        # Step edge + color gradient + specular highlight block
        rgb[:, : w // 2, :] = np.array([0.08, 0.14, 0.22], dtype=np.float32)
        rgb[:, w // 2 :, :] = np.array([0.45, 0.28, 0.16], dtype=np.float32)
        rgb[10:22, 10:26, :] = np.array([2.4, 2.2, 1.9], dtype=np.float32)
        # Exact neutral 18% gray test square in lower-right
        rgb[h - 20 : h - 4, w - 20 : w - 4, :] = 0.18
        return photo.Photo(
            path=Path("synthetic.png"),
            digest="0" * 64,
            rgb=rgb,
            info={"latitude": "display-limited", "native_width": w, "native_height": h},
            anchor=0.0,
        )

    def test_default_off_preserves_legacy_hash_and_json(self):
        ph = self._synthetic_photo(32, 32)
        dr = Darkroom(ph)
        s_base = Settings(material="negative", assist=False, finish=Finish(grain=0, halation=0, diffusion=1.0))
        r = dr.resolve(s_base)
        d = r.as_dict()
        for k in ("chemical_acutance", "lens_glass", "dev_process", "scene_light"):
            self.assertNotIn(k, d["settings"])
        self.assertEqual(optical_lab.model("abc123"), "abc123")
        r2 = Recipe.parse(d)
        self.assertEqual(r2.model, r.model)

    def test_neutral_invariance_all_options(self):
        gray = np.full((32, 32, 3), 0.18, dtype=np.float32)
        ph = photo.Photo(Path("gray.png"), "1" * 64, gray, {"latitude": "display-limited", "native_width": 32, "native_height": 32}, 0.0)
        dr = Darkroom(ph)
        for mat in ("negative", "reversal"):
            for kwargs in (
                {"chemical_acutance": True},
                {"lens_glass": "subtle"},
                {"lens_glass": "vintage"},
                {"dev_process": "pull_1"},
                {"dev_process": "push_1"},
                {"dev_process": "push_2"},
                {"scene_light": "tungsten"},
                {"scene_light": "fluorescent"},
                {"scene_light": "warm_led"},
                {"scene_light": "sodium"},
            ):
                s = Settings(material=mat, assist=False, finish=Finish(grain=0, halation=0, diffusion=1.0), **kwargs)
                r = dr.resolve(s)
                out = r.full_frame(ph)
                mid = out[16, 16]
                self.assertLess(float(np.max(np.abs(mid - 0.18))), 2e-4, f"Neutral drift on {mat} {kwargs}: {mid}")

    def test_recipe_roundtrip_with_all_options(self):
        ph = self._synthetic_photo(48, 36)
        dr = Darkroom(ph)
        s = Settings(
            material="negative",
            assist=False,
            finish=Finish(grain=0, halation=0, diffusion=1.0, gate_mm=56.0),
            chemical_acutance=True,
            lens_glass="subtle",
            dev_process="pull_1",
            scene_light="tungsten",
        )
        r = dr.resolve(s)
        d = r.as_dict()
        self.assertTrue(d["settings"]["chemical_acutance"])
        self.assertEqual(d["settings"]["lens_glass"], "subtle")
        self.assertEqual(d["settings"]["dev_process"], "pull_1")
        self.assertEqual(d["settings"]["scene_light"], "tungsten")
        r2 = Recipe.parse(d)
        self.assertEqual(r2.model, r.model)
        a = r.full_frame(ph)
        b = r2.full_frame(ph)
        np.testing.assert_allclose(a, b, atol=1e-6)

    def test_cpp_and_metal_parity(self):
        lib = _load_core_lib()
        root = Path(__file__).resolve().parents[1]
        fcp = root / ".work/ipad/Materials/negative.fcp"
        if lib is None or not fcp.exists():
            self.skipTest("Native core or packed Materials not built")

        ph = self._synthetic_photo(96, 72)
        dr = Darkroom(ph)
        h, w = ph.rgb.shape[:2]
        src_c = np.ascontiguousarray(ph.rgb, dtype=np.float32)

        cases = [
            ("legacy", False, None, None, None),
            ("chem_acutance", True, None, None, None),
            ("glass_subtle", False, "subtle", None, None),
            ("glass_vintage", False, "vintage", None, None),
            ("pull_1", False, None, "pull_1", None),
            ("push_1", False, None, "push_1", None),
            ("push_2", False, None, "push_2", None),
            ("light_tungsten", False, None, None, "tungsten"),
            ("light_fl11", False, None, None, "fluorescent"),
            ("light_led", False, None, None, "warm_led"),
            ("light_hp1", False, None, None, "sodium"),
            ("combined", True, "subtle", "pull_1", "warm_led"),
        ]
        controls = (C.c_double * 9)(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 56.0, 1.0)
        gpu = lib.pad_gpu_create(src_c.ctypes.data_as(C.POINTER(C.c_float)), w, h)
        self.assertIsNotNone(gpu)
        try:
            for name, acut, glass, dev, light in cases:
                s = Settings(
                    material="negative", assist=False,
                    finish=Finish(grain=0.0, halation=0.0, diffusion=1.0, gate_mm=56.0),
                    chemical_acutance=acut, lens_glass=glass, dev_process=dev, scene_light=light,
                )
                r = dr.resolve(s)
                py_lin = r.full_frame(ph).astype(np.float32)

                stk = lib.pad_stock_paper_fidelity(str(fcp).encode(), None, 0, 1, 1)
                self.assertIsNotNone(stk)
                try:
                    ok = lib.pad_stock_set_optical_lab(
                        stk, str(fcp).encode(),
                        1 if acut else 0,
                        optical_lab.GLASS_TO_INT[glass],
                        optical_lab.DEV_TO_INT[dev],
                        optical_lab.LIGHT_TO_INT[light],
                    )
                    self.assertEqual(ok, 1, f"pad_stock_set_optical_lab failed for {name}")
                    cpu_lin = np.empty_like(src_c)
                    self.assertEqual(
                        lib.pad_render(stk, src_c.ctypes.data_as(C.POINTER(C.c_float)), w, h, controls, 137, 0,
                                       cpu_lin.ctypes.data_as(C.POINTER(C.c_float))),
                        1,
                    )
                    rgba_ptr = C.POINTER(C.c_uint16)()
                    surf = lib.pad_gpu_render(gpu, stk, controls, 137, 0, C.byref(rgba_ptr))
                    self.assertIsNotNone(surf, f"GPU render failed for {name}")
                    try:
                        gpu_u16 = np.ctypeslib.as_array(rgba_ptr, shape=(h, w, 4))[:, :, :3].copy()
                    finally:
                        lib.pad_gpu_release(surf)
                    cpu_srgb = photo.encode_srgb(np.clip(cpu_lin, 0.0, 1.0))
                    gpu_srgb = gpu_u16.astype(np.float32) / 65535.0
                    py_srgb = photo.encode_srgb(np.clip(py_lin, 0.0, 1.0))
                    diff_cpu_gpu = float(np.max(np.abs(cpu_srgb - gpu_srgb)))
                    diff_py_cpu = float(np.max(np.abs(py_srgb - cpu_srgb)))
                    # CPU vs Metal GPU must match tightly; Python uses scipy Gaussian vs 4-box for broad VG
                    self.assertLess(diff_cpu_gpu, 0.005, f"{name} CPU vs GPU sRGB max diff {diff_cpu_gpu}")
                    tol_py = 0.015 if glass else 0.008
                    self.assertLess(diff_py_cpu, tol_py, f"{name} Python vs CPU sRGB max diff {diff_py_cpu}")
                finally:
                    lib.pad_close(stk)
        finally:
            lib.pad_gpu_close(gpu)


if __name__ == "__main__":
    unittest.main()
