"""Pack the Mac renderer's calibration data, never developed photographs."""
import argparse
import json
from pathlib import Path
import shutil
import re
import tempfile

import numpy as np

from filmcomputer import balance, bayer_chroma_clean, bw_stocks, catalog, display_output, drum_scan, enlarger_burn, filters, grain_sampling, grain_v2, halation, natural, negative_fidelity, optical_lab, papers, partial_highlight, raw_color, scan, slide_view, stock_lab, fast, material, optics, photo, spectra, stocks
from filmcomputer.types import MATERIALS, SLIDES
from filmcomputer.versions import stock_revision
from filmcomputer import variants
from filmcomputer.camera_exposure import PROFILES, baseline
from filmcomputer.camera_profile import CAMERA_CURVES, CURVE

# Append new stocks so existing saved iPad/Android edit indices never shift.
STOCKS = {
    "negative": ("Portra 400", "Negative"),
    "ektachrome100": ("Ektachrome 100", "Reversal"),
    "provia100f": ("Provia 100F", "Reversal"),
    "velvia100": ("Velvia 100", "Reversal"),
    "kodachrome64": ("Kodachrome 64", "Reversal"),
    "original": ("Original 01", "Positive"),
    "neutral": ("Neutral", "Baseline"),
    "cinestill800t": ("CineStill 800T", "Negative"),
    "pro400h": ("Pro 400H", "Negative"),
    "ektar100": ("Ektar 100", "Negative"),
    "vision3_250d": ("Vision3 250D", "Negative"),
    "aerocolor125": ("Aerocolor 125", "Negative"),
    "fp100c": ("FP-100C", "Instant"),
    # Under Review (appended in fixed order to keep all prior indices stable)
    "gold200": ("Gold 200", "Negative"),
    "portra160": ("Portra 160", "Negative"),
    "portra800": ("Portra 800", "Negative"),
    "ultramax400": ("Ultramax 400", "Negative"),
    "superia400": ("Superia X-Tra 400", "Negative"),
    "fujic200": ("Fujifilm C200", "Negative"),
    "vision3_50d": ("Vision3 50D", "Negative"),
    "vision3_200t": ("Vision3 200T", "Negative"),
    "vision3_500t": ("Vision3 500T", "Negative"),
    "velvia50": ("Velvia 50", "Reversal"),
    "natura1600": ("Natura 1600", "Negative"),
    "reala100": ("Superia Reala", "Negative"),
    "pro160s": ("Pro 160S", "Negative"),
    "pro160c": ("Pro 160C", "Negative"),
    "eterna500": ("Eterna 500T", "Negative"),
    "eterna_vivid500": ("Eterna Vivid 500", "Negative"),
    "agfa_vista100": ("Agfa Vista 100", "Negative"),
    "vericolor3": ("Vericolor III", "Negative"),
    "exr_100t": ("EXR 100T 5248", "Negative"),
    "eastman_5247": ("Eastman 5247 II", "Negative"),
    "astia100f": ("Astia 100F", "Reversal"),
    "provia400x": ("Provia 400X", "Reversal"),
    "t64": ("Fujichrome T64", "Reversal"),
    "e100vs": ("Ektachrome E100VS", "Reversal"),
    "kodachrome25": ("Kodachrome 25", "Reversal"),
    "kodachrome200": ("Kodachrome 200", "Reversal"),
    # Opt-in 81-Band Spectral B&W Sheet Film (appended strictly at end so prior indices never shift)
    "acros100": ("Acros 100 II", "B&W"),
    "trix400": ("Tri-X 400", "B&W"),
    "delta100": ("Delta 100", "B&W"),
    "hp5plus": ("HP5 Plus 400", "B&W"),
    "doublex5222": ("Double-X 5222", "B&W"),
    "ortho80": ("Ortho Plus 80", "B&W"),
    # Clean-room HNCS-architecture digital finish (appended strictly at end so prior indices never shift)
    "natural": ("Natural", "Baseline"),
}


def pack_shared(path):
    # Global spectral reconstruction mesh, CIE D65 white, lens filter curves,
    # and opt-in Scene Light Prior illuminant meshes (0x46435332).
    with path.open("wb") as f:
        def write(*arrays, dtype="<f8"):
            for a in arrays:
                np.asarray(a, dtype=dtype).tofile(f)

        i, j, _, basis = spectra.reconstruction(0)
        mesh = np.zeros((38, 38, 81))
        mesh[i, j] = basis
        write(0x46435332, dtype="<i4")
        write(mesh, spectra._cie()[1])
        write(len(filters.CODES), dtype="<i4")
        for code in filters.CODES:
            write(filters.transmission(code))
        # Append opt-in T1.1 scene light illuminant reconstruction meshes (float32) + SPDs (float64)
        write(len(optical_lab.SCENE_LIGHTS), dtype="<i4")
        for light_code in optical_lab.SCENE_LIGHTS:
            lmesh, lspd = optical_lab.illuminant_mesh(light_code)
            write(lspd, dtype="<f8")
            write(lmesh, dtype="<f4")


def pack(path, key):
    # Compact deduplicated wire format (0x4643500B) consumed by Material.hpp:
    # one file per stock embedding all negative output overrides (~12 KB) plus
    # asymmetric 3x3 DIR / two-population grain calibration, while 1D curves
    # and 3D LUTs build on load in C++ and shared.fcp holds the shared mesh.
    with path.open("wb") as f:
        def write(*arrays, dtype="<f8"):
            for a in arrays:
                np.asarray(a, dtype=dtype).tofile(f)

        def layer(data):
            write(len(data.curves[0].x), dtype="<i4")
            write(data.curves[0].x, [c.c for c in data.curves], data.dye)

        slide = key in SLIDES.values()
        is_bw = bw_stocks.is_bw_stock(key)
        is_natural = key == "natural"
        paper_flag = catalog.is_negative(key) or is_bw
        uses_scan0 = False if (is_bw or is_natural) else catalog.uses_scanner(key, None)
        grid = 33 if is_bw else (49 if is_natural else (81 if (key not in MATERIALS or uses_scan0) else 49))
        neutral_flag = 2 if is_natural else int(key == "neutral")
        write(0x4643500B, paper_flag, slide, grid, neutral_flag, dtype="<i4")
        write(material._NEUTRAL_BIAS, spectra.REC_TO_SCREEN,
              spectra.SRGB_TO_XYZ[1], spectra.RGB_TO_XYZ[1])
        if is_natural:
            nat_lut, nat_params = natural.pack_params("natural_standard")
            write(nat_lut, nat_params, dtype="<f4")
            return
        if key == "neutral":
            return
        if is_bw:
            p0 = bw_stocks.process(key)
            table = fast._quad(bw_stocks.exposure_table(key, None))
            matrix = fast._f(np.linalg.inv(spectra.SRGB_TO_XYZ).T)
            write(p0.offsets, p0.strength, p0.correction, p0.view)
            layer(p0.film)
            # Single baryta fiber output with is_scan == 3 (Multigrade B&W Silver-Gelatin Fiber)
            write(1, dtype="<i4")
            code_bytes = b"baryta_fb"
            write(len(code_bytes), dtype="<i4")
            f.write(code_bytes)
            write(grid, dtype="<i4")
            write(p0.correction, p0.view)
            layer(p0.paper)
            write(p0.lamp, p0.filters)
            write(0, dtype="<i4")  # has_ol = 0
            write(3, dtype="<i4")  # is_scan = 3 (B&W Baryta Fiber Paper)
            write(bw_stocks._centered_polymax_tables())  # (4, 65) float64 Polymax G1..G4 curves
            write([bw_stocks.wratten_transmission(c) for c in bw_stocks.WRATTEN_CODES])  # (4, 81) float64 Wratten W8/W21/W25/W11
            for spectrum in range(3):
                write(bw_stocks.exposure_table(key, None))
            o = bw_stocks.optic(key)
            write(o.scatter_um, o.tail_um, o.tail_fraction, o.inhibition, o.return_fraction,
                  o.return_um, o.inhibition_um, o.grain_um, o.concentration_rms, o.correlation)
            write(table, matrix, dtype="<f4")
            write(spectra.SRGB_TO_XYZ)
            all_bw_filters = (*filters.CODES, *bw_stocks.WRATTEN_CODES)
            write(len(all_bw_filters), dtype="<i4")
            for fcode in all_bw_filters:
                write(fast._quad(bw_stocks.exposure_table(key, fcode)), dtype="<f4")
            write(0, dtype="<i4")  # has_sh = 0
            write(0, dtype="<i4")  # has_fid = 0
            write(p0.film.sensitivity.T, p0.film.base, spectra._cie()[1])
            return
        p0 = catalog.process(key)
        table = fast._quad(catalog.table(key, 0))
        matrix = fast._f(np.linalg.inv(spectra.SRGB_TO_XYZ).T)

        write(p0.offsets, p0.strength, p0.correction, p0.view)
        layer(p0.film)
        if paper_flag:
            outputs = [catalog.default_paper(key), *catalog.alt_codes(key), drum_scan.CODE]
            write(len(outputs), dtype="<i4")
            for idx, pcode in enumerate(outputs):
                override = None if idx == 0 else pcode
                p = p0 if idx == 0 else catalog.paper_process(key, pcode)
                is_drum = drum_scan.is_drum_scan(pcode)
                uses_scan = catalog.uses_scanner(key, override)
                out_grid = 81 if (key not in MATERIALS or uses_scan) else 49
                code_bytes = pcode.encode("ascii")
                write(len(code_bytes), dtype="<i4")
                f.write(code_bytes)
                write(out_grid, dtype="<i4")
                write(p.correction, p.view)
                layer(p.paper)
                write(p.lamp, p.filters)
                has_ol = int(catalog.has_one_light_enlarger(key))
                write(has_ol, dtype="<i4")
                if has_ol:
                    ol = (drum_scan.process(key, one_light=True, asym_dir=False) if is_drum
                          else catalog.balance_process(key, one_light=True, paper=override))
                    source = stocks._planck(3200.)
                    basis = np.stack([spectra.gauss(656, 47), spectra.gauss(547, 43), spectra.gauss(445, 42)], axis=1)
                    basis /= basis.sum(axis=1, keepdims=True)
                    light_base = (source * 10. ** (-p.film.base))[:, None] * p.paper.sensitivity
                    if uses_scan:
                        grey = np.zeros(3)
                    else:
                        def see(x):
                            return material._transmit(p.paper.develop(x[None, :]), p.paper.dye, p.view)[0]
                        grey = material._solve(lambda x: see(x) - material._MID)
                    write(ol.lamp, ol.filters, light_base, basis, grey, balance.LAB_TIMING, material._BIAS)
                    p_asym = (drum_scan.process(key, one_light=False, asym_dir=True) if is_drum
                              else negative_fidelity.process_asym(key, one_light=False, paper=override))
                    write(p_asym.lamp, p_asym.filters)
                is_scan = 2 if is_drum else int(uses_scan)
                write(is_scan, dtype="<i4")
                if is_scan:
                    spec = catalog.scan_spec(key, "lab_scan_m")
                    spec_asym = negative_fidelity.scan_spec_asym(key, "lab_scan_m")
                    write(spec.unmix, spec.matrix, spec.strength, spec.k_hill, spec_asym.unmix)
        for spectrum in range(3):
            write(catalog.table(key, spectrum))
        o = catalog.optic(key)
        write(o.scatter_um, o.tail_um, o.tail_fraction, o.inhibition, o.return_fraction,
              o.return_um, o.inhibition_um, o.grain_um, o.concentration_rms, o.correlation)
        write(table, matrix, dtype="<f4")
        write(spectra.SRGB_TO_XYZ)
        write(len(filters.CODES), dtype="<i4")
        for code in filters.CODES:
            write(fast._quad(catalog.balance_exposure(key, p0.film.sensitivity, code)), dtype="<f4")
        has_sh = int(halation.has_spectral(key))
        write(has_sh, dtype="<i4")
        if has_sh:
            write(len(halation.TIR_WEIGHTS), dtype="<i4")
            write(halation.TIR_WEIGHTS, halation.TIR_SIGMAS_UM, halation.PLATE_SIGMA_UM,
                  halation.DEFAULT_SLIDER, halation.reference_ratios(key))
            wt, wp = halation.spectral_weights(key)
            write(wt.T, wp.T)
            ht, hp = halation.exposure_tables(key)
            write(fast._quad(ht), fast._quad(hp), dtype="<f4")
            for code in filters.CODES:
                htf, hpf = halation.exposure_tables(key, None, code)
                write(fast._quad(htf), fast._quad(hpf), dtype="<f4")

        has_fid = int(negative_fidelity.supports_stock(key))
        write(has_fid, dtype="<i4")
        if has_fid:
            tp = negative_fidelity.two_pop_params(key)
            v_base = negative_fidelity.v48_analytic(float(o.grain_um))
            v_fine = negative_fidelity.v48_analytic(tp.sigma_fine)
            v_coarse = negative_fidelity.v48_analytic(tp.sigma_coarse)
            write(negative_fidelity.dir_matrix(key),
                  tp.p_lo, tp.p_hi, tp.cal_gain,
                  tp.sigma_fine, tp.sigma_coarse, tp.rho_fine, tp.rho_coarse, tp.skew_max,
                  v_base, v_fine, v_coarse)

        # Stock-specific draft spectral data; the shared reconstruction mesh
        # and lens transmission curves live once in shared.fcp.
        write(p0.film.sensitivity.T, p0.film.base, catalog.reference_white(key))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("photos", type=Path, nargs="*", help="Optional local example originals")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2] / ".work/ipad"
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as temp:
        folder = Path(temp) / "Materials"
        folder.mkdir()
        stocks_out, examples = [], []
        for code, (name, family) in STOCKS.items():
            key = SLIDES.get(code, code)
            if bw_stocks.is_bw_stock(key):
                model = bw_stocks.fingerprint(key, accelerated=False)
                fast_id = bw_stocks.fingerprint(key, accelerated=True)
                stocks_list_entry = dict(
                    id=code, name=name, family=family, model=model,
                    fast=fast_id, revision=stock_revision(key, model),
                    areaModel=model, areaFast=fast_id, areaRevision=stock_revision(key, model),
                    grainScale=1.0,
                )
                stocks_out.append(stocks_list_entry)
                pack(folder / (code + ".fcp"), key)
                print(name, stocks_out[-1]["revision"], flush=True)
                continue
            if key == "natural":
                model = natural.fingerprint("natural_standard")
                stocks_list_entry = dict(
                    id=code, name=name, family=family, model=model,
                    fast=model, revision=stock_revision(key, model),
                )
                stocks_out.append(stocks_list_entry)
                pack(folder / (code + ".fcp"), key)
                print(name, stocks_out[-1]["revision"], flush=True)
                continue
            model = catalog.fingerprint(key)
            fast_id = catalog.fingerprint(key, accelerated=True)
            stocks_list_entry = dict(id=code, name=name, family=family, model=model,
                                     fast=fast_id, revision=stock_revision(key, model))
            if key in SLIDES.values():
                stocks_list_entry["lightbox"] = dict(
                    matrix=slide_view.matrix(catalog.process(key)).ravel().tolist(),
                    revision=stock_revision(key, catalog.slide_view_fingerprint(key)),
                )
            if catalog.is_negative(key):
                stocks_list_entry["defaultPaper"] = catalog.default_paper(key)
            if catalog.is_review(key):
                stocks_list_entry["underReview"] = True
            if catalog.has_one_light_enlarger(key):
                stocks_list_entry["tungsten"] = True
            if partial_highlight.supports_stock(key):
                hm = partial_highlight.model(model, True)
                stocks_list_entry["highlightModel"] = hm
                stocks_list_entry["highlightFast"] = partial_highlight.model(fast_id, True)
                stocks_list_entry["highlightRevision"] = stock_revision(key, hm)
            if negative_fidelity.supports_stock(key):
                base_m = model if catalog.is_custom(key) else grain_sampling.fingerprint(key)
                base_f = fast_id if catalog.is_custom(key) else grain_sampling.fingerprint(key, accelerated=True)
                fm = negative_fidelity.model(base_m, asymmetric_dir=True, two_pop_grain=True,
                                             highlight_recovery=True, bayer_chroma_clean=True, accelerated=False)
                ff = negative_fidelity.model(base_f, asymmetric_dir=True, two_pop_grain=True,
                                             highlight_recovery=True, bayer_chroma_clean=True, accelerated=True)
                stocks_list_entry["fidelityModel"] = fm
                stocks_list_entry["fidelityFast"] = ff
                stocks_list_entry["fidelityRevision"] = stock_revision(key, fm)
            if key != "neutral":
                if catalog.is_custom(key):
                    stocks_list_entry.update(
                        axes=stock_lab.axes(key),
                        baseline=stock_lab.profile(stock_lab.VirtualStock.draft(key, {})),
                        areaModel=model, areaFast=fast_id, areaRevision=stock_revision(key, model),
                        grainScale=1.,
                    )
                else:
                    area = grain_sampling.fingerprint(key)
                    area_fast = grain_sampling.fingerprint(key, accelerated=True)
                    grain = grain_v2.fingerprint(key)
                    grain_fast = grain_v2.fingerprint(key, accelerated=True)
                    stocks_list_entry.update(
                        axes=stock_lab.axes(key),
                        baseline=stock_lab.profile(stock_lab.VirtualStock.draft(key, {})),
                        areaModel=area, areaFast=area_fast, areaRevision=stock_revision(key, area),
                        grainModel=grain, grainFast=grain_fast, grainRevision=stock_revision(key, grain),
                        grainScale=grain_v2.SCALE.get(key, 1.),
                    )
            stock_variants = variants.available(include_replay=True, stock=key)
            if stock_variants:
                enriched = []
                for item in stock_variants:
                    path, _ = variants.resolve(item["id"])
                    shutil.copyfile(path, folder / path.name)
                    row = dict(item)
                    row["fastModel"] = variants.accelerated_hash(item["id"])
                    enriched.append(row)
                stocks_list_entry["variants"] = enriched
            stocks_out.append(stocks_list_entry)
            pack(folder / (code + ".fcp"), key)
            print(name, stocks_out[-1]["revision"], flush=True)
        pack_shared(folder / "shared.fcp")
        for i, path in enumerate(args.photos):
            file = f"example-{i}{path.suffix.lower()}"
            shutil.copyfile(path, folder / file)
            src = photo.load(path, edge=32)
            examples.append(dict(file=file, name=path.stem, id=src.digest, example=True,
                                 width=src.info["native_width"], height=src.info["native_height"],
                                 anchor=src.anchor, cameraEV=baseline(path, version=1),
                                 cameraCurve=CURVE if src.info.get("camera_curve") else None,
                                 initialRawNoiseVersion=src.info.get("raw_noise_version"),
                                 defaultAutoExposure=False))
        compatible = [k for k,v in stock_lab.LAB_REPLAY.items() if v == stock_lab.implementation()]
        paper_models = {pcode: papers.fingerprint(pcode) for pcode in papers.CODES}
        paper_models[drum_scan.CODE] = drum_scan.fingerprint()
        cat = dict(cameraProfiles=PROFILES, cameraCurves=CAMERA_CURVES,
                   lenses=filters.CODES, lensModel=filters.fingerprint(), slideViewModel=slide_view.implementation(),
                   scan_implementation=scan.implementation(),
                   fidelityModel=negative_fidelity.fingerprint(accelerated=False),
                   fidelityFastModel=negative_fidelity.fingerprint(accelerated=True),
                   partialHighlightModel=partial_highlight.fingerprint(),
                   bayerChromaCleanModel=bayer_chroma_clean.fingerprint(),
                   opticalLabModel=optical_lab.implementation(),
                   displayOutputModel=display_output.implementation(),
                   enlargerBurnModel=enlarger_burn.implementation(),
                   bwModel=bw_stocks.implementation(),
                   naturalModel=natural.fingerprint("natural_standard"),
                   rawColorModel=raw_color.implementation(),
                   balanceModel=balance.fingerprint(), paperModels=paper_models, compatible=compatible, transform=stock_lab.implementation(), stocks=stocks_out, examples=examples, raw=sorted(photo.RAWS),
                   inputVersion=photo.INPUT_VERSION)
        (folder / "catalog.json").write_text(json.dumps(cat, indent=2))
        for file in ("COPYRIGHT", "LICENSE.CDDL"):
            shutil.copyfile(root / "LibRaw-0.22.2" / file, folder / ("LibRaw-" + file + ".txt"))
        dest = root / "Materials"
        if dest.exists():
            expected = {"catalog.json", "shared.fcp", "LibRaw-COPYRIGHT.txt", "LibRaw-LICENSE.CDDL.txt"}
            expected.update(code + ".fcp" for code in STOCKS)
            expected.update(e["revision"] + ".fcv" for e in variants.records(include_replay=True, stock="all"))
            for code in STOCKS:
                if catalog.is_negative(SLIDES.get(code, code)):
                    expected.update(f"{code}-{pcode}.fcp" for pcode in papers.CODES)
            if dest.is_symlink() or not (dest / "catalog.json").is_file() or any(
                item.is_symlink() or not item.is_file() or
                (item.name not in expected and not re.fullmatch(r"example-\d+\.[a-z0-9]+", item.name))
                for item in dest.iterdir()
            ):
                raise ValueError("Unexpected Materials directory")
            previous = dest.rename(Path(temp) / "previous")
            try:
                folder.rename(dest)
            except OSError:
                previous.rename(dest)
                raise
        else:
            folder.rename(dest)


if __name__ == "__main__":
    main()
