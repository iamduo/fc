"""Cross-check the iPad C++ bridge against the Mac pipeline on generated inputs."""
import argparse
import json
import shutil
import ctypes as c
from pathlib import Path
import subprocess
import tempfile

import numpy as np

from filmcomputer import balance, catalog, filters, grain_preview, optics, papers, scan, scan_render, scan_tools, slide_view, stock_lab, preview, darkroom, grain_v2, fast, scene, assistant, stocks, types
from filmcomputer.types import Controls, NEGATIVES, SLIDES, STOCKS


def _settings_for(key, code, **kw):
    if key in SLIDES.values():
        return darkroom.Settings(material='reversal', slide_stock=code, **kw)
    if catalog.is_negative(key):
        kw.setdefault('asymmetric_dir', False)
        kw.setdefault('two_pop_grain', False)
        kw.setdefault('highlight_recovery', False)
        kw.setdefault('bayer_chroma_clean', False)
        return darkroom.Settings(material='negative', negative_stock='portra400' if key == 'negative' else code, **kw)
    if catalog.is_instant(key):
        return darkroom.Settings(material='instant', instant_stock=code, **kw)
    return darkroom.Settings(material=key, **kw)

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / ".work/ipad/Materials"
CORE = Path(__file__).parent / "Core"
P, I, S = c.c_void_p, c.c_int, c.c_char_p


def compare(lib):
    lib.pad_stock.argtypes = [S]
    lib.pad_stock.restype = P
    lib.pad_stock_mode.argtypes = [S, I]
    lib.pad_stock_mode.restype = P
    lib.pad_stock_paper.argtypes = [S, S, I]
    lib.pad_stock_paper.restype = P
    lib.pad_stock_paper_fidelity.argtypes = [S, S, I, I, I]
    lib.pad_stock_paper_fidelity.restype = P
    lib.pad_slide_view.argtypes = [P, P]
    lib.pad_slide_view.restype = None
    lib.pad_stock_timed.argtypes = [S, P]
    lib.pad_stock_timed.restype = P
    lib.pad_stock_timed_paper.argtypes = [S, S, P]
    lib.pad_stock_timed_paper.restype = P
    lib.pad_stock_timed_paper_fidelity.argtypes = [S, S, P, I, I]
    lib.pad_stock_timed_paper_fidelity.restype = P
    lib.pad_draft_from.argtypes = [P, S, P, P]
    lib.pad_draft_from.restype = P
    lib.pad_preview_gain.argtypes = [P, c.c_double, I, I]
    lib.pad_preview_gain.restype = c.c_double
    lib.pad_close.argtypes = [P]
    lib.pad_render.argtypes = [P, P, I, I, P, c.c_uint32, I, P]
    lib.pad_render_pregamut.argtypes = [P, P, I, I, P, c.c_uint32, I, P]
    lib.pad_render_pregamut.restype = I
    lib.pad_render_scan.argtypes = [P, P, I, I, P, c.c_uint32, I, P, P]
    lib.pad_render_scan.restype = I
    lib.pad_scan_detail_margin.argtypes = [P]
    lib.pad_scan_detail_margin.restype = I
    lib.pad_scan_optical_margin.argtypes = [P, I, I, P]
    lib.pad_scan_optical_margin.restype = I
    lib.pad_render_scan_tile.argtypes = [P, P, I, I, I, I, I, I, P, c.c_uint32, I, P, P]
    lib.pad_render_scan_tile.restype = I
    lib.pad_scan_scopes.argtypes = [P, P, I, I, P, P, P, P, P, P, P, P, P, P, P, P]
    lib.pad_scan_scopes.restype = I
    lib.pad_scan_clipping_stats.argtypes = [P, I, P, P]
    lib.pad_scan_clipping_stats.restype = I
    lib.pad_scan_clipping_overlay.argtypes = [P, I]
    lib.pad_scan_clipping_overlay.restype = None
    lib.pad_scan_sample_neutral.argtypes = [P, I, I, c.c_float, c.c_float, c.c_float, P, P]
    lib.pad_scan_sample_neutral.restype = I
    lib.pad_scan_suggest_balance.argtypes = [P, I, I, P, P]
    lib.pad_scan_suggest_balance.restype = I
    lib.pad_scan_tonal_mask.argtypes = [P, I, c.c_float, c.c_float, c.c_float, I]
    lib.pad_scan_tonal_mask.restype = None
    lib.pad_draft.argtypes = [S, P, P]
    lib.pad_draft.restype = P
    lib.pad_draft_paper.argtypes = [S, S, P, P]
    lib.pad_draft_paper.restype = P
    lib.pad_meter.argtypes = [P,P,I,I,S,I,P,P,I,I,P,P,I]
    rng = np.random.default_rng(391)
    rgb = rng.lognormal(-2, 1.4, (95, 171, 3)).astype("f")
    rgb[:8] = 0
    cat = json.loads((DATA / 'catalog.json').read_text())
    assert cat['slideViewModel'] == slide_view.implementation()
    assert cat['scan_implementation'] == scan.implementation()
    entries = {stock['id']: stock for stock in cat['stocks']}
    for key in sorted(STOCKS):
        code = "ektachrome100" if key == "reversal" else key
        film = lib.pad_stock(bytes(DATA / (code + ".fcp")))
        assert film
        try:
            for physical in (False, True):
                is_neg = catalog.is_negative(key)
                cfg = Controls(.3, -.14 if is_neg else 0, .12, -.05)
                effects = (1.,.75,1.1,36.) if physical else (0.,0.,0.,56.)
                filt = physical and key in SLIDES.values()
                area = 1. if catalog.is_custom(key) else 0.
                xs = np.array((*cfg.vector(), *effects, area), "d")
                actual = np.empty_like(rgb)
                assert lib.pad_render(film, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                      137, filt, actual.ctypes.data)
                if catalog.is_custom(key):
                    s = _settings_for(key, code, filter_81c=filt, finish=darkroom.Finish(*effects, 137), manual=cfg)
                    job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                    ref = catalog.accelerated(rgb, job)
                else:
                    ref = fast.render(rgb,key,cfg,seed=137,grain=effects[0],halation=effects[1],
                                      diffusion=effects[2],gate_mm=effects[3],filter_81c=filt)
                print(key, physical, "max error", np.max(abs(ref-actual)), flush=True)
                np.testing.assert_allclose(actual, ref, atol=3e-6,rtol=0)
            if key != 'neutral':
                for edge, gate in [(11656, 16.), (6000, 36.), (5760, 120.)]:
                    gain = lib.pad_preview_gain(film, gate, edge, 1440)
                    expected = grain_preview._gain(catalog.optic(key).grain_um, gate, edge, 1440)
                    np.testing.assert_allclose(gain, expected, atol=1e-6, rtol=0)
                # Exercise every kind of Stock Lab transform against the Mac
                # editor, including the filtered slide path and printing paper.
                changes = {'r.peak': -5., 'b.width': 15., 'g.shift': .2, 'g.maximum': -5.,
                           'r.contrast': 3., 'r.dye': -5., 'b.spread': 8., 'g.strength': 3., 'interaction': .05}
                values = np.array([changes.get(k, 0.) for k in stock_lab.axes(key)], 'd')
                profile = np.zeros(777, 'd')
                draft = lib.pad_draft(bytes(DATA / (code + ".fcp")), values.ctypes.data, profile.ctypes.data)
                assert draft
                try:
                    cases = [(True,False,False), (True,True,False)] if catalog.is_custom(key) else [
                        (True,False,False), (True,False,True), (True,True,False), (False,True,False)]
                    for area, custom, experiment in cases:
                        variation = None if not custom else stock_lab.VirtualStock.draft(key, changes)
                        settings = _settings_for(
                            key, code,
                            filter_81c=filt,
                            finish=darkroom.Finish(grain=1., halation=.75, diffusion=1.1),
                            manual=cfg, virtual=variation, area_grain=area, stock_grain=experiment)
                        job = darkroom.Recipe("", settings.renderer, 0., settings, Controls(), "{}")
                        xs[8] = grain_v2.SCALE.get(key, 1.) if experiment else float(area)
                        ref = preview.cpu(rgb, settings, preview.prepare(job), lambda: None)
                        if custom:
                            data = stock_lab.profile(variation)
                            np.testing.assert_allclose(profile, np.concatenate([np.ravel(data[k]) for k in
                                ('sensitivity', 'dyes', 'curves')]), atol=1e-9)
                        assert lib.pad_render(draft if custom else film, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                              137, filt, actual.ctypes.data)
                        print(key, "Stock Lab" if custom else "film", area, experiment, np.max(abs(ref-actual)), flush=True)
                        np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                    for index, lens in enumerate(filters.CODES, start=1):
                        if key in SLIDES.values() and index == 1:
                            continue
                        for target, variation in [(film, None), (draft, stock_lab.VirtualStock.draft(key, changes))]:
                            s = _settings_for(
                                key, code,
                                filter_81c=(lens == '81C'),
                                lens_filter=None if lens == '81C' else lens,
                                finish=settings.finish, manual=cfg, virtual=variation)
                            job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                            xs[8] = 1.
                            ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                            assert lib.pad_render(target, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                  137, index, actual.ctypes.data)
                            np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                    print(key, "lens filters OK", flush=True)
                    if key in SLIDES.values():
                        lightbox = entries[code]['lightbox']
                        matrix = np.array(lightbox['matrix'], 'f')
                        assert matrix.shape == (9,)
                        for target, variant, idx in [(film, None, 0), (draft, stock_lab.VirtualStock.draft(key, changes), 2)]:
                            for view in (slide_view.LIGHTBOX, slide_view.LAB_SCAN):
                                lib.pad_slide_view(target, matrix.ctypes.data if view == slide_view.LIGHTBOX else None)
                                s = _settings_for(key, code, slide_view=view, virtual=variant, manual=cfg,
                                                  lens_filter=filters.CODES[idx-1] if idx else None,
                                                  finish=settings.finish, area_grain=True)
                                if idx == 0 and s.lightbox:
                                    assert lightbox['revision'] == s.revision(s.renderer)
                                    check_lab(lib, target, key)
                                job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                                ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                                assert lib.pad_render(target, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                      137, idx, actual.ctypes.data)
                                np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                                print(key, view, "draft" if variant else "film", np.max(abs(ref-actual)), flush=True)
                    if catalog.has_one_light_enlarger(key):
                        ol_film = lib.pad_stock_mode(bytes(DATA / (code + ".fcp")), 1)
                        assert ol_film
                        ol_draft = lib.pad_draft_from(ol_film, bytes(DATA / (code + ".fcp")), values.ctypes.data, profile.ctypes.data)
                        assert ol_draft
                        try:
                            for target, variation, f_idx, f_code in [
                                (ol_film, None, 0, None),
                                (ol_film, None, 3, '85B'),
                                (ol_draft, stock_lab.VirtualStock.draft(key, changes), 3, '85B'),
                            ]:
                                s = darkroom.Settings(
                                    material='negative', negative_stock=code,
                                    lens_filter=f_code, one_light=True,
                                    asymmetric_dir=False, two_pop_grain=False,
                                    highlight_recovery=False, bayer_chroma_clean=False,
                                    finish=settings.finish, manual=cfg, virtual=variation)
                                job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                                xs[8] = 1.
                                ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                                assert lib.pad_render(target, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                      137, f_idx, actual.ctypes.data)
                                np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                            check_lab(lib, ol_film, key, one_light=True)
                            print(key, "one-light OK", flush=True)
                        finally:
                            lib.pad_close(ol_draft)
                            lib.pad_close(ol_film)
                    if catalog.uses_lab_timing(key):
                        for wb in ([1.22, 0.96, 0.47], [0.99, 1.01, 0.92]):
                            wb_arr = np.array(wb, 'd')
                            t_film = lib.pad_stock_timed(bytes(DATA / (code + ".fcp")), wb_arr.ctypes.data)
                            assert t_film
                            t_draft = lib.pad_draft_from(t_film, bytes(DATA / (code + ".fcp")), values.ctypes.data, profile.ctypes.data)
                            assert t_draft
                            try:
                                for target, variation, f_idx, f_code in [
                                    (t_film, None, 0, None),
                                    (t_film, None, 3, '85B'),
                                    (t_draft, stock_lab.VirtualStock.draft(key, changes), 0, None),
                                ]:
                                    s = darkroom.Settings(
                                        material='negative', negative_stock=code,
                                        lens_filter=f_code, one_light=False,
                                        asymmetric_dir=False, two_pop_grain=False,
                                        highlight_recovery=False, bayer_chroma_clean=False,
                                        finish=settings.finish, manual=cfg, virtual=variation)
                                    cwb = balance.canonical_wb(wb)
                                    job = darkroom.Recipe("", s.renderer_for(cwb), 0., s, Controls(), "{}", cwb)
                                    xs[8] = 1.
                                    ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                                    assert lib.pad_render(target, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                          137, f_idx, actual.ctypes.data)
                                    np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                                check_lab(lib, t_film, key, scene_wb=balance.canonical_wb(wb))
                                print(key, "lab-timed OK", wb, flush=True)
                            finally:
                                lib.pad_close(t_draft)
                                lib.pad_close(t_film)
                finally:
                    lib.pad_close(draft)
                if catalog.is_negative(key):
                    neg_stock = code if key != 'negative' else 'portra400'
                    s_path = bytes(DATA / f"{code}.fcp")
                    for pcode in catalog.alt_codes(key):
                        p_bytes = pcode.encode("ascii")
                        p_film = lib.pad_stock_paper(s_path, p_bytes, 0)
                        assert p_film, f"missing {code} paper={pcode}"
                        p_draft = lib.pad_draft_paper(s_path, p_bytes, values.ctypes.data, profile.ctypes.data)
                        assert p_draft
                        try:
                            for target, variation, f_idx, f_code in [
                                (p_film, None, 0, None),
                                (p_film, None, 3, '85B'),
                                (p_draft, stock_lab.VirtualStock.draft(key, changes), 0, None),
                            ]:
                                s = darkroom.Settings(
                                    material='negative', negative_stock=neg_stock,
                                    lens_filter=f_code, paper=pcode,
                                    asymmetric_dir=False, two_pop_grain=False,
                                    highlight_recovery=False, bayer_chroma_clean=False,
                                    finish=settings.finish, manual=cfg, virtual=variation)
                                job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                                xs[8] = 1.
                                ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                                assert lib.pad_render(target, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                      137, f_idx, actual.ctypes.data)
                                np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                            if catalog.has_one_light_enlarger(key):
                                p_ol = lib.pad_stock_paper(s_path, p_bytes, 1)
                                assert p_ol
                                try:
                                    for f_idx, f_code in [(0, None), (3, '85B')]:
                                        s = darkroom.Settings(
                                            material='negative', negative_stock=neg_stock,
                                            lens_filter=f_code, one_light=True, paper=pcode,
                                            asymmetric_dir=False, two_pop_grain=False,
                                            highlight_recovery=False, bayer_chroma_clean=False,
                                            finish=settings.finish, manual=cfg)
                                        job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                                        xs[8] = 1.
                                        ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                                        assert lib.pad_render(p_ol, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                              137, f_idx, actual.ctypes.data)
                                        np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                                finally:
                                    lib.pad_close(p_ol)
                            if catalog.uses_lab_timing(key):
                                wb = [1.22, 0.96, 0.47]
                                wb_arr = np.array(wb, 'd')
                                p_timed = lib.pad_stock_timed_paper(s_path, p_bytes, wb_arr.ctypes.data)
                                assert p_timed
                                try:
                                    s = darkroom.Settings(
                                        material='negative', negative_stock=neg_stock,
                                        one_light=False, paper=pcode,
                                        asymmetric_dir=False, two_pop_grain=False,
                                        highlight_recovery=False, bayer_chroma_clean=False,
                                        finish=settings.finish, manual=cfg)
                                    cwb = balance.canonical_wb(wb)
                                    job = darkroom.Recipe("", s.renderer_for(cwb), 0., s, Controls(), "{}", cwb)
                                    xs[8] = 1.
                                    ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
                                    assert lib.pad_render(p_timed, rgb.ctypes.data, 171, 95, xs.ctypes.data,
                                                          137, 0, actual.ctypes.data)
                                    np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0)
                                finally:
                                    lib.pad_close(p_timed)
                            check_lab(lib, p_film, key, paper=pcode)
                            print(key, f"paper={pcode} OK", flush=True)
                        finally:
                            lib.pad_close(p_draft)
                            lib.pad_close(p_film)
            check_lab(lib,film,key)
        finally:
            lib.pad_close(film)
    check_negative_fidelity(lib, rgb)
    check_scan(lib, rgb)


def check_negative_fidelity(lib, rgb):
    """Cross-check asymmetric 3x3 DIR + two-pop grain across all 25 color negatives (C++ vs Python)."""
    h, w = rgb.shape[:2]
    cfg = Controls(.3, -.14, .12, -.05)
    finish = darkroom.Finish(grain=1., halation=.75, diffusion=1.1, gate_mm=36., seed=137)
    xs = np.array((*cfg.vector(), finish.grain, finish.halation, finish.diffusion, finish.gate_mm, 1.0), "d")
    changes = {'r.peak': -5., 'b.width': 15., 'g.shift': .2, 'g.maximum': -5.,
               'r.contrast': 3., 'r.dye': -5., 'b.spread': 8., 'g.strength': 3., 'interaction': .05}
    for ui_key, key in NEGATIVES.items():
        s_path = bytes(DATA / f"{key}.fcp")
        # Default paper with asymmetric DIR + two-pop grain
        film = lib.pad_stock_paper_fidelity(s_path, None, 0, 1, 1)
        assert film, f"fidelity stock failed for {key}"
        try:
            actual = np.empty_like(rgb)
            assert lib.pad_render(film, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0, actual.ctypes.data)
            s = darkroom.Settings(material='negative', negative_stock=ui_key, finish=finish, manual=cfg)
            job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
            ref = preview.cpu(rgb, s, preview.prepare(job), lambda: None)
            np.testing.assert_allclose(actual, ref, atol=4e-6, rtol=0, err_msg=f"fidelity {key}")

            # Lab Scan M + Stock Lab + Lab Tech + Lab Timing on key stocks
            if key in ('negative', 'cinestill800t', 'pro400h', 'ektar100', 'vision3_250d', 'aerocolor125'):
                check_lab(lib, film, key, asymmetric_dir=True)
                values = np.array([changes.get(k, 0.) for k in stock_lab.axes(key)], 'd')
                profile = np.zeros(777, 'd')
                draft = lib.pad_draft_from(film, s_path, values.ctypes.data, profile.ctypes.data)
                assert draft
                try:
                    var = stock_lab.VirtualStock.draft(key, changes)
                    sv = darkroom.Settings(material='negative', negative_stock=ui_key, finish=finish, manual=cfg, virtual=var)
                    jv = darkroom.Recipe("", sv.renderer, 0., sv, Controls(), "{}")
                    ref_v = preview.cpu(rgb, sv, preview.prepare(jv), lambda: None)
                    assert lib.pad_render(draft, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0, actual.ctypes.data)
                    np.testing.assert_allclose(actual, ref_v, atol=4e-6, rtol=0, err_msg=f"fidelity draft {key}")
                finally:
                    lib.pad_close(draft)

                if catalog.default_paper(key) != 'lab_scan_m':
                    sm = lib.pad_stock_paper_fidelity(s_path, b"lab_scan_m", 0, 1, 1)
                    assert sm
                    try:
                        s_sm = darkroom.Settings(material='negative', negative_stock=ui_key, paper='lab_scan_m', finish=finish, manual=cfg)
                        j_sm = darkroom.Recipe("", s_sm.renderer, 0., s_sm, Controls(), "{}")
                        ref_sm = preview.cpu(rgb, s_sm, preview.prepare(j_sm), lambda: None)
                        assert lib.pad_render(sm, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0, actual.ctypes.data)
                        np.testing.assert_allclose(actual, ref_sm, atol=4e-6, rtol=0, err_msg=f"fidelity lab_scan_m {key}")
                    finally:
                        lib.pad_close(sm)

                if catalog.uses_lab_timing(key):
                    wb = [1.22, 0.96, 0.47]
                    wb_arr = np.array(wb, 'd')
                    cwb = balance.canonical_wb(wb)
                    tf = lib.pad_stock_timed_paper_fidelity(s_path, None, wb_arr.ctypes.data, 1, 1)
                    assert tf
                    try:
                        st = darkroom.Settings(material='negative', negative_stock=ui_key, one_light=False, finish=finish, manual=cfg)
                        jt = darkroom.Recipe("", st.renderer_for(cwb), 0., st, Controls(), "{}", cwb)
                        ref_t = preview.cpu(rgb, st, preview.prepare(jt), lambda: None)
                        assert lib.pad_render(tf, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0, actual.ctypes.data)
                        np.testing.assert_allclose(actual, ref_t, atol=4e-6, rtol=0, err_msg=f"fidelity timed {key}")
                        check_lab(lib, tf, key, scene_wb=cwb, asymmetric_dir=True)
                    finally:
                        lib.pad_close(tf)
        finally:
            lib.pad_close(film)
    print("All 25 color-negative fidelity (asymmetric DIR + two-pop grain + Lab Scan M + Stock Lab + Lab Timing) OK", flush=True)


def check_scan(lib, rgb):
    h, w = rgb.shape[:2]
    finish = darkroom.Finish(grain=1.0, halation=0.75, diffusion=1.1, gate_mm=36.0, seed=137)
    active_m1 = scan.ScanFinish(exposure=0.45, midtones=38.0)
    active_m2 = scan.ScanFinish(
        exposure=0.25, midtones=18.0, contrast=28.0, shadows=32.0, highlights=-36.0,
        black_clip=2.0, white_clip=94.0, blacks=2.5, whites=96.0,
        shadow_rolloff=35.0, highlight_rolloff=48.0,
    )
    entry_for_profile = scan.ScanFinish(exposure=0.20, midtones=10.0)
    profile_m2 = scan.apply_tone_profile(entry_for_profile, "cinematic_rich", 0.75)
    active_m3 = scan.ScanFinish(
        exposure=0.15, midtones=10.0, contrast=14.0,
        warmth=-0.18, tint=0.11, saturation=126.0,
        shadows_warmth=0.24, shadows_tint=-0.08,
        midtones_warmth=-0.06, midtones_tint=0.05,
        highlights_warmth=-0.14, highlights_tint=0.04,
        shadow_end=0.34, highlight_start=0.66, feather=0.12,
    )
    active_m3_bw = scan.ScanFinish(warmth=0.12, tint=-0.06, saturation=0.0)
    treatment_m3 = scan.apply_color_treatment(
        scan.ScanFinish(exposure=0.20, contrast=18.0, warmth=-0.05), "warm_portrait", 0.70
    )
    params_identity = np.array(scan.IDENTITY.params28(), dtype=np.float32)
    scan_configs = [
        ("M1", active_m1),
        ("M2 combined", active_m2),
        ("M2 cinematic_rich@75%", profile_m2),
        ("M3 slide color", active_m3),
        ("M3 grayscale", active_m3_bw),
        ("M3 warm_portrait@70%", treatment_m3),
    ]
    cases = [
        ("reversal", "ektachrome100", Controls(0.25, 0.0, 0.08, -0.04)),
        ("provia100f", "provia100f", Controls(-0.15, 0.0, -0.05, 0.03)),
        ("velvia100", "velvia100", Controls(0.10, 0.0, -0.06, 0.02)),
        ("kodachrome64", "kodachrome64", Controls(-0.10, 0.0, 0.04, -0.02)),
        ("velvia50", "velvia50", Controls(0.05, 0.0, 0.03, 0.01)),
        ("astia100f", "astia100f", Controls(0.10, 0.0, 0.02, -0.01)),
        ("provia400x", "provia400x", Controls(-0.10, 0.0, -0.02, 0.02)),
        ("t64", "t64", Controls(0.05, 0.0, 0.04, -0.01)),
        ("e100vs", "e100vs", Controls(0.15, 0.0, -0.03, 0.01)),
        ("kodachrome25", "kodachrome25", Controls(-0.05, 0.0, 0.03, -0.02)),
        ("kodachrome200", "kodachrome200", Controls(0.12, 0.0, 0.01, 0.02)),
        ("negative", "negative", Controls(0.30, -0.14, 0.12, -0.05)),
    ]
    e100_pregamut = None
    provia_pregamut = None
    for key, code, cfg in cases:
        film = lib.pad_stock(bytes(DATA / (code + ".fcp")))
        assert film
        try:
            xs = np.array((*cfg.vector(), finish.grain, finish.halation, finish.diffusion, finish.gate_mm, 1.0), "d")
            # Identity scan must match legacy pad_render bit-for-bit.
            legacy = np.empty_like(rgb)
            ident = np.empty_like(rgb)
            assert lib.pad_render(film, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0, legacy.ctypes.data)
            assert lib.pad_render_scan(film, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0,
                                       params_identity.ctypes.data, ident.ctypes.data)
            np.testing.assert_array_equal(ident, legacy)

            # Pre-gamut + clipping stats cross-check against Python scan_tools.clipping_stats.
            pregamut = np.empty_like(rgb)
            assert lib.pad_render_pregamut(film, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0, pregamut.ctypes.data)
            if key == "reversal":
                e100_pregamut = pregamut.copy()
            elif key == "provia100f":
                provia_pregamut = pregamut.copy()

            for label, sc in scan_configs:
                params = np.array(sc.params28(), dtype=np.float32)
                actual = np.empty_like(rgb)
                assert lib.pad_render_scan(film, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0,
                                           params.ctypes.data, actual.ctypes.data)
                s = _settings_for(key, code, finish=finish, manual=cfg, area_grain=True, scan=sc)
                job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                ref = scan_render.render_accelerated_cpu(rgb, s, preview.prepare(job), lambda: None)
                err = float(np.max(np.abs(ref - actual)))
                print(key, f"Scan {label} max error", err, flush=True)
                np.testing.assert_allclose(actual, ref, atol=3e-6, rtol=0)

                stats_c = np.zeros(10, dtype=np.float32)
                assert lib.pad_scan_clipping_stats(pregamut.ctypes.data, w * h, params.ctypes.data, stats_c.ctypes.data)
                py_stats = scan_tools.clipping_stats(pregamut, sc, final_rgb=actual)
                expected_stats = np.array([
                    py_stats['input_low_pct'], py_stats['input_high_pct'],
                    py_stats['output_low_pct'], py_stats['output_high_pct'],
                    py_stats['r_low_pct'], py_stats['g_low_pct'], py_stats['b_low_pct'],
                    py_stats['r_high_pct'], py_stats['g_high_pct'], py_stats['b_high_pct'],
                ], dtype=np.float32)
                np.testing.assert_allclose(stats_c, expected_stats, atol=0.02, rtol=0)
        finally:
            lib.pad_close(film)

    # Milestone 4: verify all 4 negative outputs (Endura, Crystal Archive, Kodak 2383, Lab Scan M)
    # with active Scan finish on Portra 400 and CineStill 800T (Lab Timing & One-light).
    assert tuple(papers.CODES) == ("endura", "crystal_archive", "kodak_2383", "lab_scan_m")
    m4_scan_configs = [("M2", active_m2), ("M3", active_m3)]
    m4_neg_cfg = Controls(0.30, -0.14, 0.12, -0.05)
    m4_xs = np.array((*m4_neg_cfg.vector(), finish.grain, finish.halation, finish.diffusion, finish.gate_mm, 1.0), "d")

    # 1. Portra 400 across all 4 negative outputs
    portra_path = bytes(DATA / "negative.fcp")
    for pcode in papers.CODES:
        override = None if pcode == catalog.default_paper("negative") else pcode
        p_bytes = override.encode("ascii") if override else None
        p_film = lib.pad_stock_paper(portra_path, p_bytes, 0)
        assert p_film, f"missing negative paper={pcode}"
        try:
            legacy = np.empty_like(rgb)
            ident = np.empty_like(rgb)
            assert lib.pad_render(p_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0, legacy.ctypes.data)
            assert lib.pad_render_scan(p_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0,
                                       params_identity.ctypes.data, ident.ctypes.data)
            np.testing.assert_array_equal(ident, legacy)

            for label, sc in m4_scan_configs:
                params = np.array(sc.params28(), dtype=np.float32)
                actual = np.empty_like(rgb)
                assert lib.pad_render_scan(p_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0,
                                           params.ctypes.data, actual.ctypes.data)
                s = darkroom.Settings(
                    material="negative", negative_stock="portra400",
                    paper=override, finish=finish, manual=m4_neg_cfg, area_grain=True, scan=sc,
                    asymmetric_dir=False, two_pop_grain=False, highlight_recovery=False, bayer_chroma_clean=False,
                )
                job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                ref = scan_render.render_accelerated_cpu(rgb, s, preview.prepare(job), lambda: None)
                err = float(np.max(np.abs(ref - actual)))
                print(f"portra400 paper={pcode} Scan {label} max error", err, flush=True)
                np.testing.assert_allclose(actual, ref, atol=3e-6, rtol=0)
        finally:
            lib.pad_close(p_film)

    # 2. CineStill 800T (Lab Timing & One-light) across all 4 negative outputs
    cs_path = bytes(DATA / "cinestill800t.fcp")
    cs_wb = [1.22, 0.96, 0.47]
    cs_wb_arr = np.array(cs_wb, "d")
    cs_cwb = balance.canonical_wb(cs_wb)
    finish_no_hal = darkroom.Finish(grain=1.0, halation=0.0, diffusion=1.1, gate_mm=36.0, seed=137)
    m4_xs_no_hal = np.array((*m4_neg_cfg.vector(), finish_no_hal.grain, finish_no_hal.halation,
                             finish_no_hal.diffusion, finish_no_hal.gate_mm, 1.0), "d")
    # Spectral halation introduces ~1.1-1.7e-6 float32 convolution rounding pre-scan (see atol=4e-6 above);
    # test M2 (full physical finish) and M3 (halation=0) at atol=3e-6, plus M3 (full physical finish) at atol=4e-6.
    cs_scan_cases = [
        ("M2", active_m2, finish, m4_xs, 3e-6),
        ("M3 (no-hal)", active_m3, finish_no_hal, m4_xs_no_hal, 3e-6),
        ("M3", active_m3, finish, m4_xs, 4e-6),
    ]
    for pcode in papers.CODES:
        override = None if pcode == catalog.default_paper("cinestill800t") else pcode
        p_bytes = override.encode("ascii") if override else None

        # 2a. Lab Timing
        t_film = lib.pad_stock_timed_paper(cs_path, p_bytes, cs_wb_arr.ctypes.data)
        assert t_film, f"missing cinestill800t timed paper={pcode}"
        try:
            legacy = np.empty_like(rgb)
            ident = np.empty_like(rgb)
            assert lib.pad_render(t_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0, legacy.ctypes.data)
            assert lib.pad_render_scan(t_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0,
                                       params_identity.ctypes.data, ident.ctypes.data)
            np.testing.assert_array_equal(ident, legacy)

            for label, sc, fin, xs_vec, tol in cs_scan_cases:
                params = np.array(sc.params28(), dtype=np.float32)
                actual = np.empty_like(rgb)
                assert lib.pad_render_scan(t_film, rgb.ctypes.data, w, h, xs_vec.ctypes.data, fin.seed, 0,
                                           params.ctypes.data, actual.ctypes.data)
                s = darkroom.Settings(
                    material="negative", negative_stock="cinestill800t",
                    one_light=False, paper=override, finish=fin, manual=m4_neg_cfg, area_grain=True, scan=sc,
                    asymmetric_dir=False, two_pop_grain=False, highlight_recovery=False, bayer_chroma_clean=False,
                )
                job = darkroom.Recipe("", s.renderer_for(cs_cwb), 0., s, Controls(), "{}", cs_cwb)
                ref = scan_render.render_accelerated_cpu(rgb, s, preview.prepare(job), lambda: None)
                err = float(np.max(np.abs(ref - actual)))
                print(f"cinestill800t timed paper={pcode} Scan {label} max error", err, flush=True)
                np.testing.assert_allclose(actual, ref, atol=tol, rtol=0)
        finally:
            lib.pad_close(t_film)

        # 2b. One-light
        ol_film = lib.pad_stock_paper(cs_path, p_bytes, 1)
        assert ol_film, f"missing cinestill800t one-light paper={pcode}"
        try:
            legacy = np.empty_like(rgb)
            ident = np.empty_like(rgb)
            assert lib.pad_render(ol_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0, legacy.ctypes.data)
            assert lib.pad_render_scan(ol_film, rgb.ctypes.data, w, h, m4_xs.ctypes.data, finish.seed, 0,
                                       params_identity.ctypes.data, ident.ctypes.data)
            np.testing.assert_array_equal(ident, legacy)

            for label, sc, fin, xs_vec, tol in cs_scan_cases:
                params = np.array(sc.params28(), dtype=np.float32)
                actual = np.empty_like(rgb)
                assert lib.pad_render_scan(ol_film, rgb.ctypes.data, w, h, xs_vec.ctypes.data, fin.seed, 0,
                                           params.ctypes.data, actual.ctypes.data)
                s = darkroom.Settings(
                    material="negative", negative_stock="cinestill800t",
                    one_light=True, paper=override, finish=fin, manual=m4_neg_cfg, area_grain=True, scan=sc,
                    asymmetric_dir=False, two_pop_grain=False, highlight_recovery=False, bayer_chroma_clean=False,
                )
                job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
                ref = scan_render.render_accelerated_cpu(rgb, s, preview.prepare(job), lambda: None)
                err = float(np.max(np.abs(ref - actual)))
                print(f"cinestill800t one-light paper={pcode} Scan {label} max error", err, flush=True)
                np.testing.assert_allclose(actual, ref, atol=tol, rtol=0)
        finally:
            lib.pad_close(ol_film)
    print("Scan M4 all 4 negative outputs (Portra 400 + CineStill 800T timed & one-light) OK", flush=True)

    # Verify 16-bit clipping overlay paints <=131 blue, >=65404 coral-red, leaving midtones untouched.
    rgba = np.array([
        [0, 0, 0, 65535],          # clipped low -> blue
        [131, 30000, 30000, 65535],# threshold low -> blue
        [132, 32768, 65403, 65535],# unclipped midtone -> untouched
        [65404, 30000, 30000, 65535], # threshold high -> coral-red
        [65535, 65535, 65535, 65535], # clipped high -> coral-red
    ], dtype=np.uint16)
    orig = rgba.copy()
    lib.pad_scan_clipping_overlay(rgba.ctypes.data, len(rgba))
    assert rgba[0, 2] == 65535 and rgba[0, 2] > rgba[0, 0]
    assert rgba[1, 2] == 65535 and rgba[1, 2] > rgba[1, 0]
    np.testing.assert_array_equal(rgba[2], orig[2])
    assert rgba[3, 0] == 65535 and rgba[3, 0] > rgba[3, 2]
    assert rgba[4, 0] == 65535 and rgba[4, 0] > rgba[4, 2]
    print("Scan M2 clipping stats & overlay OK", flush=True)

    # Milestone 3: verify pad_scan_sample_neutral matches scan_tools.sample_neutral exactly.
    def check_sample_case(name, arr, x, y, radius, expected_status):
        arr32 = np.ascontiguousarray(arr, dtype=np.float32)
        sh, sw = arr32.shape[:2]
        out11 = np.zeros(11, dtype=np.float32)
        status = c.c_int(-1)
        assert lib.pad_scan_sample_neutral(arr32.ctypes.data, sw, sh,
                                           c.c_float(x), c.c_float(y), c.c_float(radius),
                                           out11.ctypes.data, c.byref(status)) == 1
        py = scan_tools.sample_neutral(arr32, x, y, radius=radius)
        assert status.value == expected_status, (name, status.value, expected_status, py)
        assert (status.value == 0) == py['ok'], (name, status.value, py)
        np.testing.assert_allclose(out11[7:11], py['box'], atol=1e-4, rtol=0)
        if py['ok']:
            np.testing.assert_allclose(out11[0], py['requested']['warmth'], atol=1e-3, rtol=0)
            np.testing.assert_allclose(out11[1], py['requested']['tint'], atol=1e-3, rtol=0)
            np.testing.assert_allclose(out11[2], py['full']['warmth'], atol=1e-5, rtol=0)
            np.testing.assert_allclose(out11[3], py['full']['tint'], atol=1e-5, rtol=0)
            np.testing.assert_allclose(out11[4], py['half']['warmth'], atol=1e-5, rtol=0)
            np.testing.assert_allclose(out11[5], py['half']['tint'], atol=1e-5, rtol=0)
            assert bool(out11[6] > 0.5) == py['limited'], (name, out11[6], py['limited'])

    cool_patch = np.full((64, 64, 3), [0.22, 0.30, 0.36], dtype=np.float32)
    extreme_patch = np.full((64, 64, 3), [0.05, 0.30, 0.45], dtype=np.float32)
    dark_patch = np.full((64, 64, 3), [0.004, 0.006, 0.008], dtype=np.float32)
    clipped_patch = np.full((64, 64, 3), [0.98, 0.97, 0.99], dtype=np.float32)
    tiny_patch = np.full((3, 3, 3), [0.25, 0.25, 0.25], dtype=np.float32)
    nan_patch = np.full((64, 64, 3), [0.25, 0.25, 0.25], dtype=np.float32)
    nan_patch[32, 32, 1] = np.nan

    check_sample_case("cool_cast", cool_patch, 0.5, 0.5, 0.05, 0)
    check_sample_case("extreme_limited", extreme_patch, 0.5, 0.5, 0.05, 0)
    check_sample_case("too_dark", dark_patch, 0.5, 0.5, 0.05, 3)
    check_sample_case("clipped", clipped_patch, 0.5, 0.5, 0.05, 4)
    check_sample_case("too_small", tiny_patch, 0.5, 0.5, 0.025, 1)
    check_sample_case("non_finite", nan_patch, 0.5, 0.5, 0.05, 2)
    if e100_pregamut is not None:
        py_e100 = scan_tools.sample_neutral(e100_pregamut, 0.5, 0.5, radius=0.05)
        exp_st = 0 if py_e100['ok'] else (3 if 'dark' in py_e100['reason'] else 4)
        check_sample_case("e100_pregamut", e100_pregamut, 0.5, 0.5, 0.05, exp_st)
    print("Scan M3 pad_scan_sample_neutral parity OK", flush=True)

    # Milestone 3: verify pad_scan_suggest_balance matches scan_tools.suggest_balance exactly.
    def check_suggest_case(name, arr, expected_code=None):
        arr32 = np.ascontiguousarray(arr, dtype=np.float32)
        sh, sw = arr32.shape[:2]
        out6 = np.zeros(6, dtype=np.float32)
        code = c.c_int(-1)
        assert lib.pad_scan_suggest_balance(arr32.ctypes.data, sw, sh,
                                            out6.ctypes.data, c.byref(code)) == 1
        py = scan_tools.suggest_balance(arr32)
        if expected_code is not None:
            assert code.value == expected_code, (name, code.value, expected_code, py)
        assert (code.value != 0) == py['withheld'], (name, code.value, py)
        cands = {row['id']: row for row in py['candidates']}
        np.testing.assert_allclose(out6[0], cands['neutral']['warmth'], atol=1e-5, rtol=0)
        np.testing.assert_allclose(out6[1], cands['neutral']['tint'], atol=1e-5, rtol=0)
        np.testing.assert_allclose(out6[2], cands['warmer']['warmth'], atol=1e-5, rtol=0)
        np.testing.assert_allclose(out6[3], cands['cooler']['warmth'], atol=1e-5, rtol=0)
        np.testing.assert_allclose(out6[4], cands['warmer']['tint'], atol=1e-5, rtol=0)
        np.testing.assert_allclose(out6[5], py['confidence'], atol=1e-5, rtol=0)

    # Code 0: uniform mild cool cast across frame
    mild_cast = np.full((96, 128, 3), [0.22, 0.25, 0.28], dtype=np.float32)
    check_suggest_case("mild_uniform", mild_cast, expected_code=0)

    # Code 1: strong saturated red/orange scene (insufficient low-chroma neutrals)
    vivid_sunset = np.full((96, 128, 3), [0.55, 0.22, 0.08], dtype=np.float32)
    check_suggest_case("insufficient_neutrals", vivid_sunset, expected_code=1)

    # Code 2: conflicting mixed illumination (left warm vs right cool, both < 0.45 chroma)
    mixed = np.empty((96, 128, 3), dtype=np.float32)
    mixed[:, :64] = [0.29, 0.26, 0.23]
    mixed[:, 64:] = [0.23, 0.26, 0.29]
    check_suggest_case("mixed_regions", mixed, expected_code=2)

    # Code 2: tonal split mixed illumination (cyan shadows + warm highlights, both < 0.45 chroma)
    tonal_mixed = np.empty((96, 128, 3), dtype=np.float32)
    tonal_mixed[:48, :] = [0.09, 0.11, 0.12]
    tonal_mixed[48:, :] = [0.65, 0.60, 0.54]
    check_suggest_case("mixed_tonal_split", tonal_mixed, expected_code=2)

    if e100_pregamut is not None:
        check_suggest_case("e100_pregamut", e100_pregamut)
    if provia_pregamut is not None:
        check_suggest_case("provia_pregamut", provia_pregamut)
    print("Scan M3 pad_scan_suggest_balance parity OK", flush=True)

    # Milestone 3: verify pad_scan_tonal_mask matches scan_tools.paint_tonal_mask across all 4 zones.
    ramp_lin = np.linspace(0.0, 1.0, 64, dtype=np.float32)[:, None] * np.ones((1, 3), dtype=np.float32)
    def enc_srgb16(lin):
        v = np.clip(lin, 0.0, 1.0)
        code = np.where(v <= 0.0031308, 12.92 * v, 1.055 * np.power(np.maximum(v, 0.0), 1.0 / 2.4) - 0.055)
        return np.rint(np.clip(code, 0.0, 1.0) * 65535.0).astype(np.uint16)
    mask_finish = scan.ScanFinish(shadow_end=0.34, highlight_start=0.66, feather=0.12)
    for zcode, zname in [(0, "all"), (1, "shadows"), (2, "midtones"), (3, "highlights")]:
        rgba_in = np.empty((64, 4), dtype=np.uint16)
        rgba_in[:, :3] = enc_srgb16(ramp_lin)
        rgba_in[:, 3] = 65535
        lib.pad_scan_tonal_mask(rgba_in.ctypes.data, 64,
                                c.c_float(mask_finish.shadow_end),
                                c.c_float(mask_finish.highlight_start),
                                c.c_float(mask_finish.feather), zcode)
        py_mask = scan_tools.paint_tonal_mask(ramp_lin.reshape(8, 8, 3), mask_finish, zone=zname).reshape(64, 3)
        ref_u16 = enc_srgb16(py_mask)
        max_lsb = int(np.max(np.abs(rgba_in[:, :3].astype(np.int32) - ref_u16.astype(np.int32))))
        assert max_lsb <= 3, (zname, max_lsb)
    print("Scan M3 pad_scan_tonal_mask parity OK", flush=True)

    # Milestone 5: Manual Detail (iPad C++ pad_render_scan & padded tile vs Python scan_render.render_accelerated_cpu)
    active_m5 = scan.ScanFinish(
        sharpen_amount=55.0,
        sharpen_radius=1.2,
        sharpen_threshold=0.015,
        grain_smooth=25.0,
        chroma_smooth=35.0,
    )
    params_m5 = np.array(active_m5.params28(), dtype=np.float32)
    assert lib.pad_scan_detail_margin(params_identity.ctypes.data) == 0
    assert lib.pad_scan_detail_margin(params_m5.ctypes.data) == active_m5.detail_margin
    m5_e100_final = None
    for key, code, cfg in cases:
        film = lib.pad_stock(bytes(DATA / (code + ".fcp")))
        assert film
        try:
            xs = np.array((*cfg.vector(), finish.grain, finish.halation, finish.diffusion, finish.gate_mm, 1.0), "d")
            actual = np.empty_like(rgb)
            assert lib.pad_render_scan(film, rgb.ctypes.data, w, h, xs.ctypes.data, finish.seed, 0,
                                       params_m5.ctypes.data, actual.ctypes.data)
            s = _settings_for(key, code, finish=finish, manual=cfg, area_grain=True, scan=active_m5)
            job = darkroom.Recipe("", s.renderer, 0., s, Controls(), "{}")
            ref = scan_render.render_accelerated_cpu(rgb, s, preview.prepare(job), lambda: None)
            err = float(np.max(np.abs(ref - actual)))
            print(key, "Scan M5 Manual Detail max error", err, flush=True)
            np.testing.assert_allclose(actual, ref, atol=3e-6, rtol=0)
            if key == "reversal":
                m5_e100_final = actual.copy()

            # Padded tile crop with optical + detail margin must match full-frame export crop exactly.
            opt_pad = lib.pad_scan_optical_margin(film, w, h, xs.ctypes.data)
            det_pad = lib.pad_scan_detail_margin(params_m5.ctypes.data)
            pad = min(max(w, h), opt_pad + det_pad)
            cx0, cy0, cw, ch = 37, 19, 64, 48
            left, top = max(0, cx0 - pad), max(0, cy0 - pad)
            right, bottom = min(w, cx0 + cw + pad), min(h, cy0 + ch + pad)
            tile_in = np.ascontiguousarray(rgb[top:bottom, left:right], dtype=np.float32)
            tile_out = np.empty_like(tile_in)
            assert lib.pad_render_scan_tile(
                film, tile_in.ctypes.data, right - left, bottom - top,
                left, top, w, h, xs.ctypes.data, finish.seed, 0,
                params_m5.ctypes.data, tile_out.ctypes.data,
            ) == 1
            trimmed = tile_out[cy0 - top:cy0 - top + ch, cx0 - left:cx0 - left + cw]
            tile_err = float(np.max(np.abs(trimmed - actual[cy0:cy0 + ch, cx0:cx0 + cw])))
            np.testing.assert_allclose(trimmed, actual[cy0:cy0 + ch, cx0:cx0 + cw], atol=1e-6, rtol=0)
            print(key, f"Scan M5 padded tile crop max error (pad={pad})", tile_err, flush=True)
        finally:
            lib.pad_close(film)

    # Milestone 5: verify pad_scan_scopes against scan_tools.compute_scopes on
    # (1) left-to-right ramp, (2) neutral step chart, and (3) real E100 M5 output.
    def check_scopes_case(name, final_arr, pre_arr, sc_finish):
        fin32 = np.ascontiguousarray(final_arr, dtype=np.float32)
        pre32 = np.ascontiguousarray(pre_arr, dtype=np.float32) if pre_arr is not None else None
        sh, sw = fin32.shape[:2]
        p28 = np.array((sc_finish or scan.IDENTITY).params28(), dtype=np.float32)
        hr = np.zeros(64, dtype=np.float32)
        hg = np.zeros(64, dtype=np.float32)
        hb = np.zeros(64, dtype=np.float32)
        hl = np.zeros(64, dtype=np.float32)
        hi = np.zeros(64, dtype=np.float32)
        wfl = np.zeros(32 * 64, dtype=np.float32)
        wfr = np.zeros(32 * 64, dtype=np.float32)
        wfg = np.zeros(32 * 64, dtype=np.float32)
        wfb = np.zeros(32 * 64, dtype=np.float32)
        vg = np.zeros(40 * 40, dtype=np.float32)
        zc = np.zeros(6, dtype=np.float32)
        ok = lib.pad_scan_scopes(
            fin32.ctypes.data, pre32.ctypes.data if pre32 is not None else None,
            sw, sh, p28.ctypes.data,
            hr.ctypes.data, hg.ctypes.data, hb.ctypes.data, hl.ctypes.data, hi.ctypes.data,
            wfl.ctypes.data, wfr.ctypes.data, wfg.ctypes.data, wfb.ctypes.data,
            vg.ctypes.data, zc.ctypes.data,
        )
        assert ok == 1, name
        py = scan_tools.compute_scopes(fin32, pre32, sc_finish)
        np.testing.assert_allclose(hr, py['hist_r'], atol=2e-3, rtol=0, err_msg=f"{name} hist_r")
        np.testing.assert_allclose(hg, py['hist_g'], atol=2e-3, rtol=0, err_msg=f"{name} hist_g")
        np.testing.assert_allclose(hb, py['hist_b'], atol=2e-3, rtol=0, err_msg=f"{name} hist_b")
        np.testing.assert_allclose(hl, py['hist_luma'], atol=2e-3, rtol=0, err_msg=f"{name} hist_luma")
        np.testing.assert_allclose(hi, py['hist_input'], atol=2e-3, rtol=0, err_msg=f"{name} hist_input")
        np.testing.assert_allclose(wfl, py['wf_luma'], atol=2e-3, rtol=0, err_msg=f"{name} wf_luma")
        np.testing.assert_allclose(wfr, py['wf_r'], atol=2e-3, rtol=0, err_msg=f"{name} wf_r")
        np.testing.assert_allclose(wfg, py['wf_g'], atol=2e-3, rtol=0, err_msg=f"{name} wf_g")
        np.testing.assert_allclose(wfb, py['wf_b'], atol=2e-3, rtol=0, err_msg=f"{name} wf_b")
        np.testing.assert_allclose(vg, py['vec_grid'], atol=2e-3, rtol=0, err_msg=f"{name} vec_grid")
        py_zc = np.array([
            py['color_by_brightness']['shadows']['cb'], py['color_by_brightness']['shadows']['cr'],
            py['color_by_brightness']['midtones']['cb'], py['color_by_brightness']['midtones']['cr'],
            py['color_by_brightness']['highlights']['cb'], py['color_by_brightness']['highlights']['cr'],
        ], dtype=np.float32)
        np.testing.assert_allclose(zc, py_zc, atol=2e-4, rtol=0, err_msg=f"{name} zone_casts")
        return wfl.reshape(32, 64), vg.reshape(40, 40), zc

    # 1. Left-to-right neutral ramp: waveform rises strictly left -> right
    ramp_x = np.linspace(0.0, 1.0, 128, dtype=np.float32)
    lr_ramp = np.broadcast_to(ramp_x[None, :, None], (96, 128, 3)).copy()
    wf_ramp, vg_ramp, zc_ramp = check_scopes_case("lr_ramp", lr_ramp, lr_ramp, scan.IDENTITY)
    rows_idx = np.arange(32, dtype=np.float32)[:, None]
    left_row = float(np.sum(wf_ramp[:, :16] * rows_idx) / max(1e-6, np.sum(wf_ramp[:, :16])))
    mid_row = float(np.sum(wf_ramp[:, 24:40] * rows_idx) / max(1e-6, np.sum(wf_ramp[:, 24:40])))
    right_row = float(np.sum(wf_ramp[:, 48:] * rows_idx) / max(1e-6, np.sum(wf_ramp[:, 48:])))
    assert left_row < mid_row < right_row, (left_row, mid_row, right_row)
    assert float(np.max(np.abs(zc_ramp))) < 1e-4, zc_ramp

    # 2. Neutral step chart: vectorscope centered at (20, 20), shadow/midtone/highlight chroma ~ 0
    step_vals = np.array([0.02, 0.08, 0.18, 0.32, 0.50, 0.68, 0.84, 0.96], dtype=np.float32)
    step_chart = np.repeat(step_vals[:, None, None], 12, axis=0)
    step_chart = np.broadcast_to(step_chart, (96, 128, 3)).copy()
    _, vg_step, zc_step = check_scopes_case("neutral_step_chart", step_chart, step_chart, scan.IDENTITY)
    assert vg_step[20, 20] == 1.0, np.unravel_index(np.argmax(vg_step), vg_step.shape)
    off_center = vg_step.copy()
    off_center[19:22, 19:22] = 0.0
    assert float(np.max(off_center)) == 0.0
    assert float(np.max(np.abs(zc_step))) < 1e-4, zc_step

    # 3. Developed E100 + Scan M5 scopes cross-check
    if e100_pregamut is not None and m5_e100_final is not None:
        check_scopes_case("e100_m5_detail", m5_e100_final, e100_pregamut, active_m5)
    print("Scan M5 Manual Detail & pad_scan_scopes parity OK", flush=True)


def check_lab(lib,film,key,one_light=False,scene_wb=None,paper=None,asymmetric_dir=False):
    rng = np.random.default_rng(813)
    y,x = np.mgrid[:90,:140]
    z = (x+2*y)/320
    field = (.008*2**(z*8.5))[...,None]*rng.normal(1,.09,(*x.shape,1))
    cast = np.where((y>60)[...,None],[1.6,.6,.4],[1.08,1.,.96])
    roi = (.12,.1,.38,.51)
    for i,intent in enumerate((*types.INTENTS,"portrait","auto","auto","auto")):
        subject = roi if i%3!=1 else None
        mask = 1 if i==6 else 0
        manual = np.array([.26 if mask else 0.,0.,0.,0.])
        rgb = np.ascontiguousarray(field*cast*([.015,1.,3.,.42][i%4]),dtype="f")
        if i==8: rgb.fill(.3)
        if i==9: rgb[:,:,:] = field*cast
        evidence = scene.analyze(rgb,subject=subject)
        rec = assistant.recommend(evidence,key,intent=intent,base=Controls(*manual),
                                  locks=("film_ev",) if mask else (),one_light=one_light,scene_wb=scene_wb,paper=paper,
                                  asymmetric_dir=asymmetric_dir)
        result = np.empty(8)
        reason = c.create_string_buffer(256)
        box = np.array([*roi,1.])
        assert lib.pad_meter(film,rgb.ctypes.data,140,90,intent.encode(),mask,
                             manual.ctypes.data,box.ctypes.data,-1 if subject else 0,0,
                             result.ctypes.data,reason,256)
        assert rec.reason == reason.value.decode(), (key,paper,i,rec.reason,reason.value,result)
        np.testing.assert_allclose(result[:4],rec.delta.vector(),atol=2e-5,rtol=0,
                                   err_msg=f"{key} paper={paper} {intent} {i}")
    print(key,"Lab Tech OK" if paper is None else f"Lab Tech ({paper}) OK",flush=True)


def reference(path):
    from filmcomputer import camera_exposure, darkroom, photo
    folder = ROOT / ".work/ipad/Reference"
    folder.mkdir(exist_ok=True)
    from filmcomputer.framing import camera_metadata
    metadata = camera_metadata(path)
    if metadata:
        (folder/"framing.json").write_text(json.dumps(metadata))
    working, original = photo.load(path, with_native=True)
    assert working.anchor == original.anchor == camera_exposure.baseline(path)
    # Exercise Lab Tech independently of the RAW meter, plus a metered replay.
    recipe = darkroom.Darkroom(working).resolve(darkroom.Settings(assist=True, subject=(.24,.22,.42,.38)))
    metered = photo.load(path, auto_exposure=True)
    auto = darkroom.Darkroom(metered).resolve(darkroom.Settings(auto_exposure=True, assist=False))
    (folder/"auto.film.json").write_text(darkroom.freeze(auto.as_dict()))
    from dataclasses import replace
    cropped = replace(recipe, settings=replace(recipe.settings, crop=(0.25, 0.125, 0.5, 0.5)))
    (folder/"cropped.film.json").write_text(darkroom.freeze(cropped.as_dict()))
    result = recipe.render(original,accelerated=True)
    height,width = result.shape[:2]
    samples = []
    for y in range(20,height,max(1,height//8)):
        for x in range(10,width,max(1,width//8)):
            rgb = np.rint(65535*photo.encode_srgb(result[y,x])).astype(int)
            samples.append([x,y,*rgb.tolist()])
    print("Mac reference",width,height,recipe.anchor,recipe.suggested)
    if path.suffix.lower()[1:] not in photo.RAWS:
        raise ValueError("--raw expects a supported RAW original")
    shutil.copyfile(path,folder/("source"+path.suffix.lower()))
    (folder/"reference.film.json").write_text(darkroom.freeze(recipe.as_dict()))
    (folder/"samples.json").write_text(json.dumps(samples))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--raw", type=Path)
    args = parser.parse_args()
    if args.raw:
        reference(args.raw)
    with tempfile.TemporaryDirectory() as tmp:
        binary = Path(tmp) / "test.dylib"
        subprocess.run(["clang++","-O3","-fno-math-errno","-std=c++17","-dynamiclib",
                        CORE/"Render.cpp",CORE/"Lab.cpp",CORE/"Scan.cpp","-o",binary],check=True)
        compare(c.CDLL(str(binary)))
