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
    lib.pad_slide_view.argtypes = [P, P]
    lib.pad_slide_view.restype = None
    lib.pad_stock_timed.argtypes = [S, P]
    lib.pad_stock_timed.restype = P
    lib.pad_stock_timed_paper.argtypes = [S, S, P]
    lib.pad_stock_timed_paper.restype = P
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
    lib.pad_scan_clipping_stats.argtypes = [P, I, P, P]
    lib.pad_scan_clipping_stats.restype = I
    lib.pad_scan_clipping_overlay.argtypes = [P, I]
    lib.pad_scan_clipping_overlay.restype = None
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
    check_scan(lib, rgb)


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
    params_identity = np.array(scan.IDENTITY.params28(), dtype=np.float32)
    scan_configs = [
        ("M1", active_m1),
        ("M2 combined", active_m2),
        ("M2 cinematic_rich@75%", profile_m2),
    ]
    cases = [
        ("reversal", "ektachrome100", Controls(0.25, 0.0, 0.08, -0.04)),
        ("provia100f", "provia100f", Controls(-0.15, 0.0, -0.05, 0.03)),
        ("negative", "negative", Controls(0.30, -0.14, 0.12, -0.05)),
    ]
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


def check_lab(lib,film,key,one_light=False,scene_wb=None,paper=None):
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
                                  locks=("film_ev",) if mask else (),one_light=one_light,scene_wb=scene_wb,paper=paper)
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
