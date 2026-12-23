"""Pack the Mac renderer's calibration data, never developed photographs."""
import argparse
import json
from pathlib import Path
import shutil
import re
import tempfile

import numpy as np

from filmcomputer import balance, emulsions, filters, grain_sampling, grain_v2, halation, papers, slide_view, stock_lab, fast, material, optics, photo, spectra, stocks
from filmcomputer.types import MATERIALS, SLIDES
from filmcomputer.versions import stock_revision

# Append new stocks so existing saved iPad edit indices never shift.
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
}


def pack(path, key, paper_code=None):
    # Wire format consumed by Material.hpp. Keep spectral matrices in double
    # precision for the assistant and the fast path in its native precision.
    with path.open("wb") as f:
        def write(*arrays, dtype="<f8"):
            for a in arrays:
                np.asarray(a, dtype=dtype).tofile(f)

        def layer(data):
            write(len(data.curves[0].x), dtype="<i4")
            write(data.curves[0].x, [c.c for c in data.curves], data.dye)

        slide = key in SLIDES.values()
        paper_flag = emulsions.is_negative(key)
        uses_scan = papers.uses_scanner(key, paper_code)
        grid = 81 if (key not in MATERIALS or uses_scan) else 49
        write(0x46435008, paper_flag, slide, grid, key == "neutral", dtype="<i4")
        write(material._NEUTRAL_BIAS, spectra.REC_TO_SCREEN,
              spectra.SRGB_TO_XYZ[1], spectra.RGB_TO_XYZ[1])
        if key == "neutral":
            return
        p, table, curve, inv, _, transmission, paper, pinv, view, matrix = (
            papers.prepared(key, grid, paper_code) if paper_code else emulsions.prepared(key, grid)
        )
        write(p.offsets, p.strength, p.correction, p.view)
        layer(p.film)
        if p.paper:
            layer(p.paper)
            write(p.lamp, p.filters, transmission)
            has_ol = int(balance.has_one_light_enlarger(key))
            write(has_ol, dtype="<i4")
            if has_ol:
                ol = balance.process(key, one_light=True, paper=paper_code)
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
        for spectrum in range(3):
            write(emulsions.table(key, spectrum))
        o = emulsions.optic(key)
        write(o.scatter_um, o.tail_um, o.tail_fraction, o.inhibition, o.return_fraction,
              o.return_um, o.inhibition_um, o.grain_um, o.concentration_rms, o.correlation)
        write(table, curve, inv, paper, pinv, view, matrix, dtype="<f4")
        write(len(filters.CODES), dtype="<i4")
        for code in filters.CODES:
            write(fast._quad(balance.exposure(key, p.film.sensitivity, code)), dtype="<f4")
        if grid != 81:
            write((papers.prepared(key, 81, paper_code) if paper_code else fast._prepared(key, 81))[8], dtype="<f4")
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

        is_scan = int(uses_scan)
        write(is_scan, dtype="<i4")
        if is_scan:
            spec = papers.scan_spec(key, "lab_scan_m")
            write(spec.unmix, spec.matrix, spec.strength, spec.k_hill)

        # The draft editor derives new tables from the original spectral
        # coordinates, never from displayed colors or the fitted preview LUT.
        write(p.film.sensitivity.T, p.film.base, p.view @ spectra.SRGB_TO_XYZ.T)
        i, j, _, basis = spectra.reconstruction(0)
        mesh = np.zeros((38, 38, 81))
        mesh[i, j] = basis
        write(mesh, spectra._cie()[1], emulsions.reference_white(key))
        for code in filters.CODES:
            write(filters.transmission(code))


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
            model = emulsions.fingerprint(key)
            fast_id = emulsions.fingerprint(key, accelerated=True)
            stocks_list_entry = dict(id=code, name=name, family=family, model=model,
                                     fast=fast_id, revision=stock_revision(key, model))
            if key in SLIDES.values():
                stocks_list_entry["lightbox"] = dict(
                    matrix=slide_view.matrix(emulsions.process(key)).ravel().tolist(),
                    revision=stock_revision(key, slide_view.fingerprint(key)),
                )
            if emulsions.is_negative(key):
                stocks_list_entry["defaultPaper"] = papers.default_paper(key)
            if key != "neutral":
                if emulsions.is_custom(key):
                    stocks_list_entry.update(
                        axes=stock_lab.axes(key),
                        baseline=stock_lab.profile(stock_lab.VirtualStock.draft(key, {})),
                        areaModel=model, areaRevision=stock_revision(key, model),
                        grainScale=1.,
                    )
                else:
                    area = grain_sampling.fingerprint(key)
                    grain = grain_v2.fingerprint(key)
                    stocks_list_entry.update(
                        axes=stock_lab.axes(key),
                        baseline=stock_lab.profile(stock_lab.VirtualStock.draft(key, {})),
                        areaModel=area, areaRevision=stock_revision(key, area),
                        grainModel=grain, grainRevision=stock_revision(key, grain),
                        grainScale=grain_v2.SCALE.get(key, 1.),
                    )
            stocks_out.append(stocks_list_entry)
            pack(folder / (code + ".fcp"), key)
            if emulsions.is_negative(key):
                for pcode in papers.alt_codes(key):
                    pack(folder / f"{code}-{pcode}.fcp", key, pcode)
            print(name, stocks_out[-1]["revision"], flush=True)
        for i, path in enumerate(args.photos):
            file = f"example-{i}{path.suffix.lower()}"
            shutil.copyfile(path, folder / file)
            src = photo.load(path, edge=32)
            examples.append(dict(file=file, name=path.stem, id=src.digest, example=True,
                                 width=src.info["native_width"], height=src.info["native_height"],
                                 anchor=src.anchor))
        compatible = [k for k,v in stock_lab.LAB_REPLAY.items() if v == stock_lab.implementation()]
        paper_models = {pcode: papers.fingerprint(pcode) for pcode in papers.CODES}
        catalog = dict(lenses=filters.CODES, lensModel=filters.fingerprint(), slideViewModel=slide_view.implementation(),
                       balanceModel=balance.fingerprint(), paperModels=paper_models, compatible=compatible, transform=stock_lab.implementation(), stocks=stocks_out, examples=examples, raw=sorted(photo.RAWS),
                       inputVersion=photo.INPUT_VERSION)
        (folder / "catalog.json").write_text(json.dumps(catalog, indent=2))
        for file in ("COPYRIGHT", "LICENSE.CDDL"):
            shutil.copyfile(root / "LibRaw-0.22.2" / file, folder / ("LibRaw-" + file + ".txt"))
        dest = root / "Materials"
        if dest.exists():
            expected = {"catalog.json", "LibRaw-COPYRIGHT.txt", "LibRaw-LICENSE.CDDL.txt"}
            expected.update(code + ".fcp" for code in STOCKS)
            for code in STOCKS:
                if emulsions.is_negative(SLIDES.get(code, code)):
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
